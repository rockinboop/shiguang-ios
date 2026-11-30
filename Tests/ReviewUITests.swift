import XCTest

final class ReviewUITests: XCTestCase {
    @MainActor private func selectPhotoFilter(_ app: XCUIApplication) {
        app.buttons["照片"].tap()
        let menu = app.buttons["home.filter"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let photos = app.buttons["filter.photos"]
        XCTAssertTrue(photos.waitForExistence(timeout: 4)); photos.tap()
    }

    @MainActor func testHomeRotatesEveryTenSecondsAndPausesForResume() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("只使用模拟器示例照片")
        #endif
        let app = XCUIApplication()
        app.launchArguments += ["-photoGroupSize", "5"]
        app.launch()
        XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 15))
        app.buttons["统计"].tap()
        app.buttons["重置浏览记录"].tap()
        app.buttons.matching(identifier: "重置浏览记录").allElementsBoundByIndex.last?.tap()
        selectPhotoFilter(app)
        let preview = app.descendants(matching: .any)["home.preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        // Observe a real tick first: entering the tab and selecting the same filter
        // already consumes several seconds, so test time is not the timer's origin.
        let initial = preview.value as? String
        let firstTick = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", initial ?? ""), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [firstTick], timeout: 12), .completed)
        let first = preview.value as? String
        let earlyChange = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", first ?? ""), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [earlyChange], timeout: 7), .timedOut, "不能因照片加载或相册刷新提前轮换")
        let next = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", first ?? ""), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [next], timeout: 6), .completed, "十秒后自动轮换")
        let current = preview.value as? String
        let secondEarlyChange = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", current ?? ""), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [secondEarlyChange], timeout: 7), .timedOut, "每一组都应拥有完整停留时间")
        app.buttons["home.start"].tap()
        let media = app.descendants(matching: .any)["review.media"].firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 6))
        media.swipeLeft(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 2 项")).firstMatch.waitForExistence(timeout: 4))
        app.buttons["返回"].tap()
        XCTAssertTrue(app.buttons["继续上次整理"].waitForExistence(timeout: 5))
        let saved = preview.value as? String
        let unexpectedRotation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", saved ?? ""), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [unexpectedRotation], timeout: 12), .timedOut, "待继续的原分组不能被自动轮换覆盖")
        app.buttons["继续上次整理"].tap()
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 2 项")).firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor private func preparePendingPreview(_ app: XCUIApplication, videos: Bool, count: Int, live: Bool = false) {
        app.launchArguments += ["-photoGroupSize", "5", "-videoGroupSize", "5"]
        app.launch()
        XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 15))
        if app.buttons["查看待删除列表"].exists {
            app.buttons["查看待删除列表"].tap()
            let restore = app.buttons.matching(identifier: "保留这张照片，从待删除列表移除").firstMatch
            while restore.exists { restore.tap() }
            app.buttons["pending.finish"].tap()
        }
        app.buttons["统计"].tap()
        app.buttons["重置浏览记录"].tap()
        app.buttons.matching(identifier: "重置浏览记录").allElementsBoundByIndex.last?.tap()
        if videos { app.buttons["视频"].tap() } else { selectPhotoFilter(app) }
        if live { app.buttons["home.filter"].tap(); app.buttons["实况"].tap() }
        app.buttons["home.start"].tap()
        let media = app.descendants(matching: .any)["review.media"].firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 8))
        for n in 0..<count {
            media.swipeUp(velocity: .slow)
            if n + 1 < count {
                XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 \(n + 2) 项")).firstMatch.waitForExistence(timeout: 4))
            }
        }
        app.buttons["待删除照片"].tap()
        XCTAssertTrue(app.buttons["pending.preview"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "pending.preview").count, count)
        app.buttons["pending.preview"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["pending.largePhoto"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor func testPendingPhotoSwipesZoomAndBottomActions() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("只使用模拟器照片")
        #endif
        let app = XCUIApplication()
        preparePendingPreview(app, videos: false, count: 3)
        let media = app.descendants(matching: .any)["pending.largePhoto"].firstMatch
        let position = app.staticTexts["pending.previewPosition"]
        func expect(_ value: Int) {
            let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "\(value) /"), object: position)
            XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: 4), .completed)
        }
        expect(1)
        let back = app.buttons["pending.previewBack"]
        let keep = app.buttons["pending.previewRestore"]
        XCTAssertFalse(app.buttons["上一张待删除照片"].exists)
        XCTAssertFalse(app.buttons["下一张待删除照片"].exists)
        XCTAssertLessThanOrEqual(app.staticTexts["pending.previewHelp"].frame.maxY, media.frame.minY)
        XCTAssertGreaterThanOrEqual(back.frame.minY, media.frame.maxY)
        XCTAssertEqual(back.frame.height, keep.frame.height, accuracy: 1)
        XCTAssertEqual(back.frame.width, keep.frame.width, accuracy: 1)
        XCTAssertLessThan(back.frame.maxX, keep.frame.minX)
        media.swipeRight(velocity: .slow); expect(1)
        media.swipeLeft(velocity: .slow); expect(2)
        media.swipeLeft(velocity: .slow); expect(3)
        media.swipeLeft(velocity: .slow); expect(3)
        media.swipeRight(velocity: .slow); expect(2)
        media.doubleTap(); XCTAssertEqual(media.value as? String, "已放大")
        media.swipeLeft(velocity: .slow); expect(2)
        XCTAssertEqual(media.value as? String, "已放大", "放大后拖动只能查看细节")
        media.pinch(withScale: 0.5, velocity: -1)
        XCTAssertEqual(media.value as? String, "原始大小")
        media.swipeRight(velocity: .slow); expect(1)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Pending swipe and bottom actions"; screenshot.lifetime = .keepAlways; add(screenshot)
        back.tap()
        XCTAssertTrue(app.buttons["pending.delete"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "pending.preview").count, 3, "左右查看和返回都不能取消待删")
        app.buttons["pending.preview"].firstMatch.tap()
        XCTAssertTrue(keep.waitForExistence(timeout: 5)); keep.tap()
        expect(1)
        XCTAssertTrue(position.label.contains("/ 2"), "明确保留后才减少一项")
        back.tap()
        let restore = app.buttons.matching(identifier: "保留这张照片，从待删除列表移除").firstMatch
        while restore.exists { restore.tap() }
        app.buttons["pending.finish"].tap()
    }

    @MainActor func testPendingVideoSwipesAndScrubberProtection() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("只使用模拟器视频")
        #endif
        let app = XCUIApplication()
        preparePendingPreview(app, videos: true, count: 2)
        let media = app.descendants(matching: .any)["pending.largePhoto"].firstMatch
        let position = app.staticTexts["pending.previewPosition"]
        let video = app.descendants(matching: .any)["review.video"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["review.videoSound"].exists)
        let first = position.label
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.25)).tap()
        let start = video.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.94))
        let end = video.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.94))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertEqual(position.label, first, "拖动视频下方进度区域不能触发换片")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Pending video native controls"; screenshot.lifetime = .keepAlways; add(screenshot)
        media.swipeLeft(velocity: .slow)
        let second = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "2 /"), object: position)
        XCTAssertEqual(XCTWaiter.wait(for: [second], timeout: 5), .completed, "视频画面中部仍可左滑切换")
        XCTAssertTrue(video.waitForExistence(timeout: 12))
        media.swipeRight(velocity: .slow)
        let previous = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "1 /"), object: position)
        XCTAssertEqual(XCTWaiter.wait(for: [previous], timeout: 5), .completed)
        app.buttons["pending.previewBack"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "pending.preview").count, 2)
        let restore = app.buttons.matching(identifier: "保留这张照片，从待删除列表移除").firstMatch
        while restore.exists { restore.tap() }
        if app.buttons["pending.finish"].exists { app.buttons["pending.finish"].tap() }
        else { app.buttons["pending.nextGroup"].tap() }
    }

    @MainActor func testResumeAndPendingLargePreview() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("只使用模拟器示例照片")
        #endif
        let app = XCUIApplication()
        app.launchArguments += ["-photoGroupSize", "5"]
        app.launch()
        XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 15))
        if app.buttons["查看待删除列表"].exists {
            app.buttons["查看待删除列表"].tap()
            let restore = app.buttons.matching(identifier: "保留这张照片，从待删除列表移除").firstMatch
            while restore.exists { restore.tap() }
            app.buttons["pending.finish"].tap()
        }
        app.buttons["统计"].tap()
        app.buttons["重置浏览记录"].tap()
        app.buttons.matching(identifier: "重置浏览记录").allElementsBoundByIndex.last?.tap()
        selectPhotoFilter(app)
        let start = app.buttons["home.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 8)); start.tap()
        let media = app.descendants(matching: .any)["review.media"].firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 8))
        media.swipeUp(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 2 项")).firstMatch.waitForExistence(timeout: 4))
        media.swipeLeft(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 3 项")).firstMatch.waitForExistence(timeout: 4))
        app.buttons["返回"].tap()
        XCTAssertTrue(app.buttons["继续上次整理"].waitForExistence(timeout: 4))
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["继续上次整理"].waitForExistence(timeout: 10))
        app.buttons["继续上次整理"].tap()
        XCTAssertTrue(media.waitForExistence(timeout: 8))
        XCTAssertTrue(app.progressIndicators.firstMatch.label.contains("第 3 项"), "重启后保留精确位置")
        for position in [2, 1] {
            media.swipeRight(velocity: .slow)
            XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 \(position) 项")).firstMatch.waitForExistence(timeout: 4))
        }
        XCTAssertTrue(app.descendants(matching: .any)["review.pendingBadge"].firstMatch.exists, "恢复的是原来一组，第一张待删状态保留")
        app.buttons["待删除照片"].tap()
        app.buttons["pending.preview"].firstMatch.tap()
        let large = app.descendants(matching: .any)["pending.largePhoto"].firstMatch
        XCTAssertTrue(large.waitForExistence(timeout: 5))
        large.doubleTap()
        XCTAssertEqual(large.value as? String, "已放大")
        large.doubleTap()
        XCTAssertEqual(large.value as? String, "原始大小")
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "Pending large photo inspection"; preview.lifetime = .keepAlways; add(preview)
        app.buttons["pending.previewBack"].tap()
        XCTAssertTrue(app.buttons["pending.delete"].waitForExistence(timeout: 5), "只查看大图不取消待删")
        app.buttons["pending.preview"].firstMatch.tap()
        XCTAssertTrue(app.buttons["pending.previewRestore"].waitForExistence(timeout: 5))
        app.buttons["pending.previewRestore"].tap()
        XCTAssertTrue(app.buttons["pending.finish"].waitForExistence(timeout: 5), "明确保留才移除待删")
        app.buttons["pending.finish"].tap()
        XCTAssertTrue(media.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["待删除照片"].value as? String, "0 项待删除")
        app.buttons["返回"].tap()
    }

    @MainActor func testReviewLayoutBrowsingPendingDetailsAndSharing() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("此测试只使用模拟器示例照片，不在真实照片库上运行")
        #endif
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 15))
        if app.buttons["查看待删除列表"].exists {
            app.buttons["查看待删除列表"].tap()
            let restore = app.buttons.matching(identifier: "保留这张照片，从待删除列表移除").firstMatch
            while restore.exists { restore.tap() }
            app.buttons["完成"].tap()
        }
        app.buttons["统计"].tap()
        app.buttons["重置浏览记录"].tap()
        app.buttons.matching(identifier: "重置浏览记录").allElementsBoundByIndex.last?.tap()
        selectPhotoFilter(app)
        let start = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "开始回顾这一组")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        let media = app.descendants(matching: .any)["review.media"].firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 10))
        let favoriteBeforeZoom = app.buttons["收藏"].value as? String
        for _ in 0..<2 {
            media.doubleTap()
            XCTAssertTrue(media.waitForExistence(timeout: 3))
            XCTAssertEqual(media.value as? String, "已放大")
            media.doubleTap()
            XCTAssertEqual(media.value as? String, "原始大小")
        }
        media.pinch(withScale: 1.5, velocity: 1)
        XCTAssertEqual(media.value as? String, "已放大")
        media.pinch(withScale: 0.5, velocity: -1)
        XCTAssertEqual(media.value as? String, "原始大小")
        XCTAssertFalse(app.buttons["浏览这张照片及同一天的照片"].exists)
        media.doubleTap()
        XCTAssertEqual(media.value as? String, "已放大")
        media.swipeLeft(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 2 项")).firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(media.value as? String, "原始大小")
        media.swipeRight(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 1 项")).firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons["收藏"].value as? String, favoriteBeforeZoom, "双击和缩放不应改变收藏")
        let first = app.progressIndicators.firstMatch.label
        XCTAssertTrue(first.contains("第 1 项"))
        XCTAssertFalse(app.buttons["保留 · 下一张"].exists)
        XCTAssertFalse(app.buttons["待删除"].exists)
        XCTAssertFalse(app.buttons["照片详情"].exists)
        let details = app.buttons["review.details"]
        XCTAssertTrue(details.exists)
        XCTAssertFalse(details.label.contains("天前"))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Rounded photo and bottom actions"; attachment.lifetime = .keepAlways; add(attachment)
        for _ in 0..<3 {
            media.swipeLeft(velocity: .slow)
            XCTAssertTrue(app.progressIndicators.firstMatch.waitForExistence(timeout: 3))
            XCTAssertTrue(app.progressIndicators.firstMatch.label.contains("第 2 项"))
            media.swipeRight(velocity: .slow)
            XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 1 项")).firstMatch.waitForExistence(timeout: 3), app.progressIndicators.firstMatch.label)
        }
        media.swipeUp(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 2 项")).firstMatch.waitForExistence(timeout: 3))
        media.swipeRight(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 1 项")).firstMatch.waitForExistence(timeout: 3), app.progressIndicators.firstMatch.label)
        XCTAssertEqual(app.buttons["待删除照片"].value as? String, "1 项待删除", "右滑浏览不能取消待删")
        let pendingBadge = app.descendants(matching: .any)["review.pendingBadge"].firstMatch
        XCTAssertTrue(pendingBadge.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(pendingBadge.frame.minX, media.frame.minX)
        XCTAssertGreaterThanOrEqual(pendingBadge.frame.minY, media.frame.minY)
        XCTAssertLessThanOrEqual(pendingBadge.frame.maxX, media.frame.maxX)
        XCTAssertLessThanOrEqual(pendingBadge.frame.maxY, media.frame.maxY)
        media.doubleTap()
        XCTAssertEqual(media.value as? String, "已放大")
        XCTAssertTrue(pendingBadge.exists)
        XCTAssertTrue(app.frame.contains(pendingBadge.frame), "放大后待删状态仍应在屏幕内可见")
        media.doubleTap()
        XCTAssertEqual(media.value as? String, "原始大小")
        let pendingAttachment = XCTAttachment(screenshot: app.screenshot())
        pendingAttachment.name = "Browsing back preserves pending deletion"; pendingAttachment.lifetime = .keepAlways; add(pendingAttachment)
        for _ in 0..<2 {
            media.swipeLeft(velocity: .slow)
            XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 2 项")).firstMatch.waitForExistence(timeout: 3))
            XCTAssertEqual(app.buttons["待删除照片"].value as? String, "1 项待删除", "继续左滑无需重新上滑标记")
            media.swipeRight(velocity: .slow)
            XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 1 项")).firstMatch.waitForExistence(timeout: 3))
        }
        // Consecutive pending items stay browseable in both directions without being restored or skipped.
        media.swipeLeft(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 2 项")).firstMatch.waitForExistence(timeout: 3))
        media.swipeUp(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 3 项")).firstMatch.waitForExistence(timeout: 3))
        for position in [2, 1] {
            media.swipeRight(velocity: .slow)
            XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 \(position) 项")).firstMatch.waitForExistence(timeout: 3))
            XCTAssertEqual(app.buttons["待删除照片"].value as? String, "2 项待删除")
        }
        // Viewing the date of a staged photo must still offer that day's photos and keep the decision.
        details.tap()
        app.buttons["浏览同一天的照片"].tap()
        let stagedDayPhoto = app.buttons.matching(identifier: "浏览这张照片及同一天的照片").firstMatch
        XCTAssertTrue(stagedDayPhoto.waitForExistence(timeout: 5))
        stagedDayPhoto.tap()
        XCTAssertTrue(media.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["待删除照片"].value as? String, "2 项待删除")
        app.buttons["返回"].tap()
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 1 项")).firstMatch.waitForExistence(timeout: 3))
        for position in [2, 3] {
            media.swipeLeft(velocity: .slow)
            XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 \(position) 项")).firstMatch.waitForExistence(timeout: 3))
            XCTAssertEqual(app.buttons["待删除照片"].value as? String, "2 项待删除")
        }
        app.buttons["待删除照片"].tap()
        let pendingItems = app.buttons.matching(identifier: "保留这张照片，从待删除列表移除")
        XCTAssertTrue(pendingItems.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(pendingItems.count, 2)
        pendingItems.firstMatch.tap()
        XCTAssertEqual(pendingItems.count, 1, "只有明确选择保留才取消待删")
        app.buttons["pending.return"].tap()
        XCTAssertTrue(media.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["待删除照片"].value as? String, "1 项待删除", "返回浏览保留剩余待删和单张恢复结果")
        app.buttons["待删除照片"].tap()
        XCTAssertTrue(pendingItems.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(pendingItems.count, 1)
        pendingItems.firstMatch.tap()
        app.buttons["pending.finish"].tap()
        XCTAssertTrue(media.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["待删除照片"].value as? String, "0 项待删除")
        for position in [2, 1] {
            media.swipeRight(velocity: .slow)
            XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 \(position) 项")).firstMatch.waitForExistence(timeout: 3))
        }
        details.tap()
        XCTAssertTrue(app.staticTexts["拍摄地点"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["浏览同一天的照片"].exists)
        app.buttons["浏览同一天的照片"].tap()
        let dayPhoto = app.buttons.matching(identifier: "浏览这张照片及同一天的照片").firstMatch
        XCTAssertTrue(dayPhoto.waitForExistence(timeout: 5))
        dayPhoto.tap()
        XCTAssertTrue(media.waitForExistence(timeout: 5))
        let dayAttachment = XCTAttachment(screenshot: app.screenshot())
        dayAttachment.name = "Same day review"; dayAttachment.lifetime = .keepAlways; add(dayAttachment)
        app.buttons["分享到其他 App"].tap()
        let shareAction = app.cells.matching(NSPredicate(format: "label CONTAINS[c] 'Copy' OR label CONTAINS '拷贝' OR label CONTAINS '复制' OR label CONTAINS '存储图像' OR label CONTAINS[c] 'Save Image'")).firstMatch
        XCTAssertTrue(shareAction.waitForExistence(timeout: 20), app.debugDescription)
        let shareAttachment = XCTAttachment(screenshot: app.screenshot())
        shareAttachment.name = "System share sheet"; shareAttachment.lifetime = .keepAlways; add(shareAttachment)
    }
    @MainActor func testNextGroupAfterDeletionAndContextualReturn() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("仅在模拟器示例照片库中验证系统删除，不在真机运行")
        #endif
        let app = XCUIApplication()
        app.launchArguments = ["-photoGroupSize", "5"]
        app.launch()
        XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 15))
        if app.buttons["查看待删除列表"].exists {
            app.buttons["查看待删除列表"].tap()
            let restore = app.buttons.matching(identifier: "保留这张照片，从待删除列表移除").firstMatch
            while restore.exists { restore.tap() }
            app.buttons["pending.finish"].tap()
        }
        app.buttons["统计"].tap()
        app.buttons["重置浏览记录"].tap()
        app.buttons.matching(identifier: "重置浏览记录").allElementsBoundByIndex.last?.tap()
        selectPhotoFilter(app)
        let start = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "开始回顾这一组")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8)); start.tap()
        let media = app.descendants(matching: .any)["review.media"].firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 5))
        XCTAssertTrue(app.progressIndicators.firstMatch.label.contains("共 5 项"), "分组测试需要至少五张示例照片")

        // Clearing pending items midway must return to this group's current position.
        media.swipeUp(velocity: .slow)
        app.buttons["待删除照片"].tap()
        XCTAssertFalse(app.buttons["pending.nextGroup"].exists)
        app.buttons["保留这张照片，从待删除列表移除"].tap()
        XCTAssertTrue(app.buttons["pending.finish"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["删除完成"].exists, "保留照片不能冒充删除成功")
        app.buttons["pending.finish"].tap()
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 2 项")).firstMatch.waitForExistence(timeout: 4))

        media.swipeUp(velocity: .slow)
        for _ in 0..<3 { media.swipeLeft(velocity: .slow) }
        XCTAssertTrue(app.buttons["检查 1 项待删除内容"].waitForExistence(timeout: 5))
        app.buttons["检查 1 项待删除内容"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func systemDeletionAlert() -> XCUIElement {
            let systemAlert = springboard.alerts.firstMatch
            if systemAlert.waitForExistence(timeout: 5) { return systemAlert }
            let appAlert = app.alerts.firstMatch
            XCTAssertTrue(appAlert.waitForExistence(timeout: 3), "应出现系统照片删除确认")
            return appAlert
        }
        app.buttons["pending.delete"].tap()
        app.buttons["继续，交由系统确认"].tap()
        let cancelledAlert = systemDeletionAlert()
        let cancel = cancelledAlert.buttons.matching(NSPredicate(format: "label IN %@", ["不允许", "不删除", "取消", "Don't Allow", "Don’t Allow", "Don't Delete", "Don’t Delete", "Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 3), cancelledAlert.debugDescription)
        cancel.tap()
        if app.buttons["知道了"].waitForExistence(timeout: 3) { app.buttons["知道了"].tap() }
        XCTAssertTrue(app.buttons["pending.delete"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pending.nextGroup"].exists, "取消系统删除不能进入下一组")
        XCTAssertTrue(app.buttons["保留这张照片，从待删除列表移除"].exists)

        app.buttons["pending.delete"].tap()
        app.buttons["继续，交由系统确认"].tap()
        let confirmedAlert = systemDeletionAlert()
        let confirm = confirmedAlert.buttons.matching(NSPredicate(format: "(label CONTAINS %@ OR label CONTAINS[c] %@) AND NOT (label CONTAINS %@ OR label CONTAINS[c] %@ OR label CONTAINS[c] %@)", "删除", "Delete", "不", "Don't", "Don’t")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), confirmedAlert.debugDescription)
        confirm.tap()
        let pendingNext = app.buttons["pending.nextGroup"]
        XCTAssertTrue(pendingNext.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["删除完成"].exists)
        XCTAssertTrue(app.buttons["pending.home"].isHittable)
        XCTAssertGreaterThanOrEqual(app.buttons["pending.home"].frame.minY, pendingNext.frame.maxY)
        XCTAssertFalse(app.buttons["pending.finish"].exists)
        let deleted = XCTAttachment(screenshot: app.screenshot())
        deleted.name = "Deletion completed with one next-group button"; deleted.lifetime = .keepAlways; add(deleted)
        pendingNext.tap()
        XCTAssertTrue(media.waitForExistence(timeout: 6), "一次点击直接进入下一组第一张照片")
        XCTAssertTrue(app.progressIndicators.firstMatch.label.contains("第 1 项"))
        XCTAssertFalse(app.staticTexts["这一组，整理好了"].exists)
        XCTAssertFalse(app.buttons["统计"].isHittable)
        XCTAssertEqual(app.buttons["待删除照片"].value as? String, "0 项待删除")
        let next = XCTAttachment(screenshot: app.screenshot())
        next.name = "Direct first photo of next group"; next.lifetime = .keepAlways; add(next)

        // Completion without pending deletion uses the same direct next-group behavior.
        let total = app.progressIndicators.firstMatch.label.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init).last ?? 0
        for _ in 0..<total { media.swipeLeft(velocity: .slow) }
        XCTAssertTrue(app.buttons["review.nextGroup"].waitForExistence(timeout: 5))
        app.buttons["review.nextGroup"].tap()
        XCTAssertTrue(media.waitForExistence(timeout: 6))
        XCTAssertTrue(app.progressIndicators.firstMatch.label.contains("第 1 项"))
        app.buttons["返回"].tap()
        app.buttons["统计"].tap()
        XCTAssertTrue(app.staticTexts["10"].waitForExistence(timeout: 4), "两组各五张应累计十张，不能重复打开上一组")
        let statsPending = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "待删除列表")).firstMatch
        if !statsPending.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(statsPending.waitForExistence(timeout: 4))
        statsPending.tap()
        XCTAssertTrue(app.buttons["pending.finish"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["pending.nextGroup"].exists)
        app.buttons["pending.finish"].tap()
        XCTAssertTrue(app.staticTexts["整理统计"].waitForExistence(timeout: 4))

        // A second completed deletion can go directly home instead of continuing.
        selectPhotoFilter(app)
        XCTAssertTrue(start.waitForExistence(timeout: 5)); start.tap()
        XCTAssertTrue(media.waitForExistence(timeout: 5))
        let homeTotal = app.progressIndicators.firstMatch.label.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init).last ?? 0
        XCTAssertGreaterThan(homeTotal, 0)
        for _ in 0..<max(0, homeTotal - 1) { media.swipeLeft(velocity: .slow) }
        media.swipeUp(velocity: .slow)
        XCTAssertTrue(app.buttons["检查 1 项待删除内容"].waitForExistence(timeout: 5))
        app.buttons["检查 1 项待删除内容"].tap()
        app.buttons["pending.delete"].tap()
        app.buttons["继续，交由系统确认"].tap()
        let homeAlert = systemDeletionAlert()
        let homeConfirm = homeAlert.buttons.matching(NSPredicate(format: "(label CONTAINS %@ OR label CONTAINS[c] %@) AND NOT (label CONTAINS %@ OR label CONTAINS[c] %@ OR label CONTAINS[c] %@)", "删除", "Delete", "不", "Don't", "Don’t")).firstMatch
        XCTAssertTrue(homeConfirm.waitForExistence(timeout: 3)); homeConfirm.tap()
        XCTAssertTrue(app.buttons["pending.home"].waitForExistence(timeout: 10))
        app.buttons["pending.home"].tap()
        XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 5))
        XCTAssertTrue(start.isHittable, "删除完成页一次点击直接回主页")
        XCTAssertFalse(media.isHittable)
        XCTAssertFalse(app.staticTexts["这一组，整理好了"].exists)
        XCTAssertFalse(app.buttons["查看待删除列表"].exists)
        app.buttons["统计"].tap()
        XCTAssertTrue(app.staticTexts[String(10 + homeTotal)].waitForExistence(timeout: 4), "返回主页保留已整理记录")
    }

    @MainActor func testLivePhotoSoundDefaultsAndManualPlayback() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("仅使用模拟器生成的 Live Photo")
        #endif
        let app = XCUIApplication()
        app.launchArguments = ["-liveMuted", "NO", "-liveAutoplay", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 15))
        app.buttons["统计"].tap()
        app.buttons["设置"].tap()
        XCTAssertTrue(app.switches["实况自动播放"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["实况静音"].exists)
        app.buttons["完成"].tap()
        app.buttons["重置浏览记录"].tap()
        app.buttons.matching(identifier: "重置浏览记录").allElementsBoundByIndex.last?.tap()
        selectPhotoFilter(app)
        app.buttons["home.filter"].tap()
        app.buttons["实况"].tap()
        let start = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "开始回顾这一组")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8)); start.tap()
        let sound = app.buttons["review.liveSound"]
        let surface = app.descendants(matching: .any)["review.livePhoto"].firstMatch
        func expectMuted(_ value: String) {
            for element in [sound, surface] {
                let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", value), object: element)
                XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: 5), .completed)
            }
        }
        XCTAssertTrue(sound.waitForExistence(timeout: 15))
        expectMuted("静音")
        sound.tap()
        let firstStart = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "从头播放"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [firstStart], timeout: 5), .completed, "原生实况视图必须确认已开始播放")
        XCTAssertEqual(sound.value as? String, "有声")
        XCTAssertFalse(app.staticTexts["暂时无法打开声音"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Live Photo manual sound enabled"; screenshot.lifetime = .keepAlways; add(screenshot)
        sound.tap()
        Thread.sleep(forTimeInterval: 0.6)
        sound.tap()
        let restarted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "从头播放"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [restarted], timeout: 5), .completed, "播放过程中再次开声必须重新起播")
        let ended = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "播放结束"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [ended], timeout: 8), .completed)
        sound.tap(); Thread.sleep(forTimeInterval: 0.6); sound.tap()
        let afterEnd = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "从头播放"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [afterEnd], timeout: 5), .completed, "播放结束后开声同样从头开始")
        expectMuted("有声")
        let media = app.descendants(matching: .any)["review.media"].firstMatch
        media.swipeLeft(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 2 项")).firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(sound.waitForExistence(timeout: 15)); expectMuted("静音")
        media.swipeRight(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 1 项")).firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(sound.waitForExistence(timeout: 15)); expectMuted("静音")
    }

    @MainActor func testPendingLiveSoundReplayAndSwipeCancellation() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("仅使用模拟器生成的 Live Photo")
        #endif
        let app = XCUIApplication()
        app.launchArguments = ["-liveAutoplay", "YES"]
        preparePendingPreview(app, videos: false, count: 2, live: true)
        let sound = app.buttons["review.liveSound"]
        let surface = app.descendants(matching: .any)["review.livePhoto"].firstMatch
        let media = app.descendants(matching: .any)["pending.largePhoto"].firstMatch
        let position = app.staticTexts["pending.previewPosition"]
        XCTAssertTrue(sound.waitForExistence(timeout: 12))
        XCTAssertEqual(sound.value as? String, "静音")
        XCTAssertTrue((surface.value as? String)?.contains("正在播放") == true, "确认开声发生在静音自动播放过程中")
        sound.tap()
        let replay = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@ AND value CONTAINS %@", "有声", "从头播放"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [replay], timeout: 5), .completed)
        media.swipeLeft(velocity: .slow)
        let next = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "2 /"), object: position)
        XCTAssertEqual(XCTWaiter.wait(for: [next], timeout: 5), .completed)
        XCTAssertTrue(sound.waitForExistence(timeout: 12))
        XCTAssertEqual(sound.value as? String, "静音", "换片必须取消旧重播并恢复默认静音")
        media.swipeRight(velocity: .slow)
        let previous = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "1 /"), object: position)
        XCTAssertEqual(XCTWaiter.wait(for: [previous], timeout: 5), .completed)
        XCTAssertTrue(sound.waitForExistence(timeout: 12))
        XCTAssertEqual(sound.value as? String, "静音")
        sound.tap()
        let again = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "从头播放"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [again], timeout: 5), .completed)
        app.buttons["pending.previewBack"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "pending.preview").count, 2)
        let restore = app.buttons.matching(identifier: "保留这张照片，从待删除列表移除").firstMatch
        while restore.exists { restore.tap() }
        if app.buttons["pending.finish"].exists { app.buttons["pending.finish"].tap() }
        else { app.buttons["pending.nextGroup"].tap() }
    }

    @MainActor func testVideoCanReplayTwiceAfterFinishing() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("只使用模拟器生成的视频")
        #endif
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.buttons["视频"].waitForExistence(timeout: 15))
        app.buttons["统计"].tap()
        app.buttons["重置浏览记录"].tap()
        app.buttons.matching(identifier: "重置浏览记录").allElementsBoundByIndex.last?.tap()
        app.buttons["视频"].tap()
        let start = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "开始回顾这一组")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8)); start.tap()
        let replay = app.buttons["重新播放"]
        for _ in 0..<2 {
            XCTAssertTrue(replay.waitForExistence(timeout: 10), "必须先完整播放到结束")
            replay.tap()
            XCTAssertTrue(replay.waitForNonExistence(timeout: 2), "点重播后退出结束状态")
        }
        XCTAssertTrue(replay.waitForExistence(timeout: 10), "第二次重播也能正常播完")

    }

    @MainActor func testVideoSoundDefaultsToMutedAndCanToggle() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("声音自动化只运行在模拟器示例视频上")
        #endif
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 15))
        app.buttons["统计"].tap()
        app.buttons["重置浏览记录"].tap()
        app.buttons.matching(identifier: "重置浏览记录").allElementsBoundByIndex.last?.tap()
        app.buttons["视频"].tap()
        let start = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "开始回顾这一组")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8)); start.tap()
        let sound = app.buttons["review.videoSound"]
        XCTAssertTrue(sound.waitForExistence(timeout: 10))
        func expectSound(_ value: String) {
            let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: sound)
            XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: 4), .completed, "等待播放器切换至\(value)")
        }
        XCTAssertEqual(sound.value as? String, "静音")
        XCTAssertEqual(sound.label, "打开视频声音")
        sound.tap()
        expectSound("有声")
        XCTAssertEqual(sound.label, "关闭视频声音")
        XCTAssertFalse(app.staticTexts["暂时无法打开声音"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Video sound enabled"; screenshot.lifetime = .keepAlways; add(screenshot)
        sound.tap()
        expectSound("静音")
        sound.tap()
        expectSound("有声")
        let replay = app.buttons["重新播放"]
        XCTAssertTrue(replay.waitForExistence(timeout: 10)); replay.tap()
        expectSound("有声")
        let media = app.descendants(matching: .any)["review.media"].firstMatch
        media.swipeLeft(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 2 项")).firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(sound.waitForExistence(timeout: 10))
        XCTAssertEqual(sound.value as? String, "静音", "新视频始终默认静音")
        media.swipeRight(velocity: .slow)
        XCTAssertTrue(app.progressIndicators.matching(NSPredicate(format: "label CONTAINS %@", "第 1 项")).firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(sound.waitForExistence(timeout: 10))
        XCTAssertEqual(sound.value as? String, "静音", "重新打开上一条视频也默认静音")
    }

    @MainActor func testCompletionActionsAndPendingPreservation() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("只使用模拟器示例照片")
        #endif
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 15))
        func restorePending() {
            if app.buttons["查看待删除列表"].exists {
                app.buttons["查看待删除列表"].tap()
                let restore = app.buttons.matching(identifier: "保留这张照片，从待删除列表移除").firstMatch
                while restore.exists { restore.tap() }
                let finish = app.buttons["pending.finish"]
                XCTAssertTrue(finish.waitForExistence(timeout: 5))
                XCTAssertTrue(finish.isHittable)
                XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "完成")).count, 1)
                XCTAssertFalse(app.navigationBars.buttons["完成"].exists)
                XCTAssertLessThan(finish.frame.width, app.frame.width * 0.6)
                XCTAssertGreaterThan(finish.frame.midY, app.frame.height * 0.55)
                XCTAssertLessThan(finish.frame.maxY, app.frame.height * 0.8)
                let empty = XCTAttachment(screenshot: app.screenshot())
                empty.name = "Reachable empty pending completion"; empty.lifetime = .keepAlways; add(empty)
                finish.tap()
                XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 5))
            }
        }
        restorePending()
        for pending in [true, false] {
            app.buttons["统计"].tap()
            app.buttons["重置浏览记录"].tap()
            app.buttons.matching(identifier: "重置浏览记录").allElementsBoundByIndex.last?.tap()
            selectPhotoFilter(app)
            let start = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "开始回顾这一组")).firstMatch
            XCTAssertTrue(start.waitForExistence(timeout: 8)); start.tap()
            let media = app.descendants(matching: .any)["review.media"].firstMatch
            XCTAssertTrue(media.waitForExistence(timeout: 5))
            let total = app.progressIndicators.firstMatch.label.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init).last ?? 0
            XCTAssertGreaterThan(total, 0)
            for _ in 0..<max(total - 1, 0) { media.swipeLeft(velocity: .slow) }
            if pending { media.swipeUp(velocity: .slow) } else { media.swipeLeft(velocity: .slow) }
            let next = app.buttons["浏览下一组"]
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            XCTAssertLessThan(next.frame.width, app.frame.width * 0.75)
            XCTAssertEqual(next.frame.midX, app.staticTexts["这一组，整理好了"].frame.midX, accuracy: 1)
            XCTAssertGreaterThanOrEqual(next.frame.height, 44)
            let compactCompletion = XCTAttachment(screenshot: app.screenshot())
            compactCompletion.name = pending ? "Compact completion with pending" : "Compact completion without pending"
            compactCompletion.lifetime = .keepAlways; add(compactCompletion)
            XCTAssertFalse(app.buttons["撤回上一步"].exists)
            XCTAssertFalse(app.buttons["完成"].exists)
            let check = app.buttons["检查 1 项待删除内容"]
            XCTAssertEqual(check.exists, pending)
            if pending {
                XCTAssertEqual(check.frame.width, next.frame.width, accuracy: 1)
                XCTAssertEqual(check.frame.height, next.frame.height, accuracy: 1)
                let image = XCTAttachment(screenshot: app.screenshot()); image.name = "Unified completion buttons"; image.lifetime = .keepAlways; add(image)
                check.tap()
                XCTAssertTrue(app.buttons["保留这张照片，从待删除列表移除"].waitForExistence(timeout: 4))
                let back = app.buttons["pending.return"]
                let delete = app.buttons["pending.delete"]
                XCTAssertTrue(back.isHittable)
                XCTAssertTrue(delete.isHittable)
                XCTAssertFalse(app.buttons["完成"].exists)
                XCTAssertEqual(back.frame.height, delete.frame.height, accuracy: 1)
                XCTAssertEqual(back.frame.midY, delete.frame.midY, accuracy: 1)
                XCTAssertLessThan(back.frame.maxX, delete.frame.minX)
                XCTAssertGreaterThan(back.frame.minY, app.frame.height * 0.7)
                delete.tap()
                XCTAssertTrue(app.buttons["继续，交由系统确认"].waitForExistence(timeout: 3))
                let cancel = app.buttons.matching(NSPredicate(format: "label == '取消' OR label == 'Cancel'")).firstMatch
                if cancel.exists { cancel.tap() }
                else {
                    // This runtime presents confirmation as a popover, cancelled by tapping outside it.
                    let outside = try XCTUnwrap(app.otherElements.matching(identifier: "PopoverDismissRegion")
                        .allElementsBoundByIndex.first { $0.isHittable })
                    outside.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
                }
                XCTAssertTrue(app.buttons["继续，交由系统确认"].waitForNonExistence(timeout: 3))
                XCTAssertTrue(back.waitForExistence(timeout: 3))
                XCTAssertTrue(app.buttons["保留这张照片，从待删除列表移除"].exists, "取消确认后仍保留待删项")
                let pendingScreen = XCTAttachment(screenshot: app.screenshot())
                pendingScreen.name = "Pending bottom return and delete actions"; pendingScreen.lifetime = .keepAlways; add(pendingScreen)
                back.tap()
                XCTAssertTrue(check.waitForExistence(timeout: 4), "返回浏览不清空待删列表")
            }
            let home = app.buttons["review.home"]
            XCTAssertTrue(home.isHittable)
            XCTAssertGreaterThanOrEqual(home.frame.minY, next.frame.maxY)
            if pending {
                home.tap()
            } else {
                next.tap()
                if media.waitForExistence(timeout: 2), media.isHittable {
                    XCTAssertTrue(app.progressIndicators.firstMatch.label.contains("第 1 项"))
                    app.buttons["返回"].tap()
                }
            }
            XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.staticTexts["这一组，整理好了"].exists)
            if pending { XCTAssertTrue(app.buttons["查看待删除列表"].exists); restorePending() }
        }
    }

}
