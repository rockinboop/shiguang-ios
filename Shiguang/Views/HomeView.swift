import SwiftUI
import Photos

struct ReviewSession: Identifiable {
    let id = UUID()
    let ids: [String]
    var demo = false
    var index = 0
    var filter: PhotoFilter = .photos
}

struct HomeView: View {
    @EnvironmentObject private var library: PhotoLibrary
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("photoGroupSize") private var photoGroupSize = 15
    @AppStorage("videoGroupSize") private var videoGroupSize = 15
    @State private var tab = 0
    @State private var filter: PhotoFilter = .photos
    @State private var batch: [String] = []
    @State private var session: ReviewSession?
    @State private var showSettings = false
    @State private var showPending = false
    @State private var confirmReset = false
    @State private var batchFilter: PhotoFilter?
    @State private var batchSize = 0
    @State private var previewNumber = 0

    private var activeFilter: PhotoFilter { tab == 1 ? .videos : filter }
    private var rotationEnabled: Bool {
        scenePhase == .active && library.authorized && tab != 2 && session == nil &&
        !showSettings && !showPending && !confirmReset && !batch.isEmpty && resumable == nil
    }
    var body: some View {
        ZStack {
            PhotoBackdrop(asset: tab == 2 ? nil : batch.first.flatMap(library.asset))
            VStack(spacing: 0) {
                if !library.authorized { permissionView }
                else if tab == 2 {
                    StatsView(showSettings: $showSettings, showPending: $showPending)
                } else { photoHome }
                if library.authorized { tabBar.padding(.bottom, 12) }
            }
        }
        .task {
            if let raw = library.ledger.checkpoint?.filter, let savedFilter = PhotoFilter(rawValue: raw) {
                if savedFilter == .videos { tab = 1 } else { filter = savedFilter }
            }
            library.refresh(); reloadBatch()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { library.refresh(); if session == nil { reloadBatch() } }
            else { ReviewImageCache.shared.endPreheating() }
        }
        .task(id: rotationEnabled ? previewNumber : nil) {
            guard rotationEnabled else { return }
            do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
            guard !Task.isCancelled, rotationEnabled else { return }
            reloadBatch(rotate: true)
        }
        .onChange(of: tab) { _ in reloadBatch() }
        .onChange(of: filter) { _ in reloadBatch() }
        .onChange(of: library.loading) { loading in if !loading && session == nil { reloadBatch() } }
        .onChange(of: showPending) { visible in
            if visible { ReviewImageCache.shared.endPreheating() } else if session == nil { reloadBatch() }
        }
        .onChange(of: showSettings) { visible in
            if visible { ReviewImageCache.shared.endPreheating() } else if session == nil { reloadBatch() }
        }
        .fullScreenCover(item: $session, onDismiss: { reloadBatch() }) { session in
            ReviewView(session: session, nextBatch: {
                library.batch(activeFilter, count: tab == 1 ? videoGroupSize : photoGroupSize)
            }).environmentObject(library)
        }
        .sheet(isPresented: $showSettings, onDismiss: { reloadBatch() }) { SettingsView().environmentObject(library) }
        .sheet(isPresented: $showPending, onDismiss: { reloadBatch() }) { PendingView().environmentObject(library) }
        .confirmationDialog("重新回顾所有照片？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("重置浏览记录") { library.resetBrowsing(); reloadBatch() }
        } message: { Text("待删除列表和已删除统计将保留。") }
    }

    private var permissionView: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "rectangle.stack.fill").font(.system(size: 72)).foregroundStyle(.indigo.gradient)
            Text("拾光相册整理").font(.system(size: 42, weight: .bold, design: .rounded))
            Text("重新遇见，值得留下的瞬间。")
                .font(.title3).foregroundStyle(.white.opacity(0.8))
            Text("浏览手机里的照片与视频，随手整理。\n可以只允许访问你选择的照片。")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
            if library.authorization == .denied || library.authorization == .restricted {
                Button("前往设置，允许访问照片") { openSettings() }.buttonStyle(PrimaryButton())
            } else {
                Button("开始整理") { Task { await library.authorize(); reloadBatch() } }.buttonStyle(PrimaryButton())
            }
            Text("照片通过系统照片库读取，整理记录保存在本机。")
                .font(.caption).foregroundStyle(.secondary).padding(.bottom, 28)
        }.padding(28)
    }

    private var photoHome: some View {
        VStack(spacing: 16) {
            HStack {
                Menu {
                    ForEach(PhotoFilter.allCases.filter { $0 != .videos }) { item in
                        Button { filter = item; tab = 0 } label: { Label(item.title, systemImage: item.icon) }
                            .accessibilityIdentifier("filter.\(item.rawValue)")
                    }
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "chevron.down").font(.caption)
                        Text(activeFilter.title).fontWeight(.semibold)
                        Text("\(tab == 1 ? videoGroupSize : photoGroupSize)")
                            .font(.caption2).padding(6).background(.white.opacity(0.2), in: Circle())
                    }.foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 11)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .accessibilityIdentifier("home.filter")
                Spacer()
                if !library.ledger.pending.isEmpty {
                    Button { showPending = true } label: {
                        Label("\(library.ledger.pending.count)", systemImage: "trash")
                            .padding(12).background(.ultraThinMaterial, in: Capsule())
                    }.foregroundStyle(.white).accessibilityLabel("查看待删除列表")
                }
            }.padding(.horizontal, 22).padding(.top, 16)

            if library.authorization == .limited {
                Button("当前仅能整理已授权的照片 · 管理权限", action: openSettings)
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 12)
            if batch.isEmpty {
                VStack(spacing: 18) {
                    Image(systemName: "sparkles").font(.system(size: 42)).foregroundStyle(.indigo)
                    Text(library.filtered(activeFilter).isEmpty ? "这里还没有照片" : "这一类已经回顾完了")
                        .font(.title2.bold())
                    Text("换一个分类，或重新遇见那些瞬间。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if !library.filtered(activeFilter).isEmpty {
                        Button("重新回顾") { confirmReset = true }.buttonStyle(.borderedProminent)
                    }
                }.padding()
            } else {
                GeometryReader { proxy in
                    let width = min(proxy.size.width * 0.49, 240.0)
                    let height = min(width * 1.36, proxy.size.height * 0.83)
                    ZStack {
                        ForEach(Array(batch.prefix(3).enumerated().reversed()), id: \.element) { index, id in
                            if let asset = library.asset(id) {
                                AssetImage(asset: asset, fill: true)
                                    .frame(width: width, height: height)
                                    .clipShape(RoundedRectangle(cornerRadius: 23))
                                    .overlay(RoundedRectangle(cornerRadius: 23).stroke(.white, lineWidth: 4))
                                    .shadow(color: .black.opacity(0.22), radius: 20, y: 12)
                                    .rotationEffect(.degrees(index == 1 ? -9 : (index == 2 ? 8 : 0)))
                                    .offset(x: index == 1 ? -width * 0.43 : (index == 2 ? width * 0.43 : 0), y: index == 0 ? 24 : -8)
                            }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { startReview() }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("开始回顾这一组，共 \(batch.count) 项")
                        .accessibilityValue("第 \(previewNumber) 组预览")
                        .accessibilityHint(resumable == nil ? "首页每十秒自动轮换" : "继续上次整理")
                        .accessibilityIdentifier("home.preview")
                        .accessibilityAddTraits(.isButton)
                }.frame(height: 370)
                Button(resumable == nil ? "轻点照片，开启回忆" : "继续上次整理") { startReview() }
                    .font(.subheadline).foregroundStyle(.white.opacity(0.6))
                    .accessibilityIdentifier("home.start")
            }
            Spacer(minLength: 20)
        }
    }

    private var tabBar: some View {
        HStack(spacing: 3) {
            tabButton("照片", icon: "rectangle.stack.fill", value: 0)
            tabButton("视频", icon: "play.rectangle.fill", value: 1)
            tabButton("统计", icon: "person.fill", value: 2)
        }.padding(6).background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
            .frame(maxWidth: 300).padding(.horizontal)
    }

    private func tabButton(_ title: String, icon: String, value: Int) -> some View {
        Button { tab = value } label: {
            VStack(spacing: 4) { Image(systemName: icon).font(.title3); Text(title).font(.caption2) }
                .frame(maxWidth: .infinity).padding(.vertical, 9)
                .foregroundStyle(tab == value ? Color(red: 0.53, green: 0.57, blue: 1) : .white)
                .background(tab == value ? Color.black.opacity(0.25) : .clear, in: Capsule())
        }.buttonStyle(.plain)
    }

    private var resumable: ReviewCheckpoint? {
        guard let saved = library.ledger.checkpoint, saved.filter == activeFilter.rawValue,
              saved.index < saved.ids.count else { return nil }
        return saved
    }

    private func startReview() {
        guard !library.loading, !batch.isEmpty else { return }
        session = ReviewSession(ids: batch, index: resumable?.index ?? 0, filter: activeFilter)
    }

    private func reloadBatch(rotate: Bool = false) {
        guard session == nil else { return }
        let count = tab == 1 ? videoGroupSize : photoGroupSize
        let next: [String]
        if let saved = resumable {
            next = saved.ids
        } else if !rotate && batchFilter == activeFilter && batchSize == count && !batch.isEmpty {
            // Metadata/iCloud updates refresh images, not the user's selected group.
            let valid = batch.filter {
                library.asset($0) != nil && !library.ledger.seen.contains($0) && library.ledger.pending[$0] == nil
            }
            next = valid.isEmpty ? library.batch(activeFilter, count: count) : valid
        } else {
            next = library.batch(activeFilter, count: count)
        }
        // Even a one-photo library starts a fresh ten-second interval on each tick.
        if rotate || next != batch { previewNumber += 1 }
        batch = next; batchFilter = activeFilter; batchSize = count
        if tab != 2 {
            let start = resumable?.index ?? 0
            ReviewImageCache.shared.preheat(Array(batch.dropFirst(start).prefix(6)).compactMap(library.asset))
        } else { ReviewImageCache.shared.endPreheating() }
    }
    private func openSettings() { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
}

struct PrimaryButton: ButtonStyle {
    var color: Color = .indigo
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity)
            .padding(.vertical, 18).background(color.opacity(configuration.isPressed ? 0.65 : 1), in: Capsule())
    }
}
