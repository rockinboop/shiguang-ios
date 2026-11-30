import Foundation

@main struct ReviewLedgerTests {
    static var passed = 0
    static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        guard condition() else { fatalError("FAIL: \(name)") }
        passed += 1
        print("PASS: \(name)")
    }
    static func main() throws {
        var ledger = ReviewLedger()
        ledger.decide(id: "a", kind: .photo, delete: true)
        check(ledger.pending["a"] == .photo && ledger.deleted.isEmpty, "staging never counts as completed deletion")
        let before = ledger
        // A cancelled/failed OS transaction must leave this exact state intact.
        let roundTrip = try JSONDecoder().decode(ReviewLedger.self, from: JSONEncoder().encode(ledger))
        check(roundTrip == before, "pending deletion survives restart and failed transaction")
        check(ledger.undo() == "a" && ledger.pending.isEmpty && !ledger.seen.contains("a"), "undo restores eligibility and removes pending deletion")
        check(ledger.viewed[.photo] == 0, "undo rolls back first review count")
        ledger.decide(id: "a", kind: .photo, delete: false)
        ledger.decide(id: "a", kind: .photo, delete: true)
        _ = ledger.undo()
        check(ledger.seen.contains("a") && ledger.viewed[.photo] == 1, "undo repeated review preserves earlier review")
        ledger.decide(id: "b", kind: .video, delete: true)
        ledger.decide(id: "c", kind: .screenshot, delete: true)
        ledger.commitDeletion(ids: ["b"])
        check(ledger.deleted[.video] == 1 && ledger.pending["c"] == .screenshot, "commit only confirms IDs in successful transaction")
        ledger.commitDeletion(ids: ["b"])
        check(ledger.deleted[.video] == 1, "repeated completion is idempotent")
        check(!ledger.history.contains { $0.id == "b" }, "system-deleted items cannot be undone in app")
        ledger.reconcile(available: ["a", "d"])
        check(ledger.pending.isEmpty && ledger.deleted[.screenshot] == nil, "revoked access or external deletion does not fabricate deletion statistics")
        let batch = ledger.batch(from: ["a", "a", "d", "e", "e"], count: 10)
        check(Set(batch) == ["d", "e"] && batch.count == 2, "random batch excludes seen items and contains no duplicates")
        check(ledger.batch(from: ["d"], count: -1).isEmpty, "invalid batch length is safe")
        ledger.decide(id: "d", kind: .photo, delete: true)
        ledger.resetBrowsing()
        check(ledger.pending["d"] != nil && ledger.deleted[.video] == 1 && ledger.seen == ["d"], "reset keeps pending deletion and lifetime deleted counts")
        ledger.restore("d")
        check(ledger.pending.isEmpty && !ledger.history.contains { $0.id == "d" }, "restoring pending item removes stale undo actions")
        let start = SwipeTrajectory.offset(x: 0, y: 0, width: 400, height: 600)
        let left = SwipeTrajectory.offset(x: -240, y: 0, width: 400, height: 600)
        let right = SwipeTrajectory.offset(x: 240, y: 0, width: 400, height: 600)
        let end = SwipeTrajectory.offset(x: 480, y: 0, width: 400, height: 600)
        check(start.width == 0 && start.height == 0 && abs(end.height) < 0.001, "arc starts and ends on the original horizontal level")
        check(left.height < 0 && left.height >= -100 && left.height == right.height && left.width == -right.width, "both swipe directions retain a gentle symmetric upward arc")
        check(SwipeTrajectory.offset(x: 0, y: -180, width: 400, height: 600).height == -180, "vertical deletion continues to follow the finger")
        check(SwipeTrajectory.offset(x: 0, y: 0, width: 0, height: 0).height == 0, "zero-size layout remains finite")
        let oldJSON = try JSONEncoder().encode(ReviewLedger())
        var legacy = try JSONSerialization.jsonObject(with: oldJSON) as! [String: Any]
        legacy.removeValue(forKey: "checkpoint")
        let legacyLedger = try JSONDecoder().decode(ReviewLedger.self, from: JSONSerialization.data(withJSONObject: legacy))
        check(legacyLedger.checkpoint == nil, "existing records without a checkpoint remain compatible")
        var saved = ReviewLedger()
        saved.checkpoint = ReviewCheckpoint(ids: ["a", "b", "c", "d"], index: 2, filter: "live")
        saved.decide(id: "a", kind: .photo, delete: true)
        let restored = try JSONDecoder().decode(ReviewLedger.self, from: JSONEncoder().encode(saved))
        check(restored == saved && restored.checkpoint?.index == 2, "batch order, position, filter and pending decisions survive relaunch")
        saved.reconcile(available: ["b", "c", "d"])
        check(saved.checkpoint?.ids == ["b", "c", "d"] && saved.checkpoint?.index == 1,
              "external deletion before the cursor preserves the same current photo")
        saved.reconcile(available: ["b", "d"])
        check(saved.checkpoint?.ids == ["b", "d"] && saved.checkpoint?.index == 1,
              "missing current photo advances safely to the next available item")
        saved.checkpoint = ReviewCheckpoint(ids: ["b", "d"], index: 2, filter: "photos")
        saved.reconcile(available: ["d"])
        check(saved.checkpoint?.index == 1, "completed batch stays completed after deletion")
        saved.resetBrowsing()
        check(saved.checkpoint == nil, "explicit browsing reset clears the resumable session")
        for size in [1, 5, 15, 50] {
            var cycle = ReviewLedger()
            let pool = (0..<103).map { "photo-\($0)" }
            var encountered = Set<String>()
            var unique = true
            while true {
                let next = cycle.batch(from: pool + pool.prefix(5), count: size)
                if next.isEmpty { break }
                unique = unique && Set(next).count == next.count && encountered.isDisjoint(with: next)
                for (i, id) in next.enumerated() { cycle.decide(id: id, kind: .photo, delete: i % 2 == 0) }
                encountered.formUnion(next)
            }
            check(unique, "random coverage size \(size) excludes duplicates across groups")
            check(encountered == Set(pool), "random cycle size \(size) covers every eligible photo")
        }
        print("\(passed) checks passed")
    }
}
