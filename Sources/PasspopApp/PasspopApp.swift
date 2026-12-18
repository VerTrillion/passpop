import AppKit
import CryptoKit
import PasspopCore
import SwiftUI

@main
struct PasspopApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Passpop", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 620, minHeight: 380)
        }
        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started from `swift run` there is no app bundle, so ask for a Dock icon and focus.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }
}

@MainActor @Observable
final class AppModel {
    let store = VaultStore()
    /// nil while locked.
    private(set) var vault: Vault?
    private(set) var hasVault: Bool
    /// Whether unlocking asks for Touch ID. Read from the vault file, so it follows `passpop touchid on|off`.
    private(set) var usesTouchID = true
    /// Errors and notices, shown at the bottom of the window.
    var message: String?

    /// Held in memory only while unlocked.
    private var key: SymmetricKey?
    private var copiedChangeCount: Int?

    init() {
        hasVault = store.exists
        usesTouchID = (try? store.usesTouchID) ?? true
    }

    func unlock() async {
        let store = store
        do {
            // Off the main thread: the Secure Enclave call waits for Touch ID.
            let (key, vault) = try await Task.detached { () throws -> (SymmetricKey, Vault) in
                let key = try store.unlock()
                return (key, try store.read(key: key))
            }.value
            self.key = key
            self.vault = vault
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    func lock() {
        clearClipboard()
        key = nil
        vault = nil
    }

    /// Picks up what the CLI changed while the app was in the background.
    func reload() {
        hasVault = store.exists
        usesTouchID = (try? store.usesTouchID) ?? true
        guard let key else { return }
        do {
            vault = try store.read(key: key)
        } catch {
            message = error.localizedDescription
        }
    }

    func change(_ body: (inout Vault) throws -> Void) throws {
        guard let key else { return }
        try store.update(key: key, body)
        vault = try store.read(key: key)
        message = nil
    }

    /// Makes a new device slot. It unlocks first, as the CLI does, so turning Touch ID off takes one last touch.
    func setTouchID(_ on: Bool) async throws {
        let store = store
        try await Task.detached {
            try store.replaceDeviceSlot(key: try store.unlock(), touchID: on)
        }.value
        usesTouchID = on
    }

    /// `what` names the field in the notice, so the owner sees which one went to the clipboard.
    func copy(_ secret: String, what: String) {
        do {
            let changeCount = try SecretClipboard.write(secret)
            copiedChangeCount = changeCount
            message = "Copied the \(what). The clipboard clears in \(SecretClipboard.clearAfter) seconds."
            Task {
                try? await Task.sleep(for: .seconds(SecretClipboard.clearAfter))
                if copiedChangeCount == changeCount { clearClipboard() }
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func clearClipboard() {
        guard let copiedChangeCount else { return }
        SecretClipboard.clear(ifUnchangedSince: copiedChangeCount)
        self.copiedChangeCount = nil
        message = nil
    }
}
