import MapKit
import SwiftUI

/// The pin stays at the centre while the rider pans or zooms.
struct PlanPointPicker: View {
    let title: String
    let pick: (PlanPlace) -> Void
    @State private var position: MapCameraPosition
    @State private var center: CLLocationCoordinate2D
    @Environment(\.dismiss) private var dismiss

    init(title: String, region: MKCoordinateRegion, pick: @escaping (PlanPlace) -> Void) {
        self.title = title
        self.pick = pick
        _position = State(initialValue: .region(region))
        _center = State(initialValue: region.center)
    }

    var body: some View {
        NavigationStack {
            Map(position: $position, interactionModes: [.pan, .zoom])
                .onMapCameraChange(frequency: .continuous) { center = $0.region.center }
                .overlay {
                    Image(systemName: "plus.circle.fill").font(.largeTitle)
                        .foregroundStyle(Color.road, Color.ember).allowsHitTesting(false).accessibilityHidden(true)
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .solidTitle()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                .safeAreaInset(edge: .bottom) {
                    Button("Use this point") {
                        pick(PlanPlace(point: Spot(lat: center.latitude, lon: center.longitude)))
                        dismiss()
                    }.font(.headline).frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundStyle(Color.road).background(Color.ember, in: .rect(cornerRadius: 18))
                        .padding(20)
                }
        }
    }
}
