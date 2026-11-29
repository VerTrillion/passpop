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
    /// Errors and notices, shown at the bottom of the window.
    var message: String?

    /// Held in memory only while unlocked.
    private var key: SymmetricKey?
    private var copiedChangeCount: Int?

    init() {
        hasVault = store.exists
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

    func copy(_ secret: String) {
        do {
            let changeCount = try SecretClipboard.write(secret)
            copiedChangeCount = changeCount
            message = "Copied. The clipboard clears in \(SecretClipboard.clearAfter) seconds."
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
