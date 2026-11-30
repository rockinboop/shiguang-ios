import Foundation

enum MediaKind: String, Codable, CaseIterable {
    case photo, screenshot, video
    var title: String { switch self { case .photo: return "照片"; case .screenshot: return "截图"; case .video: return "视频" } }
}

struct ReviewEntry: Codable, Equatable {
    let id: String
    let kind: MediaKind
    let delete: Bool
    let previouslySeen: Bool
}

/// Keeps the original batch, including reviewed/pending items, for reversible navigation.
struct ReviewCheckpoint: Codable, Equatable {
    var ids: [String]
    var index: Int
    var filter: String

    func reconciled(available: Set<String>) -> ReviewCheckpoint? {
        let position = min(max(0, index), ids.count)
        let remaining = ids.filter { available.contains($0) }
        guard !remaining.isEmpty else { return nil }
        return ReviewCheckpoint(ids: remaining,
                                index: ids.prefix(position).filter { available.contains($0) }.count,
                                filter: filter)
    }
}

/// Only a successful PhotoKit transaction may move pending IDs into deleted counts.
struct ReviewLedger: Codable, Equatable {
    private(set) var seen: Set<String> = []
    private(set) var pending: [String: MediaKind] = [:]
    private(set) var history: [ReviewEntry] = []
    private(set) var viewed: [MediaKind: Int] = [:]
    private(set) var deleted: [MediaKind: Int] = [:]
    var checkpoint: ReviewCheckpoint?

    mutating func decide(id: String, kind: MediaKind, delete: Bool) {
        guard pending[id] == nil else { return }
        let alreadySeen = seen.contains(id)
        history.append(ReviewEntry(id: id, kind: kind, delete: delete, previouslySeen: alreadySeen))
        seen.insert(id)
        if !alreadySeen { viewed[kind, default: 0] += 1 }
        if delete { pending[id] = kind }
    }

    @discardableResult mutating func undo() -> String? {
        guard let last = history.popLast() else { return nil }
        pending.removeValue(forKey: last.id)
        if !last.previouslySeen {
            seen.remove(last.id)
            viewed[last.kind] = max(0, viewed[last.kind, default: 0] - 1)
        }
        return last.id
    }

    mutating func restore(_ id: String) {
        pending.removeValue(forKey: id)
        history.removeAll { $0.id == id }
    }

    mutating func commitDeletion(ids: Set<String>) {
        for id in ids {
            if let kind = pending.removeValue(forKey: id) { deleted[kind, default: 0] += 1 }
        }
        history.removeAll { ids.contains($0.id) }
    }

    mutating func reconcile(available: Set<String>) {
        // External deletions / revoked limited access do not count as our deletions.
        pending = pending.filter { available.contains($0.key) }
        history.removeAll { !available.contains($0.id) }
        checkpoint = checkpoint?.reconciled(available: available)
    }

    mutating func resetBrowsing() {
        checkpoint = nil
        seen = Set(pending.keys)
        viewed = [:]
        history = history.filter { $0.delete && pending[$0.id] != nil }
    }

    func batch(from ids: [String], count: Int) -> [String] {
        Array(Set(ids).subtracting(seen).subtracting(pending.keys).shuffled().prefix(max(0, count)))
    }
}
