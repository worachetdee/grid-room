import SwiftUI

@main
struct GridRoomApp: App {
    var body: some Scene {
        WindowGroup { RoomHost().ignoresSafeArea().statusBarHidden() }
    }
}

private struct RoomHost: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> RoomController { RoomController() }
    func updateUIViewController(_ controller: RoomController, context: Context) {}
}
