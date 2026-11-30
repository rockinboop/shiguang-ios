import SwiftUI
import Photos
import PhotosUI
import AVKit

enum PhotoFilter: String, CaseIterable, Identifiable {
    case photos, mixed, screenshots, selfies, live, animated, long, recent, videos
    var id: String { rawValue }
    var title: String {
        switch self {
        case .photos: return "照片"; case .mixed: return "照片与视频"; case .screenshots: return "截图"
        case .selfies: return "自拍"; case .live: return "实况"; case .animated: return "动图"
        case .long: return "长图"; case .recent: return "最近照片"; case .videos: return "视频"
        }
    }
    var icon: String {
        switch self {
        case .photos, .mixed: return "photo.on.rectangle.angled"; case .screenshots: return "viewfinder"
        case .selfies: return "person.crop.square"; case .live: return "livephoto"; case .animated: return "square.stack.3d.up"
        case .long: return "rectangle.portrait"; case .recent: return "clock"; case .videos: return "play.rectangle.fill"
        }
    }
}

enum PendingDeletionResult {
    case completed
    case cancelled
    case notStarted
    case failed(String)
}

extension PHAsset {
    var reviewKind: MediaKind {
        mediaType == .video ? .video : (mediaSubtypes.contains(.photoScreenshot) ? .screenshot : .photo)
    }
}

@MainActor final class PhotoLibrary: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var assets: [PHAsset] = []
    @Published private(set) var ledger = ReviewLedger()
    @Published var error: String?
    @Published private(set) var busy = false
    @Published private(set) var loading = false
    let images = PHCachingImageManager()
    private var byID: [String: PHAsset] = [:]
    private var selfieIDs: Set<String> = []
    private var animatedIDs: Set<String> = []
    private let ledgerURL: URL
    private var canPersist = true
    private var refreshAgain = false
    private let libraryQueue = DispatchQueue(label: "com.shiguang.photo-metadata", qos: .userInitiated)
    private let persistenceQueue = DispatchQueue(label: "com.shiguang.ledger", qos: .utility)

    override init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        ledgerURL = folder.appendingPathComponent("review-ledger.json")
        super.init()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: ledgerURL.path) {
                ledger = try JSONDecoder().decode(ReviewLedger.self, from: Data(contentsOf: ledgerURL))
            }
        } catch {
            canPersist = false
            self.error = "整理记录读取失败，原文件保留。本次会话的整理记录暂时无法保存。\(error.localizedDescription)"
        }
        PHPhotoLibrary.shared().register(self)
    }

    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
    var authorized: Bool { authorization == .authorized || authorization == .limited }
    func asset(_ id: String) -> PHAsset? { byID[id] }

    func authorize() async {
        authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        refresh()
    }

    func refresh() {
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard authorized else { assets = []; byID = [:]; return }
        guard !busy else { refreshAgain = true; return }
        guard !loading else { refreshAgain = true; return }
        loading = true; refreshAgain = false
        // PhotoKit object enumeration can take over a second on a large iCloud library.
        // Both fetching and dictionary/album construction happen off the UI thread.
        libraryQueue.async { [weak self] in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let result = PHAsset.fetchAssets(with: options)
            var fetched: [PHAsset] = []
            result.enumerateObjects { asset, _, _ in
                if asset.mediaType == .image || asset.mediaType == .video { fetched.append(asset) }
            }
            let lookup = Dictionary(uniqueKeysWithValues: fetched.map { ($0.localIdentifier, $0) })
            let available = Set(lookup.keys)
            let selfies = Self.smartAlbum(.smartAlbumSelfPortraits)
            let animated = Self.smartAlbum(.smartAlbumAnimated)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.loading = false
                self.authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                guard self.authorized else { self.assets = []; self.byID = [:]; return }
                guard !self.busy else { self.refreshAgain = true; return }
                self.assets = fetched; self.byID = lookup
                self.selfieIDs = selfies; self.animatedIDs = animated
                self.ledger.reconcile(available: available)
                self.persist()
                if self.refreshAgain { self.refresh() }
            }
        }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    nonisolated private static func smartAlbum(_ subtype: PHAssetCollectionSubtype) -> Set<String> {
        var ids = Set<String>()
        let collections = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
        collections.enumerateObjects { collection, _, _ in
            PHAsset.fetchAssets(in: collection, options: nil).enumerateObjects { asset, _, _ in ids.insert(asset.localIdentifier) }
        }
        return ids
    }

    func filtered(_ filter: PhotoFilter) -> [PHAsset] {
        assets.filter { asset in
            switch filter {
            case .photos: return asset.mediaType == .image && !asset.mediaSubtypes.contains(.photoScreenshot)
            case .mixed: return true
            case .screenshots: return asset.mediaSubtypes.contains(.photoScreenshot)
            case .selfies: return selfieIDs.contains(asset.localIdentifier)
            case .live: return asset.mediaSubtypes.contains(.photoLive)
            case .animated: return animatedIDs.contains(asset.localIdentifier)
            case .long: return asset.mediaType == .image && asset.pixelHeight > asset.pixelWidth * 2
            case .recent: return asset.mediaType == .image && (asset.creationDate ?? .distantPast) > Date().addingTimeInterval(-30 * 86400)
            case .videos: return asset.mediaType == .video
            }
        }
    }

    func batch(_ filter: PhotoFilter, count: Int) -> [String] {
        ledger.batch(from: filtered(filter).map(\.localIdentifier), count: count)
    }

    func savePosition(ids: [String], index: Int, filter: PhotoFilter) {
        let checkpoint = ReviewCheckpoint(ids: ids, index: min(max(0, index), ids.count), filter: filter.rawValue)
        guard ledger.checkpoint != checkpoint else { return }
        ledger.checkpoint = checkpoint
        persist()
    }

    func clearPosition() {
        guard ledger.checkpoint != nil else { return }
        ledger.checkpoint = nil
        persist()
    }

    func sameDay(as asset: PHAsset) -> [String] {
        guard let date = asset.creationDate else { return [asset.localIdentifier] }
        return assets.filter { other in
            guard let otherDate = other.creationDate else { return false }
            return Calendar.current.isDate(date, inSameDayAs: otherDate)
        }.sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }.map(\.localIdentifier)
    }

    func decide(_ id: String, delete: Bool) {
        guard !busy, let asset = byID[id] else { return }
        ledger.decide(id: id, kind: asset.reviewKind, delete: delete)
        persist()
    }
    func undo() -> String? { guard !busy else { return nil }; let id = ledger.undo(); persist(); return id }
    func restore(_ id: String) { guard !busy else { return }; ledger.restore(id); persist() }
    func resetBrowsing() { guard !busy else { return }; ledger.resetBrowsing(); persist() }

    func deletePending() async -> PendingDeletionResult {
        guard !busy else { return .notStarted }
        let selected = ledger.pending.keys.compactMap { byID[$0] }
        guard !selected.isEmpty else { return .notStarted }
        let ids = Set(selected.map(\.localIdentifier))
        busy = true
        defer { busy = false; refresh() }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(selected as NSArray)
            }
            ledger.commitDeletion(ids: ids)
            persist()
            refresh()
            return .completed
        } catch {
            let detail = error as NSError
            if detail.domain == PHPhotosError.errorDomain && detail.code == PHPhotosError.Code.userCancelled.rawValue {
                return .cancelled
            }
            return .failed(error.localizedDescription)
        }
    }

    func toggleFavorite(_ id: String) async {
        guard !busy, let asset = byID[id] else { return }
        busy = true
        defer { busy = false; refresh() }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest(for: asset).isFavorite = !asset.isFavorite
            }
            refresh()
        } catch { self.error = "收藏未更新。\(error.localizedDescription)" }
    }

    private func persist() {
        guard canPersist else { return }
        let snapshot = ledger
        let url = ledgerURL
        persistenceQueue.async { [weak self] in
            do { try JSONEncoder().encode(snapshot).write(to: url, options: .atomic) }
            catch {
                Task { @MainActor in self?.error = "整理记录保存失败。\(error.localizedDescription)" }
            }
        }
    }
}
