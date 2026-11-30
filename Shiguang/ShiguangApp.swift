import SwiftUI

@main struct ShiguangApp: App {
    @StateObject private var library = PhotoLibrary()
    var body: some Scene {
        WindowGroup {
            HomeView().environmentObject(library).preferredColorScheme(.dark)
                .tint(Color(red: 0.47, green: 0.53, blue: 1))
                .alert("提示", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
                    Button("知道了") { library.error = nil }
                } message: { Text(library.error ?? "") }
        }
    }
}
