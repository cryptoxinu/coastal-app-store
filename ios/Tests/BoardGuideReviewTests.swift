import SwiftUI
import XCTest
@testable import Coastal

/// Attach the actual card content to the quick run. ReviewScreens also checks the navigation and scrolling.
@MainActor
final class BoardGuideReviewTests: XCTestCase {
    func testGuideAtPhoneWidths() throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let session = BoardSession(defaults: defaults)
        var board = Snapshot.demo
        board.ingest(.charging, [1])
        session.simulateConnection(board: board, id: UUID())
        for (size, width, type): (String, CGFloat, DynamicTypeSize) in [
            ("small", 375, .large), ("standard", 402, .large), ("large-text", 375, .accessibility5)
        ] {
            try capture(ControllerView(session: session).guideContent, "Remote-" + size, width, type)
            try capture(VStack(spacing: 16) {
                ChargePanel(session: session)
                LiveMode(name: board.modeName)
            }.padding(20), "Charging-" + size, width, type)
        }
    }

    private func capture(_ view: some View, _ name: String, _ width: CGFloat, _ type: DynamicTypeSize) throws {
        let renderer = ImageRenderer(content: view.frame(width: width).background(Color.road)
            .environment(\.colorScheme, .dark).dynamicTypeSize(type).tint(.ember))
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertGreaterThan(image.size.height, 44)
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
