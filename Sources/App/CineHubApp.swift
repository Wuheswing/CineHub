import SwiftUI

@main
struct CineHubApp: App {
    @StateObject private var store = LibraryStore()

    var body: some Scene {
        WindowGroup {
            RootNavigationView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .fullScreenCover(item: $store.activePlayback) { request in
                    PlayerContainerView(request: request)
                        .environmentObject(store)
                }
                .alert("提示", isPresented: Binding(
                    get: { store.alertMessage != nil },
                    set: { if !$0 { store.alertMessage = nil } }
                )) {
                    Button("好", role: .cancel) {
                        store.alertMessage = nil
                    }
                } message: {
                    Text(store.alertMessage ?? "")
                }
        }
    }
}
