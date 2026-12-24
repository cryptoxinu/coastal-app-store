import SwiftUI
import XCTest
@testable import Coastal

/// The riding screen with readings a demo can't give: the widest speed, and a board that went quiet.
@MainActor
final class RidingViewTests: XCTestCase {
    private func readings(speed: String?, link: RideReadings.Link = .connected) -> RideReadings {
        let live = link != .reconnecting
        return RideReadings(name: "Boosted Mini X", link: link, speed: speed, speedUnit: "mph", distance: "2.6 mi",
                            start: .now - 780, charge: live ? 82 : nil, lastCharge: 82, reserve: 15,
                            range: live ? "≈7.9 mi left" : nil, mode: live ? "Expert" : nil,
                            beams: live ? "Beams on" : nil, gps: nil, reserveWarning: nil)
    }

    /// The widest number holds the speed's place, so the screen needs the same height in every state.
    func testTheWidestSpeedAndAGapMoveNothing() throws {
        for (phone, size): (String, CGSize) in [("small", CGSize(width: 375, height: 480)), ("standard", CGSize(width: 402, height: 620))] {
            let slow = try draw(readings(speed: "7.4"), "Riding-\(phone)", size, .large)
            XCTAssertEqual(slow, try draw(readings(speed: "100.6"), "Riding-fast-\(phone)", size, .large))
            XCTAssertEqual(slow, try draw(readings(speed: nil, link: .reconnecting), "Riding-gap-\(phone)", size, .large))
            XCTAssertLessThanOrEqual(slow.height, size.height, "It fits above Finish ride")
        }
    }

    func testTheLargestTextIsPictured() throws {
        for (name, ride) in [("Riding-largest", readings(speed: "100.6")), ("Riding-gap-largest", readings(speed: nil, link: .reconnecting))] {
            _ = try draw(ride, name, CGSize(width: 375, height: 480), .accessibility5)
        }
    }

    /// Attaches the screen as the phone lays it out, and returns the height its content needs.
    private func draw(_ ride: RideReadings, _ name: String, _ size: CGSize, _ type: DynamicTypeSize) throws -> CGSize {
        let content = RidingView(ride: ride, width: size.width - 40) {}.buttonStyle(.plain)
            .frame(width: size.width - 40).padding(20).background(Color.road)
            .environment(\.colorScheme, .dark).dynamicTypeSize(type)
        let filled = ImageRenderer(content: content.frame(minHeight: type.isAccessibilitySize ? nil : size.height, alignment: .top))
        let attachment = XCTAttachment(image: try XCTUnwrap(filled.uiImage))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        return try XCTUnwrap(ImageRenderer(content: content).uiImage).size
    }
}
