import SwiftUI
import WidgetKit

@main
struct CoastalWidgets: WidgetBundle {
    var body: some Widget {
        BoardWidget()
        RideActivityWidget()
        TripActivityWidget()
    }
}
