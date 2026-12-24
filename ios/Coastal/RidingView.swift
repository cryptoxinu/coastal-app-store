import SwiftUI

/// What the riding screen shows, already in the rider's units. Nil is a reading the board isn't sending now.
struct RideReadings {
    enum Link { case connected, demo, reconnecting }

    let name: String
    let link: Link
    let speed: String?
    let speedUnit: String
    let distance: String
    let start: Date
    let charge: Int?
    /// The last charge the ride heard, for VoiceOver while the board is quiet.
    let lastCharge: Int
    let reserve: Int
    /// "≈4.3 mi left"
    let range: String?
    let mode: String?
    let beams: String?
    /// The phone's own speed, when the rider turned it on.
    let gps: String?
    let reserveWarning: Int?
}

extension BoardSession {
    func rideReadings(_ ride: Ride, at now: Date) -> RideReadings {
        // A service refresh keeps the link and its readings, so it isn't a gap.
        let quiet = rideGap != nil || !(connected || refreshingServices || unlocking)
        let mph = quiet ? nil : correctedSpeed(at: now)
        let miles = quiet ? nil : rangeEstimate?.shown
        let lit = !quiet && board.values[.lights] != nil
        return RideReadings(name: boardName, link: quiet ? .reconnecting : (demo ? .demo : .connected),
                            speed: mph.map { prefs.number($0) }, speedUnit: prefs.speedUnit,
                            distance: "\(prefs.number(ride.miles)) \(prefs.unit)", start: ride.start,
                            charge: quiet ? nil : board.byte(.battery), lastCharge: ride.remaining, reserve: prefs.reserve,
                            range: miles.map { "≈\(prefs.number($0)) \(prefs.unit) left" },
                            mode: quiet ? nil : board.modeName, beams: lit ? "Beams " + board.display(.lights).lowercased() : nil,
                            gps: gps.tracking ? "GPS \(prefs.number(gps.liveSpeed(at: now)?.mph)) \(prefs.speedUnit)" : nil,
                            reserveWarning: reserveWarning)
    }
}

/// Speed is the hero. Everything that can't be used while riding is gone, and a gap in readings moves nothing.
struct RidingView: View {
    let ride: RideReadings
    /// The room across, which sets the size of the speed.
    let width: CGFloat
    let openSpeed: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var large: Bool { typeSize.isAccessibilitySize }

    /// How wide the widest speed is for each point of type, so the number never changes size mid-ride.
    private static let widest: CGFloat = {
        let plain = UIFont.monospacedDigitSystemFont(ofSize: 100, weight: .heavy)
        let font = UIFont(descriptor: plain.fontDescriptor.withDesign(.rounded) ?? plain.fontDescriptor, size: 100)
        return ("100.6" as NSString).size(withAttributes: [.font: font]).width / 100
    }()

    private var size: CGFloat { max(72, (width * 0.98 / Self.widest).rounded(.down)) }

    var body: some View {
        VStack(spacing: large ? 16 : 0) {
            if !large {
                top
                Spacer(minLength: 12)
            }
            speed
            trip.padding(.top, large ? 0 : 12)
            if !large { Spacer(minLength: 12) }
            if let reserve = ride.reserveWarning {
                Label("Battery at \(reserve)%.", systemImage: "battery.25percent")
                    .font(.headline).foregroundStyle(Color.onEmber)
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.caution, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.bottom, large ? 0 : 16)
                    .accessibilityIdentifier("reserveBanner")
            }
            // At accessibility sizes the speed comes first, or the smallest phone hides it under Finish ride.
            if large { top }
            strip
        }
    }

    private var top: some View {
        VStack(spacing: 4) {
            Text(ride.name).font(.headline).multilineTextAlignment(.center)
            switch ride.link {
            case .connected: Text("Connected").foregroundStyle(Color.charge)
            case .demo: Text("Demo").foregroundStyle(Color.caution)
            case .reconnecting:
                // One word at the largest sizes, so the line under the name keeps its height.
                Text(large ? "Reconnecting" : BoardSession.gapNotice).foregroundStyle(Color.caution)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityLabel(BoardSession.gapNotice).accessibilityIdentifier("rideGap")
            }
        }
        .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity)
    }

    private var speed: some View {
        Button(action: openSpeed) {
            VStack(spacing: 0) {
                ZStack {
                    // Holds the widest speed's place.
                    digits("100.6").hidden()
                    if let speed = ride.speed { digits(speed) } else {
                        Text("—").font(.system(size: size * 0.4, weight: .regular)).foregroundStyle(Color.quiet)
                    }
                }
                Text(ride.speedUnit).font(.system(.title2, design: .rounded, weight: .semibold)).foregroundStyle(Color.quiet)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .accessibilityIdentifier("liveSpeed")
        .accessibilityLabel("Speed")
        .accessibilityValue(ride.speed.map { $0 + " " + ride.speedUnit } ?? "Unavailable")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func digits(_ text: String) -> some View {
        Text(text).font(.system(size: size, weight: .heavy, design: .rounded)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.5)
    }

    private var trip: some View {
        HStack(spacing: 8) {
            Text(ride.distance).accessibilityLabel("Distance").accessibilityValue(ride.distance)
            Text("·").accessibilityHidden(true)
            Text(ride.start, style: .timer)
                .accessibilityLabel("Ride time").accessibilityValue(Text(ride.start, style: .timer))
                .accessibilityAddTraits(.updatesFrequently)
        }
        .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.5)
    }

    /// Charge, range and the reserve on one bar, with the mode and lights under it.
    private var strip: some View {
        let sides = large ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout())
        let line = large ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(spacing: 12) {
            VStack(spacing: 8) {
                sides {
                    reading(ride.charge.map { "\($0)%" })
                    if !large { Spacer(minLength: 8) }
                    reading(ride.range)
                }
                ChargeBar(percent: ride.charge, reserve: ride.reserve)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Battery and Range")
            .accessibilityValue(spokenCharge)
            line {
                LiveMode(name: ride.mode)
                if let beams = ride.beams { Text(beams) }
                if let gps = ride.gps { Text(gps).monospacedDigit() }
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(Color.quiet)
        }
    }

    private func reading(_ text: String?) -> some View {
        Text(text ?? "—").font(.system(.title3, design: .rounded, weight: text == nil ? .regular : .semibold)).monospacedDigit()
            .foregroundStyle(text == nil ? Color.quiet : Color.ink)
    }

    private var spokenCharge: String {
        guard let charge = ride.charge else { return "Unavailable, last reading \(ride.lastCharge) percent" }
        return "\(charge) percent, \(ride.range?.spokenFigure ?? "range unavailable"), \(ride.reserve) percent reserve"
    }
}

/// The charge as a bar with a mark at the reserve. Without a reading it is empty.
struct ChargeBar: View {
    let percent: Int?
    let reserve: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.raised)
                if let percent {
                    Capsule().fill(percent <= reserve ? Color.caution : Color.charge)
                        .frame(width: space.size.width * CGFloat(percent) / 100)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: percent)
                    Capsule().fill(Color.ink).frame(width: 3, height: 16)
                        .overlay(Capsule().stroke(Color.road, lineWidth: 1))
                        .offset(x: (space.size.width - 3) * CGFloat(reserve) / 100)
                }
            }.frame(height: 8)
        }.frame(height: 8)
    }
}
