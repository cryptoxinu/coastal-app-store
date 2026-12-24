import SwiftUI
import WidgetKit

/// Reads what the watch app last wrote. The second entry marks the values as last known
/// once they are old, so no reload is spent just to age them.
struct BoardProvider: TimelineProvider {
    private var shared: UserDefaults? { UserDefaults(suiteName: WatchComplication.appGroup) }

    func placeholder(in context: Context) -> BoardEntry {
        BoardEntry(date: .now, summary: .sample, relevance: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (BoardEntry) -> Void) {
        let summary = context.isPreview ? .sample : WatchComplication.load(from: shared)
        completion(BoardEntry(date: .now, summary: summary, relevance: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BoardEntry>) -> Void) {
        let summary = WatchComplication.load(from: shared)
        // Rank higher in the Smart Stack during a ride.
        let relevance = TimelineEntryRelevance(score: summary?.riding == true ? 100 : 1)
        var entries = [BoardEntry(date: .now, summary: summary, relevance: relevance)]
        // Stale entries count the short age up, so a morning glance shows "9h", not yesterday as current.
        if let summary {
            entries += summary.ageSteps(after: .now).map {
                BoardEntry(date: $0, summary: summary, relevance: TimelineEntryRelevance(score: 1))
            }
        }
        completion(Timeline(entries: entries, policy: .never))
    }
}

struct BoardComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WatchComplication.kind, provider: BoardProvider()) { entry in
            BoardComplicationView(entry: entry)
        }
        .configurationDisplayName("Board")
        .description("Battery, range and odometer.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

@main
struct CoastalComplications: WidgetBundle {
    var body: some Widget {
        BoardComplication()
    }
}
