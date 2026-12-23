import Foundation
@testable import Coastal

// The measured courses in the original test vectors use a Mini X and one setup per combination.
extension Setup {
    init(parts: Parts? = nil, calibration: Double = 1) {
        let id = parts.flatMap { UUID(uuidString: String(format: "00000000-0000-0000-0000-%06d%06d", $0.mm, $0.teeth)) }
        self.init(model: .miniX, parts: parts, calibration: calibration, id: id)
    }
}

extension Preferences {
    init(parts: Parts?) {
        self.init()
        fit(parts)
    }

    mutating func fit(_ parts: Parts?) {
        if shownModel == nil { profile.reported = .miniX }
        guard let parts, let id = Setup(parts: parts).id else { profile.activeSetup = nil; return }
        saveSetup(WheelSetup(id: id, name: "Test", mm: parts.mm, teeth: parts.teeth, color: .blue))
    }
}
