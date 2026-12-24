import SwiftUI

struct MileageView: View {
    let session: BoardSession
    @State private var confirm = false
    @State private var starting = false
    private var p: Preferences { session.prefs }
    private var live: Mileage? { session.currentMileage }
    private var reading: Mileage? { live ?? session.lastMileage }

    var body: some View {
        List {
            if let reading {
                Section {
                    LeadFigure(title: live == nil ? "Stock odometer, last reading" : "Stock odometer",
                               amount: p.number(reading.total, digits: 2), unit: p.unit,
                               note: live == nil ? reading.date.formatted(.relative(presentation: .named)) : nil,
                               identifier: "controllerTotal")
                }
                Section {
                    if reading.discontinuity {
                        Label("Odometer changed. Reset the trip.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color.caution)
                    }
                    if let trip = reading.shownTrip(on: p.setup) {
                        LabeledContent(trip.stock ? "Trip, stock wheels" : "Trip", value: "\(p.number(trip.miles, digits: 2)) \(p.unit)")
                    } else if reading.trip != nil {
                        Text("Wheels changed. Reset the trip.").foregroundStyle(Color.quiet)
                    }
                    Button(reading.trip == nil ? "Start trip" : "Reset trip") { starting = reading.trip == nil; confirm = true }
                        .disabled(live == nil || session.awaitingMileage || session.active != nil || session.pending != nil)
                    if let notice = session.notice { Text(notice).foregroundStyle(Color.caution) }
                }
                Section {
                    LabeledContent("Rides in Coastal", value: "\(p.number(session.recordedMiles, digits: 2)) \(p.unit)")
                }
            } else {
                ContentUnavailableView("No mileage reading", systemImage: "gauge.with.dots.needle.67percent",
                    description: Text("Connect your board to see mileage."))
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.road)
        .navigationTitle("Odometer & trip").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(starting ? "Start trip?" : "Start the trip from zero?", isPresented: $confirm, titleVisibility: .visible) {
            Button(starting ? "Start" : "Reset") {
                session.notice = nil
                session.requestBoundary(.restartTrip)
            }
        }
        .onChange(of: session.linkID) { _, _ in confirm = false }
    }
}
