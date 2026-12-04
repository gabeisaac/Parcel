import ParcelKit
import SwiftUI

@main
struct ParcelPhoneApp: App {
    @StateObject private var model = ParcelController()

    var body: some Scene {
        WindowGroup {
            PhoneRootView()
                .environmentObject(model)
                .preferredColorScheme(scheme)
                .onOpenURL { model.openParcelURL($0) }
                .onAppear { model.collectShareInbox() }
        }
    }

    private var scheme: ColorScheme? {
        switch model.settings.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
