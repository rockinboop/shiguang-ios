import SwiftUI
import Photos

struct ReviewView: View {
    let session: ReviewSession
    var nextBatch: (() -> [String])? = nil
    @EnvironmentObject private var library: PhotoLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("haptic") private var haptic = true
    @State private var ids: [String] = []
    @State private var index = 0
    @State private var initialized = false
    @State private var drag = CGSize.zero
    @State private var transitioning = false
    @StateObject private var place = PhotoPlace()
    @State private var share: PhotoShare?
    @State private var exportedShare: PhotoShare?
    @State private var preparingShare = false
    @State private var shareTask: Task<Void, Never>?
    @State private var transitionTask: Task<Void, Never>?
    @State private var zoom = false
    @State private var daySession: ReviewSession?
    @State private var savedPosition: (ids: [String], index: Int)?
    @State private var showPending = false
    private enum PendingNavigation { case nextGroup, home }
    @State private var pendingNavigation: PendingNavigation?
    @State private var showInfo = false
    @State private var openDayAfterInfo = false
    @State private var shareError: String?
    private var currentID: String? { ids.indices.contains(index) ? ids[index] : nil }
    private var asset: PHAsset? { currentID.flatMap(library.asset) }
    private var isCurrentPending: Bool {
        !session.demo && currentID.map { library.ledger.pending[$0] != nil } == true
    }
    private var previousIndex: Int? {
        ids.indices.prefix(max(0, index)).reversed().first { library.asset(ids[$0]) != nil }
    }
    @State private var nextAsset: PHAsset?

    var body: some View {
        ZStack {
            PhotoBackdrop(asset: asset, isInteracting: drag != .zero || transitioning).equatable()
            VStack(spacing: 14) {
                HStack {
                    GlassButton(icon: "chevron.left", label: "返回") {
                        if let saved = savedPosition { ids = saved.ids; index = saved.index; savedPosition = nil }
                        else { dismiss() }
                    }
                    Spacer()
                    ProgressView(value: Double(min(index + 1, ids.count)), total: Double(max(ids.count, 1)))
                        .tint(.white).frame(width: 100)
                        .accessibilityLabel("第 \(min(index + 1, ids.count)) 项，共 \(ids.count) 项")
                    Spacer()
                    GlassButton(icon: "trash", label: "待删除照片") { showPending = true }.disabled(session.demo)
                        .accessibilityValue("\(library.ledger.pending.count) 项待删除")
                }.padding(.horizontal, 20)

                if let asset {
                    Text(session.demo ? "演示模式 · 不会修改照片" : (zoom ? "双击还原 · 捏合缩小 · 左右滑动切换" : "左右滑动浏览 · 上滑待删 · 双指捏合回到那天"))
                        .font(.caption).foregroundStyle(.white.opacity(0.7))
                    GeometryReader { proxy in
                        let ratio = CGFloat(asset.pixelWidth) / CGFloat(max(asset.pixelHeight, 1))
                        let photoWidth = min(proxy.size.width, proxy.size.height * ratio)
                        let photoHeight = photoWidth / max(ratio, 0.01)
                        let visibleWidth = min(proxy.size.width, photoWidth * (zoom ? 1.75 : 1))
                        let visibleHeight = min(proxy.size.height, photoHeight * (zoom ? 1.75 : 1))
                        ZStack {
                            if drag.width < 0 || drag.height < -30, let nextAsset,
                               let preview = ReviewImageCache.shared.image(nextAsset, full: true) {
                                let ratio = CGFloat(nextAsset.pixelWidth) / CGFloat(max(nextAsset.pixelHeight, 1))
                                let width = min(proxy.size.width, proxy.size.height * ratio)
                                Image(uiImage: preview).resizable().scaledToFit()
                                    .frame(width: width, height: width / max(ratio, 0.01))
                                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                    .accessibilityHidden(true)
                            }
                        FullMedia(asset: asset, isInteracting: drag != .zero || transitioning).equatable().id(asset.localIdentifier)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .scaleEffect(zoom ? 1.75 : 1)
                            .overlay {
                                if isCurrentPending {
                                    Color.clear.frame(width: visibleWidth, height: visibleHeight)
                                        .overlay(alignment: .topLeading) {
                                            Label("已加入待删除", systemImage: "trash.fill")
                                                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                                                .lineLimit(1).minimumScaleFactor(0.7)
                                                .padding(.horizontal, 12).padding(.vertical, 8)
                                                .background(.black.opacity(0.78), in: Capsule())
                                                .accessibilityElement(children: .ignore)
                                                .accessibilityLabel("已加入待删除")
                                                .accessibilityIdentifier("review.pendingBadge")
                                                .padding(12)
                                        }.allowsHitTesting(false)
                                }
                            }
                            .rotationEffect(.degrees(zoom ? 0 : Double(drag.width / max(proxy.size.width, 1)) * 9))
                            .modifier(PhotoSwipeArc(offset: drag))
                            .overlay(alignment: .top) {
                                if drag.height < -40 {
                                    Label("加入待删除", systemImage: "trash.fill").font(.headline)
                                        .padding().background(.red.opacity(0.8), in: Capsule())
                                }
                            }
                        }
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .accessibilityElement(children: .contain)
                        // Gestures stay on the unscaled canvas, so zoom never moves their hit region.
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 12, coordinateSpace: .named("reviewCanvas"))
                            .onChanged { value in
                                guard !transitioning, !preparingShare else { return }
                                var transaction = Transaction(); transaction.disablesAnimations = true
                                withTransaction(transaction) { drag = value.translation }
                            }
                            .onEnded { value in
                                guard !transitioning, !preparingShare else { return }
                                let projected = value.predictedEndTranslation
                                if value.translation.height < -45 && projected.height < -130 && abs(value.translation.height) > abs(value.translation.width) {
                                    finishSwipe(delete: true, backwards: false, size: proxy.size)
                                } else if abs(value.translation.width) > 35 && abs(projected.width) > proxy.size.width * 0.3 {
                                    finishSwipe(delete: false, backwards: value.translation.width > 0, size: proxy.size)
                                } else { withAnimation(.interactiveSpring(response: 0.3, dampingFraction: 0.85)) { drag = .zero } }
                            })
                        .highPriorityGesture(TapGesture(count: 2).onEnded {
                            guard !transitioning, !preparingShare else { return }
                            withAnimation(.easeInOut(duration: 0.2)) { drag = .zero; zoom.toggle() }
                        })
                        .simultaneousGesture(MagnificationGesture().onEnded { scale in
                            guard !transitioning, !preparingShare else { return }
                            if scale < 0.8 {
                                if zoom { withAnimation(.easeInOut(duration: 0.2)) { zoom = false } }
                                else { openDay() }
                            } else if scale > 1.2 { withAnimation(.easeInOut(duration: 0.2)) { zoom = true } }
                        })
                        .accessibilityIdentifier("review.media")
                        .accessibilityValue(zoom ? "已放大" : "原始大小")
                        .accessibilityAction(named: zoom ? "还原照片" : "放大照片") {
                            withAnimation(.easeInOut(duration: 0.2)) { zoom.toggle() }
                        }
                        .accessibilityAction(named: "浏览下一张") { decide(delete: false) }
                        .accessibilityAction(named: "浏览上一张") { goBack() }
                        .accessibilityAction(named: "加入待删除") { decide(delete: true) }
                    }.coordinateSpace(name: "reviewCanvas").padding(.horizontal, 14).clipped()

                    HStack(spacing: 12) {
                        GlassButton(icon: asset.isFavorite ? "heart.fill" : "heart", label: "收藏", tint: asset.isFavorite ? .pink : .white) {
                            if !session.demo { Task { await library.toggleFavorite(asset.localIdentifier) } }
                        }.disabled(library.busy || session.demo)
                            .accessibilityValue(asset.isFavorite ? "已收藏" : "未收藏")
                        Button { showInfo = true } label: {
                            VStack(spacing: 4) {
                                Text(dateTitle(asset.creationDate)).font(.subheadline.bold())
                                Text(place.title).font(.caption2).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                            }.foregroundStyle(.white).frame(maxWidth: .infinity)
                                .padding(.horizontal, 12).padding(.vertical, 10)
                                .background(.ultraThinMaterial, in: Capsule())
                        }.accessibilityLabel("照片详情，\(dateTitle(asset.creationDate))，\(place.title)")
                            .accessibilityIdentifier("review.details")
                        ZStack {
                            GlassButton(icon: "square.and.arrow.up", label: "分享到其他 App", action: prepareShare)
                                .opacity(preparingShare ? 0 : 1).disabled(preparingShare || transitioning)
                            if preparingShare { ProgressView().frame(width: 48, height: 48).accessibilityLabel("正在准备分享") }
                        }
                    }.padding(.horizontal, 20).padding(.bottom, 8)
                } else { completionView }
            }.padding(.top, 10)
        }
        .onAppear {
            if !initialized { ids = session.ids; index = session.index; initialized = true }
            savePosition(); preheat()
        }
        .onChange(of: currentID) { _ in zoom = false; drag = .zero; savePosition(); preheat() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { preheat() } else { savePosition(); ReviewImageCache.shared.endPreheating() }
        }
        .onChange(of: library.loading) { loading in if !loading { reconcilePosition() } }
        .onChange(of: showPending) { visible in
            if visible { ReviewImageCache.shared.endPreheating() } else { preheat() }
        }
        .task(id: currentID) { await place.load(asset) }
        .onDisappear {
            savePosition()
            transitionTask?.cancel(); shareTask?.cancel()
            ReviewImageCache.shared.endPreheating()
        }
        .sheet(item: $share, onDismiss: {
            exportedShare?.cleanUp(); exportedShare = nil
        }) { PhotoShareSheet(share: $0) }
        .sheet(item: $daySession) { day in daySheet(day.ids) }
        .sheet(isPresented: $showPending, onDismiss: {
            if let navigation = pendingNavigation {
                pendingNavigation = nil
                switch navigation {
                case .nextGroup: continueReview()
                case .home: dismiss()
                }
            }
        }) {
            PendingView(
                onBrowseNext: canBrowseNextFromPending ? { pendingNavigation = .nextGroup } : nil,
                onReturnHome: !session.demo && index >= ids.count ? { pendingNavigation = .home } : nil
            ).environmentObject(library)
        }
        .alert("无法分享", isPresented: Binding(get: { shareError != nil }, set: { if !$0 { shareError = nil } })) {
            Button("知道了") { shareError = nil }
        } message: { Text(shareError ?? "") }
        .sheet(isPresented: $showInfo, onDismiss: {
            if openDayAfterInfo { openDayAfterInfo = false; openDay() }
        }) {
            if let asset {
                NavigationStack {
                    Form {
                        LabeledContent("拍摄时间", value: asset.creationDate?.formatted(date: .long, time: .shortened) ?? "未知")
                        LabeledContent("拍摄地点", value: place.title)
                        Button("浏览同一天的照片") {
                            openDayAfterInfo = true
                            showInfo = false
                        }
                        LabeledContent("尺寸", value: "\(asset.pixelWidth) × \(asset.pixelHeight)")
                        LabeledContent("类型", value: asset.mediaType == .video ? "视频" : (asset.mediaSubtypes.contains(.photoLive) ? "实况照片" : "照片"))
                        if asset.mediaType == .video { LabeledContent("时长", value: String(format: "%.1f 秒", asset.duration)) }
                    }.navigationTitle("照片信息").toolbar { Button("完成") { showInfo = false } }
                }.presentationDetents([.medium, .large])
            }
        }
    }

    private var completionView: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(.green)
            Text("这一组，整理好了").font(.title.bold())
            Text(session.demo ? "演示结束，照片没有发生变化。" : "让回忆更清晰，让相册更轻盈。")
                .foregroundStyle(.secondary)
            if !session.demo && !library.ledger.pending.isEmpty {
                Button("检查 \(library.ledger.pending.count) 项待删除内容") { showPending = true }
                    .buttonStyle(PrimaryButton(color: Color(red: 0.78, green: 0.34, blue: 0.12)))
                    .frame(maxWidth: 260)
            }
            Button(savedPosition == nil ? "浏览下一组" : "返回随机回顾") {
                continueReview()
            }.buttonStyle(PrimaryButton()).frame(maxWidth: 260)
                .accessibilityIdentifier("review.nextGroup")
            if !session.demo {
                Button("返回主页") { dismiss() }
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(minHeight: 44).disabled(library.busy)
                    .accessibilityIdentifier("review.home")
            }
            Spacer()
        }.padding(30)
    }

    private var canBrowseNextFromPending: Bool {
        !session.demo && savedPosition == nil && index >= ids.count && nextBatch != nil
    }

    private func continueReview() {
        guard !library.busy else { return }
        if let saved = savedPosition {
            ids = saved.ids; index = saved.index; savedPosition = nil
        } else if !session.demo, let nextBatch {
            let nextIDs = nextBatch()
            guard !nextIDs.isEmpty else { library.clearPosition(); dismiss(); return }
            transitionTask?.cancel()
            ids = nextIDs; index = 0
        } else {
            dismiss()
            return
        }
        zoom = false; drag = .zero; transitioning = false
        nextAsset = nil
        savePosition()
        preheat()
    }

    private func daySheet(_ dayIDs: [String]) -> some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(dayIDs, id: \.self) { id in
                        if let asset = library.asset(id) {
                            Button {
                                if savedPosition == nil { savedPosition = (ids, index) }
                                ids = dayIDs; index = dayIDs.firstIndex(of: id) ?? 0
                                zoom = false; daySession = nil
                            } label: {
                                AssetImage(asset: asset, fill: true).frame(height: 180)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                    .overlay(alignment: .bottomTrailing) {
                                        if !session.demo && library.ledger.pending[id] != nil {
                                            Image(systemName: "trash.fill").font(.caption)
                                                .foregroundStyle(.white).padding(8)
                                                .background(.black.opacity(0.55), in: Circle()).padding(8)
                                        }
                                    }
                            }.accessibilityLabel("浏览这张照片及同一天的照片")
                        }
                    }
                }.padding()
            }.navigationTitle("回到那天").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { daySession = nil } }
        }
    }

    private func decide(delete: Bool) {
        guard !library.busy, let id = currentID else { return }
        // Browsing an already reviewed item must not undo its pending deletion or count it again.
        if !session.demo && (delete || !library.ledger.seen.contains(id)) {
            library.decide(id, delete: delete)
        }
        if haptic { UIImpactFeedbackGenerator(style: delete ? .medium : .light).impactOccurred() }
        zoom = false
        index += 1
        while ids.indices.contains(index) && library.asset(ids[index]) == nil { index += 1 }
    }

    private func goBack() {
        guard !library.busy, let previousIndex else { return }
        index = previousIndex
        zoom = false
    }

    private func openDay() {
        guard let asset else { return }
        let dayIDs = library.sameDay(as: asset).filter { !session.demo || session.ids.contains($0) }
        daySession = ReviewSession(ids: dayIDs, demo: session.demo)
    }
    private func dateTitle(_ date: Date?) -> String {
        date?.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)) ?? "未知日期"
    }

    private func preheat() {
        guard ids.indices.contains(index) else { ReviewImageCache.shared.endPreheating(); return }
        nextAsset = ids.dropFirst(index + 1).compactMap(library.asset).first
        var upcoming = Array(ids.dropFirst(index + 1).prefix(6))
        if let previousIndex { upcoming.append(ids[previousIndex]) }
        ReviewImageCache.shared.preheat(upcoming.compactMap(library.asset), current: asset)
    }

    private func savePosition() {
        guard !session.demo, !ids.isEmpty else { return }
        let root = savedPosition ?? (ids: ids, index: index)
        library.savePosition(ids: root.ids, index: root.index, filter: session.filter)
    }

    private func reconcilePosition() {
        let available = Set(library.assets.map(\.localIdentifier))
        if let saved = savedPosition {
            savedPosition = ReviewCheckpoint(ids: saved.ids, index: saved.index, filter: session.filter.rawValue)
                .reconciled(available: available).map { (ids: $0.ids, index: $0.index) }
        }
        let adjusted = ReviewCheckpoint(ids: ids, index: index, filter: session.filter.rawValue).reconciled(available: available)
        ids = adjusted?.ids ?? []; index = adjusted?.index ?? 0
        savePosition(); preheat()
    }

    private func finishSwipe(delete: Bool, backwards: Bool, size: CGSize) {
        guard !library.busy else { withAnimation { drag = .zero }; return }
        guard !backwards || previousIndex != nil else { withAnimation { drag = .zero }; return }
        transitioning = true
        withAnimation(.easeOut(duration: delete ? 0.18 : 0.26)) {
            drag = delete ? CGSize(width: drag.width, height: -size.height * 1.2) : CGSize(width: (backwards ? 1 : -1) * size.width * 1.2, height: drag.height * 0.2)
        }
        transitionTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: delete ? 180_000_000 : 260_000_000) } catch { return }
            var transaction = Transaction(); transaction.disablesAnimations = true
            withTransaction(transaction) {
                if backwards { goBack() } else { decide(delete: delete) }
                drag = .zero; transitioning = false
            }
        }
    }

    private func prepareShare() {
        guard !preparingShare, let asset else { return }
        preparingShare = true
        shareTask = Task { @MainActor in
            defer { preparingShare = false }
            do {
                let result = try await PhotoShare.prepare(asset)
                exportedShare = result; share = result
            } catch is CancellationError { }
            catch { shareError = "无法准备分享。\(error.localizedDescription)" }
        }
    }
}
