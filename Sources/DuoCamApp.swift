import SwiftUI

@main
struct DuoCamApp: App {
    var body: some Scene {
        WindowGroup {
            CameraScreen()
                .ignoresSafeArea()
                .statusBarHidden(true)
        }
    }
}

struct CameraScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> CameraViewController { CameraViewController() }
    func updateUIViewController(_ uiViewController: CameraViewController, context: Context) {}
}
