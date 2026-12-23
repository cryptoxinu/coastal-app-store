import XCTest
@testable import Coastal

final class DashboardLayoutTests: XCTestCase {
    func testDefaultPairsAndOrder() {
        var layout = DashboardLayout()
        XCTAssertEqual(layout.rows(beams: true), [[.setup], [.mode, .lights], [.trip, .odometer]])
        XCTAssertEqual(layout.rows(beams: false)[1], [.mode])
        layout.toggle(.mode)
        layout.toggle(.speed)
        layout.move(IndexSet(integer: 5), to: 0)
        XCTAssertEqual(layout.rows(beams: true), [[.speed], [.setup], [.lights], [.trip, .odometer]])
        layout.reset()
        XCTAssertEqual(layout, DashboardLayout())
    }

    func testOnlyOptionalDetailsCanBeHidden() {
        var layout = DashboardLayout()
        XCTAssertEqual(Set(layout.cards), [.setup, .mode, .lights, .trip, .odometer, .speed, .batteryDetails, .weather, .lastRide])
        for card in layout.cards where layout.shows(card) { layout.toggle(card) }
        XCTAssertTrue(layout.rows(beams: true).isEmpty)
    }

    func testFutureCardSurvivesEditingAndReset() throws {
        let data = Data(#"{"version":2,"order":["mode","future","setup"],"hidden":["future"],"accent":"sky"}"#.utf8)
        var layout = DashboardLayout.read(data)
        XCTAssertEqual(layout.cards.first, .mode)
        layout.move(IndexSet(integer: 0), to: 2)
        layout.reset()
        let saved = DashboardLayout.read(try JSONEncoder().encode(layout))
        XCTAssertEqual(saved.order[1], "future")
        XCTAssertEqual(saved.cards, BoardCard.allCases)
        XCTAssertEqual(saved.version, 2)
    }

    func testDamagedValue() {
        XCTAssertEqual(DashboardLayout.read(Data([255])), DashboardLayout())
        let duplicate = Data(#"{"version":1,"order":["mode","mode"],"hidden":[],"accent":"sky"}"#.utf8)
        XCTAssertEqual(DashboardLayout.read(duplicate), DashboardLayout())
    }

    func testTextAndControlContrast() {
        func luminance(_ rgb: Int) -> Double {
            func channel(_ shift: Int) -> Double {
                let c = Double(rgb >> shift & 255) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        for accent in BoardAccent.allCases {
            for dark in [true, false] {
                let a = luminance(accent.rgb(dark: dark))
                for background in dark ? [0, 0x0C0D0F, 0x1B1C1E, 0x26282B] : [0xFFFFFF, 0xF2F2F7] {
                    let b = luminance(background)
                    XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5, accent.rawValue)
                }
            }
        }
    }
}
