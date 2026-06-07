import SwiftUI

@main
struct WatchDocsApp: App {
    @StateObject private var library = IPhoneDocumentLibrary()

    var body: some Scene {
        WindowGroup {
            ContentView(library: library)
        }
    }
}
