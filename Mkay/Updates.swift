import Sparkle
import SwiftUI

/// Gets new versions from GitHub, through Sparkle. An update is only installed if it was signed with
/// Mkay's own key, so a changed download or update list is refused.
@MainActor @Observable
final class Updates: NSObject, SPUStandardUserDriverDelegate {
    static let shared = Updates()

    /// A copy built for Safari is left alone: the public download would take its Safari blocker away.
    static let isAvailable: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["MKAY_UPDATES"] != nil
        #else
        !Browser.worksInSafari
        #endif
    }()

    private(set) var canCheck = false
    private(set) var checksDaily = false

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []
    @ObservationIgnored private var waiting = false
    private var updater: SPUUpdater? { controller?.updater }

    func start() {
        guard Self.isAvailable, controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        self.controller = controller
        // Sparkle has its own checkbox for this too, so the menu follows it.
        watches = [
            controller.updater.observe(\.canCheckForUpdates, options: .initial) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.canCheck = updater.canCheckForUpdates }
            },
            controller.updater.observe(\.automaticallyChecksForUpdates, options: .initial) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.checksDaily = updater.automaticallyChecksForUpdates }
            },
        ]
    }

    func check() { updater?.checkForUpdates() }
    func checkDaily(_ on: Bool) { updater?.automaticallyChecksForUpdates = on }

    /// News of an update never covers a film. It waits until the film is closed.
    func filmClosed() {
        guard waiting else { return }
        waiting = false
        updater?.checkForUpdates() // brings up the update that was found
    }

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        MainActor.assumeIsolated { AppModel.shared.current == nil }
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        MainActor.assumeIsolated { waiting = !handleShowingUpdate }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { waiting = false }
    }
}

struct UpdateCommands: View {
    private let updates = Updates.shared

    var body: some View {
        if Updates.isAvailable {
            Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
            Toggle("Check for Updates Daily", isOn: Binding { updates.checksDaily } set: { updates.checkDaily($0) })
        }
    }
}
