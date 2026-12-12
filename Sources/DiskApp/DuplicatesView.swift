import SwiftUI

/// Duplicates (PLAN 2.6). Filled in by phase 6.
struct DuplicatesView: View {
    let map: MapModel

    var body: some View {
        ContentUnavailableView("Duplicates", systemImage: "square.on.square",
                               description: Text("Exact copies and similar photos are listed here."))
    }
}
