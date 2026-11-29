import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HSplitView {
            PhotoListPane()
                .frame(minWidth: 220, idealWidth: 260, maxWidth: 380)

            PreviewPane()
                .frame(minWidth: 300)

            InspectorPane()
                .frame(minWidth: 280, idealWidth: 320, maxWidth: 420)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
