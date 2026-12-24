import SwiftUI

extension FinishedRide {
    /// What VoiceOver hears when a ride starts or ends. The haptics alone don't say which.
    /// A ride that Coastal picked up again after a restart isn't new.
    static func announcement(from before: UUID?, to after: UUID?, started: Date? = nil, now: Date = .now) -> String? {
        guard after != nil else { return before == nil ? nil : "Ride finished." }
        guard before != after else { return nil }
        if let started, now.timeIntervalSince(started) > 60 { return "Your ride is still recording." }
        return "Ride started."
    }

    /// Spoken after whatever is being said. A trip's next step comes at the same moment and matters more.
    static func queued(_ announcement: String) -> AttributedString {
        var line = AttributedString(announcement)
        line.accessibilitySpeechAnnouncementPriority = .low
        return line
    }

    /// "2.4 mi · 18 min · 9% used". A partial ride leaves out the charge, which may be incomplete.
    static func summary(_ ride: Ride, prefs: Preferences) -> String {
        let minutes = max(0, ride.duration)
        let time = Duration.seconds(minutes < 60 ? minutes : (minutes / 60).rounded() * 60)
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
        var parts = ["\(prefs.number(ride.miles, digits: ride.miles < 10 ? 1 : 0)) \(prefs.unit)", time]
        if !ride.interrupted { parts.append("\(ride.spent)% used") }
        return parts.joined(separator: " · ")
    }

    /// Shown under the summary of a partial ride.
    var partialLine: String { "Partial ride. " + (note ?? "The connection ended early.") }
}

/// The result of the ride that just ended, like the Watch's summary. One tap opens the ride.
struct FinishedRideCard: View {
    let session: BoardSession
    let finished: FinishedRide
    let ride: Ride

    var body: some View {
        let summary = FinishedRide.summary(ride, prefs: session.prefs)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                NavigationLink { RideDetail(session: session, ride: ride) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.archivePending ? "Ride not saved yet" : "Ride saved")
                            .font(.footnote.weight(.medium)).foregroundStyle(session.archivePending ? Color.caution : Color.quiet)
                        HStack(spacing: 8) {
                            Text(summary).font(.system(.headline, design: .rounded)).monospacedDigit().multilineTextAlignment(.leading)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.quiet)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .accessibilityLabel("Last ride, " + summary + (session.archivePending ? ", not saved yet" : ""))
                .accessibilityHint("Opens the ride.")
                .accessibilityIdentifier("finishedRide")
                Button { session.finished = nil } label: {
                    Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(Color.quiet).tapArea()
                }
                .accessibilityLabel("Dismiss")
                .accessibilityIdentifier("dismissFinishedRide")
            }
            if ride.interrupted {
                Label(finished.partialLine, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline).foregroundStyle(Color.caution)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("partialNote")
            }
        }
    }
}
