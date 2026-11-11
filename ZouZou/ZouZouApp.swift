import SwiftUI

@main
struct ZouZouApp: App {
    init() {
        LegacyFavorites.remove()
    }

    var body: some Scene {
        WindowGroup {
            MapProviderRoot()
        }
    }
}
