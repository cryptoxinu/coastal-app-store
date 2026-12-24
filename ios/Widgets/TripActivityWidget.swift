import ActivityKit
import SwiftUI
import WidgetKit

/// The followed trip's next turn. Stale means Coastal hasn't had a good fix lately: the leg shows without a
/// distance, so an old arrow is never taken as current. On a paired Watch, iOS shows the compact views.
struct TripActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripAttributes.self) { context in
            TripBanner(state: context.state, stale: context.isStale)
                .padding(14)
                .activityBackgroundTint(Color.road.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(CoastalRoute.trip.url)
        } dynamicIsland: { context in
            let state = context.state, stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TurnArrow(state: state, stale: stale, size: 40).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let distance = state.shownDistance(stale: stale) {
                        Text(distance).font(.system(.largeTitle, design: .rounded).bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(state.shownText(stale: stale)).font(.title3.weight(.semibold)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                TurnArrow(state: state, stale: stale, size: 16)
            } compactTrailing: {
                Text(state.shownDistance(stale: stale) ?? "").font(.system(.body, design: .rounded).bold()).monospacedDigit()
            } minimal: {
                TurnArrow(state: state, stale: stale, size: 14)
            }
            .keylineTint(.ember)
            .widgetURL(CoastalRoute.trip.url)
        }
    }
}

extension TripAttributes.ContentState {
    /// A distance only for a current turn. Stale, the Lock Screen says to check Coastal instead.
    func shownDistance(stale: Bool) -> String? { stale || phase != .turn ? nil : distance }

    func shownText(stale: Bool) -> String {
        if phase == .paused || (phase == .turn && stale) { return "Turns paused. Stop safely." }
        if stale, !final { return "Check Coastal" }
        switch phase {
        case .maps: return "Using Maps"
        default: return text
        }
    }
}

private struct TurnArrow: View {
    let state: TripAttributes.ContentState
    let stale: Bool
    let size: CGFloat
    private var warns: Bool { state.phase == .offRoute || state.phase == .paused || stale && !state.final }

    var body: some View {
        Image(systemName: stale && !state.final ? "location.slash" : state.symbol)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(warns ? Color.caution : Color.ember)
            .accessibilityHidden(true)
    }
}

private struct TripBanner: View {
    let state: TripAttributes.ContentState
    let stale: Bool

    var body: some View {
        HStack(spacing: 14) {
            TurnArrow(state: state, stale: stale, size: 44).frame(width: 56)
            VStack(alignment: .leading, spacing: 2) {
                if let distance = state.shownDistance(stale: stale) {
                    Text(distance).font(.system(.largeTitle, design: .rounded).bold()).monospacedDigit()
                }
                Text(state.shownText(stale: stale)).font(.headline).lineLimit(2)
                if let note = state.note, !stale { Text(note).font(.subheadline).foregroundStyle(Color.quiet).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if state.recording {
                Image(systemName: "record.circle").foregroundStyle(Color.stop).accessibilityLabel("Recording")
            }
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }
}
