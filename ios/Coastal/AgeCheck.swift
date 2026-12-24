// Xcode 26 doesn't mark this framework safe to call from the main actor. Xcode 27 does.
@preconcurrency import DeclaredAgeRange
import SwiftUI

/// Collapse the system response immediately. Neither bounds nor a birth date enter storage.
enum AgeAnswer: Equatable {
    case adult, underage, refused, missing

    init(lower: Int?, upper: Int?) {
        if let upper, upper <= 18 { self = .underage }
        else if let lower, lower >= 18 { self = .adult }
        else { self = .missing }
    }
}

@MainActor protocol AgeSignal {
    func needsAgeRange() async throws -> Bool
    func request() async throws -> AgeAnswer
}

enum AgeCheck: Equatable {
    case continueSetup, underage, retry

    @MainActor static func run(_ signal: any AgeSignal) async -> Self {
        var needed: Bool?
        // Ask twice, then go on. An unanswered question about the rules must not lock out every rider,
        // and the agreement still asks for 18 or older.
        for _ in 0..<2 where needed == nil { needed = try? await signal.needsAgeRange() }
        guard needed == true else { return .continueSetup }
        do {
            switch try await signal.request() {
            case .adult: return .continueSetup
            case .underage: return .underage
            case .refused, .missing: return .retry
            }
        } catch { return .retry }
    }
}

@available(iOS 26.2, *)
private struct StoreAgeSignal: AgeSignal {
    let action: DeclaredAgeRangeAction

    func needsAgeRange() async throws -> Bool {
        if #available(iOS 26.4, *) {
            return try await AgeRangeService.shared.requiredRegulatoryFeatures.contains(.declaredAgeRangeRequired)
        }
        return try await AgeRangeService.shared.isEligibleForAgeFeatures
    }

    func request() async throws -> AgeAnswer {
        switch try await action(ageGates: 18) {
        case .sharing(let range): return AgeAnswer(lower: range.lowerBound, upper: range.upperBound)
        case .declinedSharing: return .refused
        @unknown default: return .missing
        }
    }
}

@available(iOS 26.2, *)
struct AgeCheckView: View {
    let proceed: () -> Void
    @Environment(\.requestAgeRange) private var request
    @Environment(\.scenePhase) private var scene
    @State private var result: AgeCheck?
    @State private var checking = false
    @State private var attempt = 0

    var body: some View {
        ZStack {
            switch result {
            case .underage:
                ActionScreen {
                    title("Coastal is for adults")
                    Text("You need to be 18 or older.")
                } actions: {}
            case .retry:
                ActionScreen {
                    title("Couldn’t confirm your age")
                    Text("Coastal is for adults. Share your age range to continue.")
                } actions: {
                    Button { result = nil; attempt += 1 } label: { Text("Try again").primaryAction() }.buttonStyle(.plain)
                }
            default:
                ProgressView().accessibilityLabel("Checking…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.road.ignoresSafeArea()).preferredColorScheme(.dark)
        .task(id: attempt) { await check() }
        .onChange(of: scene) { _, phase in
            if phase == .active && result == nil && !checking { attempt += 1 }
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
    }

    private func check() async {
        guard scene == .active, !checking else { return }
        checking = true
        defer { checking = false }
        let answer = await AgeCheck.run(StoreAgeSignal(action: request))
        guard !Task.isCancelled else { return }
        result = answer
        if answer == .continueSetup { proceed() }
    }
}
