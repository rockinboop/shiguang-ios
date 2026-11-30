import SwiftUI
import Photos

struct PendingView: View {
    var onBrowseNext: (() -> Void)? = nil
    var onReturnHome: (() -> Void)? = nil
    @EnvironmentObject private var library: PhotoLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var deletedSuccessfully = false
    @State private var deletionError: String?
    @State private var preview: PendingPreviewSelection?
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if library.ledger.pending.isEmpty {
                    Spacer()
                    VStack(spacing: 24) {
                        Image(systemName: deletedSuccessfully ? "checkmark.circle.fill" : "tray")
                            .font(.system(size: 48)).foregroundStyle(deletedSuccessfully ? .green : .secondary)
                        Text(deletedSuccessfully ? "删除完成" : "没有待删除的照片").font(.title3)
                        Button(onBrowseNext == nil ? "完成" : "浏览下一组") {
                            onBrowseNext?()
                            dismiss()
                        }
                            .buttonStyle(PrimaryButton())
                            .frame(width: onBrowseNext == nil ? 160 : 260)
                            .accessibilityIdentifier(onBrowseNext == nil ? "pending.finish" : "pending.nextGroup")
                            .padding(.top, 12)
                        if let onReturnHome {
                            Button("返回主页") {
                                onReturnHome()
                                dismiss()
                            }
                            .font(.subheadline).foregroundStyle(.secondary)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("pending.home")
                        }
                    }.padding(.horizontal, 30).padding(.vertical, 24)
                    Spacer()
                } else {
                    ScrollView {
                        Text("轻点照片查看大图，点回转箭头保留。确认后，系统会请求删除许可。")
                            .font(.subheadline).foregroundStyle(.secondary).padding()
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                            ForEach(library.ledger.pending.keys.sorted(), id: \.self) { id in
                                if let asset = library.asset(id) {
                                    ZStack(alignment: .bottomTrailing) {
                                        Button { preview = PendingPreviewSelection(id: id) } label: {
                                            AssetImage(asset: asset, fill: true).frame(height: 140)
                                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                        }.accessibilityLabel("查看待删除照片大图")
                                            .accessibilityIdentifier("pending.preview")
                                        Button { library.restore(id) } label: {
                                            Image(systemName: "arrow.uturn.backward.circle.fill")
                                                .foregroundStyle(.white).font(.title2)
                                                .frame(width: 44, height: 44)
                                        }.accessibilityLabel("保留这张照片，从待删除列表移除")
                                    }
                                }
                            }
                        }.padding(.horizontal)
                    }
                    HStack(spacing: 12) {
                        Button("返回浏览") { dismiss() }
                            .buttonStyle(PrimaryButton(color: .white.opacity(0.12)))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
                            .accessibilityIdentifier("pending.return")
                        Button(role: .destructive) { confirmDelete = true } label: {
                            HStack {
                                if library.busy { ProgressView() }
                                Text("删除 \(library.ledger.pending.count) 项")
                                    .lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }.buttonStyle(PrimaryButton(color: .red))
                            .accessibilityIdentifier("pending.delete")
                    }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 16)
                }
            }.disabled(library.busy)
                .navigationTitle("待删除").navigationBarTitleDisplayMode(.inline)
                .confirmationDialog("确认删除这些照片和视频？", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("继续，交由系统确认", role: .destructive) {
                        Task {
                            switch await library.deletePending() {
                            case .completed: deletedSuccessfully = true
                            case .failed(let message): deletionError = message
                            case .cancelled, .notStarted: break
                            }
                        }
                    }
                } message: { Text("删除成功前，待删除列表会保留。删除后可前往系统相册的“最近删除”处理。") }
                .alert("删除未完成", isPresented: Binding(get: { deletionError != nil }, set: { if !$0 { deletionError = nil } })) {
                    Button("知道了") { deletionError = nil }
                } message: { Text(deletionError ?? "") }
        }.interactiveDismissDisabled(library.busy)
            .fullScreenCover(item: $preview) { selection in
                PendingPreview(initialID: selection.id).environmentObject(library)
            }
    }
}

private struct PendingPreviewSelection: Identifiable { let id: String }

private struct PendingPreview: View {
    let initialID: String
    @EnvironmentObject private var library: PhotoLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var currentID = ""
    @State private var zoom = false
    @State private var offset = CGSize.zero
    @GestureState private var dragging = CGSize.zero
    @State private var settling = false
    @State private var settleOffset: CGFloat = 0
    @State private var transitionTask: Task<Void, Never>?
    private var ids: [String] { library.ledger.pending.keys.sorted().filter { library.asset($0) != nil } }
    private var position: Int { ids.firstIndex(of: currentID) ?? 0 }
    private var asset: PHAsset? { library.asset(currentID) }
    private var help: String {
        if zoom { return "拖动查看细节 · 双击或捏合还原" }
        return asset?.mediaType == .video ? "左右滑动查看 · 拖动进度条调节播放" : "左右滑动查看 · 双击照片放大或还原"
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Text("\(min(position + 1, ids.count)) / \(ids.count) · 待删除")
                    .font(.subheadline).foregroundStyle(.orange)
                    .accessibilityIdentifier("pending.previewPosition")
                Text(help).font(.caption).foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center).padding(.horizontal, 12)
                    .accessibilityIdentifier("pending.previewHelp")
                if let asset {
                    viewport(asset)
                } else { Spacer() }
                HStack(spacing: 16) {
                    Button("返回待删除") { dismiss() }
                        .buttonStyle(PrimaryButton(color: .white.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
                        .accessibilityIdentifier("pending.previewBack")
                    Button(asset?.mediaType == .video ? "保留这条" : "保留这张", action: restoreCurrent)
                        .buttonStyle(PrimaryButton(color: Color(red: 0.78, green: 0.34, blue: 0.12)))
                        .accessibilityIdentifier("pending.previewRestore")
                }.frame(maxWidth: 320).padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 16)
                    .disabled(settling || library.busy)
            }.background(.black)
                .navigationTitle("删除前复核").navigationBarTitleDisplayMode(.inline)
        }.onAppear {
            if currentID.isEmpty { currentID = initialID }
            preheat()
        }
        .onChange(of: currentID) { _ in zoom = false; offset = .zero; preheat() }
        .onChange(of: ids) { available in
            if available.isEmpty { dismiss() }
            else if !available.contains(currentID) { currentID = available[min(position, available.count - 1)] }
        }
        .onDisappear { transitionTask?.cancel(); ReviewImageCache.shared.endPreheating() }
    }

    private func viewport(_ asset: PHAsset) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let frame = fittedFrame(asset, size: size)
            let rawX = settling ? settleOffset : dragging.width
            let neighbor = adjacent(rawX < 0 ? 1 : -1)
            let x = neighbor == nil ? rawX * 0.18 : rawX
            ZStack {
                if !zoom, x != 0, let neighbor, let next = library.asset(neighbor) {
                    let nextFrame = fittedFrame(next, size: size)
                    Group {
                        if let image = ReviewImageCache.shared.image(next, full: true) ?? ReviewImageCache.shared.image(next, full: false) {
                            Image(uiImage: image).resizable().scaledToFit()
                        } else { RoundedRectangle(cornerRadius: 24).fill(.white.opacity(0.06)).overlay { ProgressView() } }
                    }.frame(width: nextFrame.width, height: nextFrame.height)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .offset(x: (x < 0 ? size.width : -size.width) + x)
                        .accessibilityHidden(true)
                }
                FullMedia(asset: asset, isInteracting: dragging != .zero || settling).equatable().id(currentID)
                    .scaleEffect(zoom ? 2 : 1)
                    .offset(zoom ? clampedPan(CGSize(width: offset.width + dragging.width, height: offset.height + dragging.height), frame: frame, size: size)
                                : CGSize(width: x, height: 0))
            }.frame(width: size.width, height: size.height).clipped()
                .contentShape(Rectangle())
                .gesture(TapGesture(count: 2).onEnded {
                    guard !settling else { return }
                    zoom.toggle(); offset = .zero
                }, including: asset.mediaType == .video ? .subviews : .all)
                .simultaneousGesture(MagnificationGesture()
                    .simultaneously(with: DragGesture(minimumDistance: 18))
                    .updating($dragging) { value, state, _ in
                        // A pinch and its accompanying finger movement are one operation.
                        // Never let the drag half commit a page while the pinch restores zoom.
                        guard !settling, value.first == nil, let drag = value.second,
                              canSwipe(from: drag.startLocation, asset: asset, frame: frame) else { return }
                        if zoom { state = drag.translation }
                        else if abs(drag.translation.width) > abs(drag.translation.height) * 1.2 {
                            state = CGSize(width: drag.translation.width, height: 0)
                        }
                    }
                    .onEnded { value in
                        guard !settling else { return }
                        if let scale = value.first {
                            if asset.mediaType != .video { zoom = scale > 1; offset = .zero }
                        } else if let drag = value.second,
                                  canSwipe(from: drag.startLocation, asset: asset, frame: frame) {
                            if zoom {
                                offset = clampedPan(CGSize(width: offset.width + drag.translation.width, height: offset.height + drag.translation.height), frame: frame, size: size)
                            } else if abs(drag.translation.width) > abs(drag.translation.height) * 1.2 {
                                finishSwipe(drag, width: size.width)
                            }
                        }
                    })
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("pending.largePhoto")
                .accessibilityValue(zoom ? "已放大" : "原始大小")
                .accessibilityHint("左右滑动查看，查看不会取消待删除")
                .accessibilityAction(named: "查看上一项") { move(-1) }
                .accessibilityAction(named: "查看下一项") { move(1) }
        }
    }
    private func fittedFrame(_ asset: PHAsset, size: CGSize) -> CGRect {
        let ratio = CGFloat(asset.pixelWidth) / CGFloat(max(1, asset.pixelHeight))
        let width = min(size.width, size.height * ratio)
        let height = width / max(0.01, ratio)
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }
    private func clampedPan(_ value: CGSize, frame: CGRect, size: CGSize) -> CGSize {
        let horizontal = max(0, (frame.width * 2 - size.width) / 2)
        let vertical = max(0, (frame.height * 2 - size.height) / 2)
        return CGSize(width: min(horizontal, max(-horizontal, value.width)), height: min(vertical, max(-vertical, value.height)))
    }
    private func canSwipe(from point: CGPoint, asset: PHAsset, frame: CGRect) -> Bool {
        // Native video transport controls own the bottom strip; gestures there never page.
        if asset.mediaType == .video && point.y >= frame.maxY - min(100, frame.height * 0.25) && point.y <= frame.maxY { return false }
        if asset.mediaType == .video || asset.mediaSubtypes.contains(.photoLive) {
            let sound = CGRect(x: frame.maxX - 64, y: frame.minY, width: 64, height: 64)
            if sound.contains(point) { return false }
        }
        return true
    }
    private func adjacent(_ delta: Int) -> String? {
        let target = position + delta
        return ids.indices.contains(target) ? ids[target] : nil
    }
    private func move(_ delta: Int) {
        guard !settling, let id = adjacent(delta) else { return }
        currentID = id
    }
    private func finishSwipe(_ value: DragGesture.Value, width: CGFloat) {
        let delta = value.translation.width < 0 ? 1 : -1
        let commit = abs(value.translation.width) > width * 0.2 || abs(value.predictedEndTranslation.width) > width * 0.4
        settling = true; settleOffset = value.translation.width
        let next = commit ? adjacent(delta) : nil
        withAnimation(.easeOut(duration: 0.2)) { settleOffset = next == nil ? 0 : (delta > 0 ? -width : width) }
        transitionTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            var transaction = Transaction(); transaction.disablesAnimations = true
            withTransaction(transaction) {
                if let next { currentID = next }
                settleOffset = 0; settling = false
            }
        }
    }
    private func restoreCurrent() {
        guard !settling, !library.busy else { return }
        let remaining = ids.filter { $0 != currentID }
        let restored = currentID
        if !remaining.isEmpty { currentID = remaining[min(position, remaining.count - 1)] }
        library.restore(restored)
        if remaining.isEmpty { dismiss() }
    }
    private func preheat() {
        guard let asset else { return }
        var upcoming = Array(ids.dropFirst(position + 1).prefix(6))
        if let previous = adjacent(-1) { upcoming.append(previous) }
        ReviewImageCache.shared.preheat(upcoming.compactMap(library.asset), current: asset)
    }
}
