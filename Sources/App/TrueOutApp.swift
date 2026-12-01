import SwiftUI

@main
struct TrueOutApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra {
            RootView().environmentObject(state)
        } label: {
            Image(nsImage: MenuIcon.image(active: state.running))
        }
        .menuBarExtraStyle(.window)
    }
}
