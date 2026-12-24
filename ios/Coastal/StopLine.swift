import SwiftUI

/// The stops of one train or bus as a line, from where the rider boards, or the last stop passed, to where they get off.
/// It shows only what the timetable lists, and moves only when a stop is known to have passed.
struct StopLine: View {
    struct Row: Equatable {
        enum Place { case start, between, more, exit }
        let name: String
        let place: Place
    }

    let rows: [Row]
    /// Before boarding, the stop to board at matters as much as the one to get off at.
    var waiting = false

    /// `next` is the stop ahead by its place in the ride's stops, or nil when that isn't known. Long rides keep both ends
    /// and count the middle.
    static func rows(_ calls: [StopCall], next: Int?, limit: Int = 7) -> [Row] {
        guard calls.count > 1 else { return [] }
        let behind = min(max(0, (next ?? 1) - 1), calls.count - 2)
        let names = calls[behind...].map(\.name), last = names.count - 1
        let head = names.count > limit ? limit - 2 : last
        var rows = names[..<head].enumerated().map { Row(name: $1, place: $0 == 0 ? .start : .between) }
        if head < last { rows.append(Row(name: "\(last - head) more stops", place: .more)) }
        rows.append(Row(name: names[last], place: .exit))
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                let bold = row.place == .exit || (waiting && row.place == .start)
                Text(row.name).font(bold ? .headline : .subheadline).foregroundStyle(bold ? Color.ink : Color.quiet)
                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 7).padding(.leading, 32)
                    // Behind the words, so the line is as tall as they are and joins up from row to row.
                    .background(alignment: .leading) { mark(row, last: index == rows.count - 1).frame(width: 18) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stops: " + rows.map(\.name).formatted(.list(type: .and)))
    }

    /// The line runs through every stop and ends at the first and last. A long middle is dotted.
    private func mark(_ row: Row, last: Bool) -> some View {
        ZStack {
            VStack(spacing: 0) {
                Rectangle().fill(row.place == .start ? Color.clear : Color.rail)
                Rectangle().fill(last ? Color.clear : Color.rail)
            }.frame(width: 4)
            switch row.place {
            case .start: Circle().strokeBorder(Color.ink, lineWidth: 3).background(Circle().fill(Color.road)).frame(width: 14, height: 14)
            case .between: Circle().fill(Color.ink).frame(width: 8, height: 8)
            case .more:
                VStack(spacing: 4) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.quiet).frame(width: 4, height: 4) } }
                    .padding(.vertical, 4).background(Color.road)
            case .exit: Circle().fill(Color.ink).frame(width: 16, height: 16)
            }
        }
    }
}

private extension Color {
    static let rail = ink.opacity(0.35)
}
