import SwiftUI

@main
struct MkayApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let app: AppModel

    init() {
        OldName.adopt() // Before anything reads the library or settings.
        app = .shared
    }

    var body: some Scene {
        Window("Mkay", id: "main") {
            RootView()
                .environment(app)
                .frame(minWidth: 720, minHeight: 480)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(after: .appInfo) { UpdateCommands() }
            CommandGroup(replacing: .newItem) {
                Button("Add Videos…") { app.chooseVideos() }.keyboardShortcut("o")
                Button("Open Link…") { app.askForLink() }.keyboardShortcut("t")
                Button("Edit Link…") { app.web.showPanel(editing: true) }.keyboardShortcut("l").disabled(app.web.current == nil)
                Button(app.web.current == nil ? "Close Window" : "Close Site") {
                    if let site = app.web.current { app.web.close(site) } else { NSApp.keyWindow?.performClose(nil) }
                }
                .keyboardShortcut("w")
            }
            CommandMenu("Site") {
                Group {
                    Button("Reload") { app.web.current?.view.reload() }.keyboardShortcut("r")
                    Button("Back") { app.web.current?.view.goBack() }.keyboardShortcut("[")
                    Button("Forward") { app.web.current?.view.goForward() }.keyboardShortcut("]")
                    Button("Next Open Site") { app.web.selectNext() }.keyboardShortcut(.tab, modifiers: .control)
                    Button("Back to Videos") { app.showVideos() }.keyboardShortcut("h", modifiers: [.command, .shift])
                }
                .disabled(app.web.current == nil)
                if Browser.worksInSafari {
                    Divider()
                    Button("Use the Blocker in Safari…") { app.web.showSafariSettings() }
                }
            }
            CommandGroup(replacing: .help) {
                Link("Mkay on GitHub", destination: URL(string: "https://github.com/rijan-rayamajhi/mkay")!)
                Button("Licenses") {
                    for name in ["LGPL-3.0", "GPL-3.0", "ThirdPartyNotices"] {
                        if let file = Bundle.main.url(forResource: name, withExtension: "txt") { NSWorkspace.shared.open(file) }
                    }
                }
            }
        }
    }
}

/// Version 1.0.0 was called Matinee. Brings its library and settings along, once.
private enum OldName {
    static func adopt() {
        let files = FileManager.default, support = URL.applicationSupportDirectory
        let old = support.appending(path: "Matinee"), new = support.appending(path: "Mkay")
        guard files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) else { return }
        do { try files.moveItem(at: old, to: new) }
        catch { NSLog("Mkay: could not move the old library: %@", error.localizedDescription); return }
        if let settings = UserDefaults(suiteName: "local.matinee.player") {
            for key in ["volume", "fills"] {
                if let value = settings.object(forKey: key) { UserDefaults.standard.set(value, forKey: key) }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) { AppModel.shared.open(urls) }
    func applicationDidBecomeActive(_ notification: Notification) { AppModel.shared.library.refresh() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !AppModel.shared.floating }
    func applicationWillTerminate(_ notification: Notification) { AppModel.shared.savePosition(); AppModel.shared.library.flush() }
    func applicationDidFinishLaunching(_ notification: Notification) {
        Updates.shared.start()
        #if DEBUG
        SelfTest.start()
        #endif
    }
}
