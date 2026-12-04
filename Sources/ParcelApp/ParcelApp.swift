import AppKit
import ParcelKit
import SwiftUI

@main
struct ParcelMacApp: App {
    @NSApplicationDelegateAdaptor(ParcelDelegate.self) private var delegate
    @StateObject private var model = ParcelController()
    @StateObject private var updater = MacUpdater()

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(updater)
                .frame(minWidth: 860, minHeight: 560)
                .preferredColorScheme(scheme)
                .onAppear { updater.startAutomaticChecks() }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Computer") { model.showAdd = true }
                    .keyboardShortcut("n", modifiers: .command)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.showSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }

        MenuBarExtra(isInserted: menuBarShown) {
            MenuBarMenu()
                .environmentObject(model)
        } label: {
            Image(nsImage: ParcelArtwork.menuBarImage)
        }
        .menuBarExtraStyle(.menu)
    }

    private var menuBarShown: Binding<Bool> {
        Binding(
            get: { model.settings.showMenuBar },
            set: { model.setShowMenuBar($0) }
        )
    }

    private var scheme: ColorScheme? {
        switch model.settings.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

private struct MenuBarMenu: View {
    @EnvironmentObject private var model: ParcelController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.computers.isEmpty {
            Text("No computers yet")
        } else if model.busy {
            if let activity = model.activity {
                Text(activity)
            }
            Button("Stop") { model.stop() }
        } else {
            ForEach(model.computers) { computer in
                Button("Send Clipboard to \(computer.name)") {
                    model.stageNote(clipboard(), to: computer)
                    showMainWindow()
                }
            }
        }
        Divider()
        Button("Open Parcel") { showMainWindow() }
        Button("Settings") {
            showMainWindow()
            model.showSettings = true
        }
        Divider()
        Button("Quit Parcel") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func clipboard() -> String {
        NSPasteboard.general.string(forType: .string) ?? ""
    }

    private func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
            return
        }
        openWindow(id: "main")
    }
}

enum UpdateWindowCloser {
    static func closeSheets() {
        for window in NSApp.windows where window.isSheet {
            window.close()
        }
        for window in NSApp.windows {
            guard let sheet = window.attachedSheet else { continue }
            window.endSheet(sheet)
            sheet.close()
        }
    }
}

final class ParcelDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        UpdateWindowCloser.closeSheets()
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            sender.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        }
        return true
    }
}
