import SwiftUI

extension TripWhen {
    /// What the time button says: "Leave now", "Leave 8:00 AM", "Arrive by Thu 5:00 PM". The list names the zone once.
    func title(at now: Date, in zone: TimeZone) -> String {
        func clock(_ date: Date) -> String { RegionClock.time(date, in: zone, now: now, phone: zone) }
        return switch self {
        case .now: "Leave now"
        case .leave(let date): date <= now ? "Leave now" : "Leave " + clock(date)
        case .arrive(let date): "Arrive by " + clock(date)
        }
    }

    /// A first time to change from: the next five minutes for leaving, an hour from then for arriving.
    static func suggested(arriving: Bool, at now: Date) -> Date {
        let next = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 300).rounded(.up) * 300)
        return arriving ? next + 3600 : next
    }
}

/// Leave now, leave at a time, or be there by one. The times are the trip's own, wherever the phone is.
struct TripTimePicker: View {
    enum Choice: String, CaseIterable { case now = "Now", leave = "Leave at", arrive = "Arrive by" }
    /// A week. Timetables change after that, and the forecast has long run out.
    private static let farthest: TimeInterval = 7 * 86_400
    let now: Date
    let zone: TimeZone
    let save: (TripWhen) -> Void
    @State private var choice: Choice
    @State private var date: Date
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ when: TripWhen, now: Date, zone: TimeZone, save: @escaping (TripWhen) -> Void) {
        (self.now, self.zone, self.save) = (now, zone, save)
        let start: (Choice, Date) = switch when {
        case .leave(let date) where date > now: (.leave, date)
        case .arrive(let date) where date > now: (.arrive, date)
        default: (.now, TripWhen.suggested(arriving: false, at: now))
        }
        _choice = State(initialValue: start.0)
        _date = State(initialValue: start.1)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Picker("When", selection: $choice) {
                        ForEach(Choice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    if choice != .now {
                        DatePicker(choice.rawValue, selection: $date, in: now...now + Self.farthest, displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.wheel).labelsHidden()
                            .environment(\.timeZone, zone)
                    }
                    if choice != .now, let note = RegionClock.zoneNote(at: date, in: zone) {
                        Text(note).font(.footnote).foregroundStyle(Color.quiet)
                    }
                }.padding(.horizontal, 20).padding(.vertical, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle("When").navigationBarTitleDisplayMode(.inline).solidTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save(picked); dismiss() } }
            }
        }
        // A time already moved by hand stays when the rider switches between leaving and arriving.
        .onChange(of: choice) { old, new in
            if old == .now { date = TripWhen.suggested(arriving: new == .arrive, at: now) }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(choice == .now ? 180 : 400)])
        .preferredColorScheme(.dark)
    }

    private var picked: TripWhen {
        switch choice {
        case .now: .now
        case .leave: date <= now ? .now : .leave(date)
        case .arrive: .arrive(date)
        }
    }
}
