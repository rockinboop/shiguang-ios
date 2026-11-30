import SwiftUI
import Photos
import PhotosUI
import AVKit
import CoreLocation


/// Shared, bounded decoded-image cache. Prefetch uses exactly the display request options.
@MainActor final class ReviewImageCache {
    static let shared = ReviewImageCache()
    static let didPreload = Notification.Name("com.shiguang.preview-ready")
    let manager = PHCachingImageManager()
    private let cache = NSCache<NSString, UIImage>()
    private var planned: [PHAsset] = []
    private var activeWarm: (key: String, request: PHImageRequestID, token: UUID)?
    private var attempted = Set<String>()
    private var complete = Set<String>()
    private var blockedBy: String?
    private var timeout: Task<Void, Never>?
    private var memoryObserver: NSObjectProtocol?
    static let fullSize = CGSize(width: 1200, height: 1800)
    static let thumbSize = CGSize(width: 450, height: 600)
    init() {
        cache.totalCostLimit = 72 * 1024 * 1024; cache.countLimit = 24
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.endPreheating(); self?.cache.removeAllObjects(); self?.complete.removeAll() }
        }
    }
    func options(network: Bool = true) -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = network
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        return options
    }
    func key(_ asset: PHAsset, full: Bool) -> NSString {
        "\(asset.localIdentifier)-\(asset.modificationDate?.timeIntervalSince1970 ?? 0)-\(full)" as NSString
    }
    func image(_ asset: PHAsset, full: Bool) -> UIImage? { cache.object(forKey: key(asset, full: full)) }
    func isReady(_ asset: PHAsset) -> Bool {
        complete.contains(key(asset, full: true) as String) && image(asset, full: true) != nil
    }
    func store(_ image: UIImage, asset: PHAsset, full: Bool, final: Bool = true) {
        let key = key(asset, full: full)
        // A delayed degraded callback must never replace a prepared final preview.
        if !final && complete.contains(key as String) && cache.object(forKey: key) != nil { return }
        cache.setObject(image, forKey: key, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
        if final { complete.insert(key as String) }
        if complete.count > 128 { complete = Set(complete.filter { cache.object(forKey: $0 as NSString) != nil }) }
    }
    func displayReady(_ asset: PHAsset) {
        if blockedBy == asset.localIdentifier { blockedBy = nil; pump() }
    }
    func preheat(_ assets: [PHAsset], current: PHAsset? = nil) {
        // Preview only: at most six ahead plus one previous, with ONE network request.
        // Current iCloud download always wins; live/video resources stay on demand.
        planned = Array(assets.prefix(7))
        let keys = Set(planned.map { key($0, full: true) as String })
        attempted.formIntersection(keys)
        blockedBy = current.flatMap { isReady($0) ? nil : $0.localIdentifier }
        if let warm = activeWarm, !keys.contains(warm.key) || blockedBy != nil { cancelWarm() }
        pump()
    }
    private func cancelWarm() {
        if let warm = activeWarm { manager.cancelImageRequest(warm.request) }
        activeWarm = nil; timeout?.cancel(); timeout = nil
    }
    private func pump() {
        guard activeWarm == nil, blockedBy == nil,
              let asset = planned.first(where: { !isReady($0) && !attempted.contains(key($0, full: true) as String) }) else { return }
        let token = UUID()
        let cacheKey = key(asset, full: true) as String
        let options = options(network: UserDefaults.standard.object(forKey: "cloudPreload") as? Bool ?? true)
        options.deliveryMode = .highQualityFormat
        let request = manager.requestImage(for: asset, targetSize: Self.fullSize, contentMode: .aspectFit, options: options) { [weak self] image, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) == true
            guard !degraded else { return }
            Task { @MainActor in
                guard let self, self.activeWarm?.token == token else { return }
                if !cancelled, let image {
                    image.prepareForDisplay { [weak self] prepared in
                        Task { @MainActor in
                            guard let self, self.activeWarm?.token == token else { return }
                            if let prepared {
                                self.store(prepared, asset: asset, full: true)
                                NotificationCenter.default.post(name: Self.didPreload, object: asset.localIdentifier)
                            }
                            self.finishWarm(token: token)
                        }
                    }
                } else { self.finishWarm(token: token) }
            }
        }
        activeWarm = (cacheKey, request, token)
        timeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
            guard let self, self.activeWarm?.token == token else { return }
            self.manager.cancelImageRequest(request)
            self.finishWarm(token: token)
        }
    }
    private func finishWarm(token: UUID) {
        guard let warm = activeWarm, warm.token == token else { return }
        attempted.insert(warm.key)
        activeWarm = nil; timeout?.cancel(); timeout = nil
        pump()
    }
    func endPreheating() {
        cancelWarm(); planned = []; attempted = []; blockedBy = nil
    }
}

@MainActor final class MediaLoader: ObservableObject {
    @Published var image: UIImage?
    @Published var live: PHLivePhoto?
    @Published var player: AVPlayer?
    @Published var failure: String?
    @Published var progress: Double = 0
    @Published var replayAvailable = false
    @Published private(set) var videoMuted = true
    @Published private(set) var liveMuted = true
    @Published private(set) var livePlaybackID = 0
    @Published var audioError: String?
    private var ownsAudioSession = false
    private var muteObserver: NSKeyValueObservation?
    private var requests: [PHImageRequestID] = []
    private var richRequest: PHImageRequestID?
    private var videoEndObserver: NSObjectProtocol?
    private var playbackObserver: NSKeyValueObservation?
    private var settleTask: Task<Void, Never>?
    private var token = UUID()
    private let manager = ReviewImageCache.shared.manager
    private var activeAsset: PHAsset?
    private var full = false
    private var interacting = false
    private var settled = false
    private var richStarted = false
    private var richToken = UUID()
    private var pendingImage: UIImage?
    private var finalImageReceived = false

    init(asset: PHAsset? = nil, full: Bool = false) {
        if let asset { image = ReviewImageCache.shared.image(asset, full: full) ?? ReviewImageCache.shared.image(asset, full: !full) }
    }

    func load(_ asset: PHAsset, full: Bool) {
        stop()
        activeAsset = asset; self.full = full
        image = ReviewImageCache.shared.image(asset, full: full) ?? ReviewImageCache.shared.image(asset, full: !full)
        live = nil; failure = nil; progress = 0
        let generation = token
        if full && image == nil {
            requestImage(asset, size: ReviewImageCache.thumbSize, network: false, full: false, generation: generation)
        }
        if !full || !ReviewImageCache.shared.isReady(asset) {
            requestImage(asset, size: full ? ReviewImageCache.fullSize : ReviewImageCache.thumbSize, network: full, full: full, generation: generation)
        } else {
            finalImageReceived = true
            ReviewImageCache.shared.displayReady(asset)
        }
        scheduleSettledContent()
    }

    private func requestImage(_ asset: PHAsset, size: CGSize, network: Bool, full: Bool, generation: UUID) {
        let options = ReviewImageCache.shared.options(network: network)
        options.progressHandler = { [weak self] value, _, _, _ in
            Task { @MainActor in
                guard let self, self.token == generation, !self.interacting, abs(self.progress - value) > 0.05 else { return }
                self.progress = value
            }
        }
        requests.append(manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) { [weak self] image, info in
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let error = info?[PHImageErrorKey] as? Error
            guard let image else {
                Task { @MainActor in if self?.token == generation, let error { self?.failure = error.localizedDescription } }
                return
            }
            // UIKit prepares pixels off the UI thread before any image is installed in a view.
            image.prepareForDisplay { prepared in
                guard let prepared else { return }
                Task { @MainActor in
                    guard let self, self.token == generation else { return }
                    if self.finalImageReceived && (!full || degraded) { return }
                    ReviewImageCache.shared.store(prepared, asset: asset, full: full, final: !degraded)
                    if full && !degraded { ReviewImageCache.shared.displayReady(asset) }
                    if full && !degraded { self.finalImageReceived = true }
                    if self.interacting || (!self.settled && self.image != nil) { self.pendingImage = prepared }
                    else { self.image = prepared }
                }
            }
        })
    }

    func setInteracting(_ active: Bool) {
        guard interacting != active else { return }
        interacting = active
        if active {
            settled = false; settleTask?.cancel(); player?.pause(); richToken = UUID()
            if let request = richRequest {
                manager.cancelImageRequest(request); richRequest = nil
                if live == nil && player == nil { richStarted = false }
            }
        } else { scheduleSettledContent() }
    }

    private func scheduleSettledContent() {
        settleTask?.cancel()
        guard !interacting else { return }
        let generation = token
        settleTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
            guard let self, self.token == generation, !self.interacting else { return }
            self.settled = true
            if let pending = self.pendingImage { self.image = pending; self.pendingImage = nil }
            if let asset = self.activeAsset, self.full { self.loadRichContent(asset, generation: generation) }
            if !self.replayAvailable { self.player?.play() }
        }
    }

    private func loadRichContent(_ asset: PHAsset, generation: UUID) {
        guard !richStarted else { return }
        richStarted = true
        let richGeneration = richToken
        if asset.mediaType == .video {
            let options = PHVideoRequestOptions(); options.isNetworkAccessAllowed = true
            richRequest = manager.requestPlayerItem(forVideo: asset, options: options) { [weak self] item, info in
                Task { @MainActor in
                    guard let self, self.token == generation, self.richToken == richGeneration else { return }
                    self.richRequest = nil
                    guard !self.interacting else { self.richStarted = false; return }
                    if let item {
                        let player = AVPlayer(playerItem: item)
                        player.isMuted = true
                        player.actionAtItemEnd = .pause
                        self.player = player
                        self.muteObserver = player.observe(\.isMuted, options: [.new]) { [weak self, weak player] _, _ in
                            Task { @MainActor in
                                guard let self, self.token == generation, let player, self.player === player,
                                      self.videoMuted != player.isMuted else { return }
                                self.setVideoMuted(player.isMuted)
                            }
                        }
                        self.playbackObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self, weak player] _, _ in
                            Task { @MainActor in
                                guard let self, self.token == generation, let player, self.player === player else { return }
                                if player.timeControlStatus == .playing { self.replayAvailable = false }
                            }
                        }
                        self.videoEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self, weak player] _ in
                            Task { @MainActor in
                                guard let self, self.token == generation, let player, self.player === player else { return }
                                // Native Play must have a valid starting point after EOF, without auto-looping.
                                player.pause()
                                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
                                    Task { @MainActor in
                                        guard finished, self.token == generation, self.player === player else { return }
                                        self.replayAvailable = true
                                    }
                                }
                            }
                        }
                        player.play()
                    }
                    else if !(info?[PHImageCancelledKey] as? Bool ?? false) { self.failure = "视频暂时无法加载" }
                }
            }
        } else if asset.mediaSubtypes.contains(.photoLive) {
            let options = PHLivePhotoRequestOptions()
            options.isNetworkAccessAllowed = true; options.deliveryMode = .highQualityFormat
            richRequest = manager.requestLivePhoto(for: asset, targetSize: CGSize(width: 1000, height: 1400), contentMode: .aspectFit, options: options) { [weak self] photo, info in
                Task { @MainActor in
                    guard let self, self.token == generation, self.richToken == richGeneration else { return }
                    guard !(info?[PHImageCancelledKey] as? Bool ?? false) else { return }
                    self.richRequest = nil
                    guard !self.interacting else { self.richStarted = false; return }
                    self.live = photo
                }
            }
        }
    }

    func toggleVideoSound() { setVideoMuted(!videoMuted) }

    func toggleLiveSound() {
        guard live != nil else { return }
        if liveMuted {
            do {
                try activateAudioSession()
                liveMuted = false
                // Opening sound requests a fresh full playback, including while already playing.
                livePlaybackID += 1
            } catch {
                liveMuted = true
                try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
                audioError = "请稍后重试，或检查当前音频设备。"
            }
        } else { muteLiveSound() }
    }

    func muteLiveSound() {
        liveMuted = true
        releaseAudioSession()
    }

    private func activateAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .moviePlayback)
        try session.setActive(true)
        ownsAudioSession = true
    }

    func setVideoMuted(_ muted: Bool) {
        guard let player else { return }
        if muted {
            player.isMuted = true
            videoMuted = player.isMuted
            releaseAudioSession()
        } else {
            do {
                try activateAudioSession()
                player.volume = 1
                player.isMuted = false
                videoMuted = player.isMuted
            } catch {
                player.isMuted = true
                videoMuted = true
                try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
                audioError = "请稍后重试，或检查当前音频设备。"
            }
        }
    }

    private func releaseAudioSession() {
        guard ownsAudioSession else { return }
        ownsAudioSession = false
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.ambient, mode: .default)
    }

    func replayVideo() {
        guard let player else { return }
        let generation = token
        replayAvailable = false
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            Task { @MainActor in
                guard let self, self.token == generation, finished, let player, self.player === player, !self.interacting else { return }
                player.play()
            }
        }
    }

    func stop() {
        token = UUID(); richToken = UUID(); settleTask?.cancel(); settleTask = nil
        requests.forEach { manager.cancelImageRequest($0) }; requests = []
        if let request = richRequest { manager.cancelImageRequest(request) }; richRequest = nil
        if let observer = videoEndObserver { NotificationCenter.default.removeObserver(observer) }; videoEndObserver = nil
        playbackObserver?.invalidate(); playbackObserver = nil
        muteObserver?.invalidate(); muteObserver = nil
        player?.isMuted = true
        player?.pause(); player = nil; replayAvailable = false
        videoMuted = true; liveMuted = true; livePlaybackID = 0
        audioError = nil; releaseAudioSession()
        activeAsset = nil; pendingImage = nil; settled = false; richStarted = false; finalImageReceived = false
    }
}

struct LivePhotoSurface: UIViewRepresentable {
    let photo: PHLivePhoto
    let muted: Bool
    let autoplay: Bool
    let playbackAllowed: Bool
    let playbackID: Int
    final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        var playing = false
        var autoplayStarted = false
        var playbackID = 0
        var manualPlayback = false
        var allowed = true
        var muted = true
        var restartID: Int?
        var restartToken = UUID()
        var preparing = false
        var ended = false

        func cancelRestart() {
            restartToken = UUID(); restartID = nil; preparing = false
        }
        func updateAccessibility(_ view: PHLivePhotoView) {
            let sound = view.isMuted ? "静音" : "有声"
            let state = preparing ? "正在准备重播" : (playing ? (manualPlayback ? "从头播放" : "正在播放") : (ended ? "播放结束" : "未播放"))
            view.accessibilityValue = "\(sound) · \(state)"
        }
        func livePhotoView(_ livePhotoView: PHLivePhotoView, willBeginPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            playing = true; preparing = false; ended = false
            updateAccessibility(livePhotoView)
        }
        func livePhotoView(_ livePhotoView: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            playing = false
            if !preparing { ended = true }
            updateAccessibility(livePhotoView)
        }
        func restart(_ view: PHLivePhotoView, request: Int) {
            guard restartID != request else { return }
            cancelRestart()
            restartID = request; preparing = true; ended = false; playing = false
            manualPlayback = true; autoplayStarted = true
            let generation = restartToken
            let expectedPhoto = view.livePhoto
            // A start request alone may leave an in-flight silent playback running.
            // Stop first; start a fresh full playback on the next UI turn.
            view.stopPlayback()
            updateAccessibility(view)
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, self.restartToken == generation,
                      self.allowed, !self.muted, view.livePhoto === expectedPhoto else { return }
                self.playbackID = request
                self.restartID = nil
                view.isMuted = false
                view.startPlayback(with: .full)
                // "从头播放" is set only by the native willBegin callback, not by the button.
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.delegate = context.coordinator
        // The review canvas owns swipes; native long-press playback must not compete.
        view.playbackGestureRecognizer.isEnabled = false
        view.isAccessibilityElement = true
        view.accessibilityLabel = "实况照片"
        view.accessibilityIdentifier = "review.livePhoto"
        return view
    }
    func updateUIView(_ view: PHLivePhotoView, context: Context) {
        let coordinator = context.coordinator
        coordinator.allowed = playbackAllowed; coordinator.muted = muted
        if view.livePhoto !== photo {
            coordinator.cancelRestart()
            view.stopPlayback(); view.livePhoto = photo
            coordinator.playing = false; coordinator.autoplayStarted = false
            coordinator.manualPlayback = false; coordinator.ended = false
        }
        view.isMuted = muted
        if muted && coordinator.restartID != nil { coordinator.cancelRestart() }
        guard playbackAllowed else {
            coordinator.cancelRestart()
            view.stopPlayback(); coordinator.playing = false
            coordinator.manualPlayback = false; coordinator.autoplayStarted = false
            coordinator.updateAccessibility(view)
            return
        }
        // Do not consume a replay request while swiping or in the background.
        if !muted && coordinator.playbackID != playbackID {
            coordinator.restart(view, request: playbackID)
        } else if autoplay && !coordinator.autoplayStarted && !coordinator.preparing {
            coordinator.autoplayStarted = true; coordinator.manualPlayback = false
            view.startPlayback(with: .full)
        } else if !autoplay && coordinator.playing && !coordinator.manualPlayback {
            view.stopPlayback(); coordinator.playing = false
        }
        coordinator.updateAccessibility(view)
    }
    static func dismantleUIView(_ view: PHLivePhotoView, coordinator: Coordinator) {
        coordinator.allowed = false; coordinator.cancelRestart()
        view.delegate = nil; view.stopPlayback()
    }
}

struct AssetImage: View {
    let asset: PHAsset
    var fill = false
    var deferUpdates = false
    @StateObject private var loader = MediaLoader()
    var body: some View {
        GeometryReader { proxy in
            Group {
                if let image = loader.image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
                } else {
                    ZStack { Color.white.opacity(0.06); Image(systemName: "photo").foregroundStyle(.secondary) }
                }
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
        .task(id: asset.localIdentifier) { loader.setInteracting(deferUpdates); loader.load(asset, full: false) }
        .onReceive(NotificationCenter.default.publisher(for: ReviewImageCache.didPreload)) { notification in
            if loader.image == nil, notification.object as? String == asset.localIdentifier {
                loader.load(asset, full: false)
            }
        }
        .onChange(of: deferUpdates) { loader.setInteracting($0) }
        .onDisappear { loader.stop() }
        .accessibilityLabel("照片缩略图")
    }
}

struct FullMedia: View, Equatable {
    static func == (lhs: FullMedia, rhs: FullMedia) -> Bool {
        lhs.asset.localIdentifier == rhs.asset.localIdentifier && lhs.asset.modificationDate == rhs.asset.modificationDate && lhs.isInteracting == rhs.isInteracting
    }
    var isInteracting: Bool
    let asset: PHAsset
    @StateObject private var loader: MediaLoader
    init(asset: PHAsset, isInteracting: Bool = false) {
        self.asset = asset; self.isInteracting = isInteracting
        _loader = StateObject(wrappedValue: MediaLoader(asset: asset, full: true))
    }
    @AppStorage("liveAutoplay") private var autoplay = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var speeding = false
    var body: some View {
        GeometryReader { proxy in
            let ratio = CGFloat(asset.pixelWidth) / CGFloat(max(asset.pixelHeight, 1))
            let width = min(proxy.size.width, proxy.size.height * ratio)
            let height = width / max(ratio, 0.01)
            media.frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if loader.player != nil || loader.live != nil { soundButton }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .task(id: asset.localIdentifier) { loader.setInteracting(isInteracting); loader.load(asset, full: true) }
        .onChange(of: isInteracting) { loader.setInteracting($0) }
        .onDisappear { loader.stop() }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                loader.player?.pause(); loader.setVideoMuted(true); loader.muteLiveSound()
            }
        }
        .alert("暂时无法打开声音", isPresented: Binding(get: { loader.audioError != nil }, set: { if !$0 { loader.audioError = nil } })) {
            Button("知道了") { loader.audioError = nil }
        } message: { Text(loader.audioError ?? "") }
    }
    private var soundButton: some View {
        let video = loader.player != nil
        let muted = video ? loader.videoMuted : loader.liveMuted
        return Button {
            if video { loader.toggleVideoSound() } else { loader.toggleLiveSound() }
        } label: {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white).frame(width: 44, height: 44)
                .background(.black, in: Circle())
        }
        .buttonStyle(.plain).padding(10)
        .accessibilityLabel((muted ? "打开" : "关闭") + (video ? "视频声音" : "实况声音"))
        .accessibilityValue(muted ? "静音" : "有声")
        .accessibilityIdentifier(video ? "review.videoSound" : "review.liveSound")
    }
    private var media: some View {
        ZStack {
            if let player = loader.player {
                VideoPlayer(player: player)
                    .overlay {
                        if loader.replayAvailable {
                            Button(action: loader.replayVideo) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 32, weight: .semibold)).foregroundStyle(.white)
                                    .frame(width: 76, height: 76).background(.ultraThinMaterial, in: Circle())
                            }.buttonStyle(.plain).accessibilityLabel("重新播放")
                        }
                    }
                    .accessibilityIdentifier("review.video")
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.35)
                        .sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { value in
                            if case .second(true, _) = value, !speeding, player.rate > 0 {
                                speeding = true; player.rate = 2
                            }
                        }
                        .onEnded { _ in
                            if speeding { speeding = false; if player.rate > 0 { player.rate = 1 } }
                        })
            } else if let live = loader.live {
                LivePhotoSurface(photo: live, muted: loader.liveMuted, autoplay: autoplay,
                                 playbackAllowed: !isInteracting && scenePhase == .active,
                                 playbackID: loader.livePlaybackID)
            } else if let image = loader.image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if let failure = loader.failure {
                VStack(spacing: 16) {
                    Image(systemName: "icloud.slash").font(.largeTitle)
                    Text(failure).font(.caption).multilineTextAlignment(.center)
                    Button("重新加载") { loader.load(asset, full: true) }.buttonStyle(.bordered)
                }.padding()
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(loader.progress > 0 ? "正在从 iCloud 载入 \(Int(loader.progress * 100))%" : "正在载入")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct PhotoBackdrop: View, Equatable {
    var asset: PHAsset?
    var isInteracting = false
    static func == (lhs: PhotoBackdrop, rhs: PhotoBackdrop) -> Bool {
        lhs.asset?.localIdentifier == rhs.asset?.localIdentifier && lhs.asset?.modificationDate == rhs.asset?.modificationDate && lhs.isInteracting == rhs.isInteracting
    }
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: [Color(red: 0.24, green: 0.29, blue: 0.34), Color(red: 0.16, green: 0.12, blue: 0.22), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                if let asset { AssetImage(asset: asset, fill: true, deferUpdates: isInteracting).blur(radius: 70).scaleEffect(1.25).opacity(0.65) }
                LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

struct GlassButton: View {
    let icon: String
    let label: String
    var tint: Color = .white
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3.weight(.medium)).foregroundStyle(tint)
                .frame(width: 48, height: 48)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.14)))
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

@MainActor final class PhotoPlace: ObservableObject {
    @Published var title = "未记录位置"
    private let geocoder = CLGeocoder()
    private var cache: [String: String] = [:]
    func load(_ asset: PHAsset?) async {
        geocoder.cancelGeocode()
        guard let location = asset?.location else { title = "未记录位置"; return }
        let key = String(format: "%.4f,%.4f", location.coordinate.latitude, location.coordinate.longitude)
        if let found = cache[key] { title = found; return }
        title = "正在读取位置…"
        do {
            let marks = try await geocoder.reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "zh_CN"))
            guard !Task.isCancelled else { return }
            let mark = marks.first
            var parts: [String] = []
            for value in [mark?.locality ?? mark?.administrativeArea, mark?.subLocality, mark?.name] {
                if let value, !value.isEmpty, !parts.contains(value) { parts.append(value) }
            }
            let result = parts.isEmpty ? "已记录位置（地址暂不可用）" : parts.joined(separator: " · ")
            cache[key] = result; title = result
        } catch {
            guard !Task.isCancelled else { return }
            title = "已记录位置（地址暂不可用）"
        }
    }
}

struct PhotoShare: Identifiable {
    let id = UUID()
    let url: URL
    let directory: URL
    func cleanUp() { try? FileManager.default.removeItem(at: directory) }
    static func prepare(_ asset: PHAsset) async throws -> PhotoShare {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: [PHAssetResourceType] = asset.mediaType == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        guard let resource = preferred.compactMap({ kind in resources.first { $0.type == kind } }).first else {
            throw NSError(domain: "Shiguang.Share", code: 1, userInfo: [NSLocalizedDescriptionKey: "这项内容暂时无法导出"])
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("photo-share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent((resource.originalFilename as NSString).lastPathComponent)
        do {
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
            try Task.checkCancellation()
            return PhotoShare(url: url, directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

struct PhotoShareSheet: UIViewControllerRepresentable {
    let share: PhotoShare
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [share.url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Recalculate the arc for each interpolated animation frame; animating a plain offset
/// would interpolate only its endpoints and produce another straight line on release.
struct PhotoSwipeArc: GeometryEffect {
    var offset: CGSize
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(offset.width, offset.height) }
        set { offset = CGSize(width: newValue.first, height: newValue.second) }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let position = SwipeTrajectory.offset(x: offset.width, y: offset.height, width: size.width, height: size.height)
        return ProjectionTransform(CGAffineTransform(translationX: position.width, y: position.height))
    }
}
