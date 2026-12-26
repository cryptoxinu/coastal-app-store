import XCTest

extension XCUIApplication {
    /// Scrolls either way until the element is clear of the bars. It drags by an exact distance, because a swipe on the
    /// smallest phone moves almost a whole screen and can pass a row by.
    @MainActor func bringIntoView(_ element: XCUIElement) {
        let height = windows.firstMatch.frame.height
        let titles = navigationBars.allElementsBoundByIndex.map { $0.frame.maxY }.max() ?? 0
        // A list drops the rows it has scrolled away. On a slow Mac a drag can carry a row off the top, so look back then.
        var search = height * 0.35, missed = 0
        for _ in 0..<40 {
            guard element.exists else {
                // The row may be behind, so turn round after a while.
                missed += 1
                if missed % 8 == 0 { search = -search }
                drag(by: search)
                continue
            }
            let before = element.frame
            if element.isHittable, before.midY > titles, before.midY < height * 0.72 { return }
            let distance = before.midY - height / 2
            search = distance > 0 ? -height * 0.35 : height * 0.35
            if distance > height * 1.5 { swipeUp(velocity: .slow) } else { drag(by: distance) }
            // Nothing left to scroll: a button at the foot of a screen stays where it is.
            if element.exists, element.isHittable, element.frame == before { return }
        }
    }

    /// Moves the page up by this many points, or down when it is negative, and holds so that it doesn't glide on.
    @MainActor private func drag(by distance: CGFloat) {
        let height = windows.firstMatch.frame.height
        let most = height * 0.36
        // Clear of what doesn't scroll: the keyboard, Plan's Start directions button and the picture above Your board.
        let start = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: distance > 0 ? 0.6 : 0.42))
        let end = start.withOffset(CGVector(dx: 0, dy: -min(max(distance, -most), most)))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.25)
    }
}
