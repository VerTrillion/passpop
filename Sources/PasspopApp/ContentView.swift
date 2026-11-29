import AppKit
import PasspopCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var inactivityLock: Task<Void, Never>?

    /// Seconds in the background before the app locks itself.
    private let inactivityLimit = 120

    var body: some View {
        Group {
            if model.vault == nil { LockedView() } else { VaultView() }
        }
        .safeAreaInset(edge: .bottom) {
            if let message = model.message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.bar)
            }
        }
        // Lock when the Mac sleeps, the screen locks, the user switches away, or the app quits.
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            model.lock()
        }
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)
        ) { _ in
            model.lock()
        }
        .onReceive(
            DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.screenIsLocked"))
        ) { _ in
            model.lock()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            model.lock()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            inactivityLock = Task {
                try? await Task.sleep(for: .seconds(inactivityLimit))
                if !Task.isCancelled { model.lock() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            inactivityLock?.cancel()
            model.reload()
        }
    }
}

struct LockedView: View {
    @Environment(AppModel.self) private var model
    @State private var unlocking = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            if model.hasVault {
                Button("Unlock") {
                    unlocking = true
                    Task {
                        await model.unlock()
                        unlocking = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(unlocking)
            } else {
                Text("No vault yet").font(.headline)
                Text("Run `passpop init` in Terminal, then come back.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct VaultView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?
    @State private var search = ""
    @State private var adding = false

    private var groups: [(service: String, entries: [Entry])] {
        let all = model.vault?.grouped ?? []
        guard !search.isEmpty else { return all }
        return all.filter { group in
            group.service.localizedCaseInsensitiveContains(search)
                || group.entries.contains { $0.account.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(groups, id: \.service, selection: $selection) { group in
                Label(group.service, systemImage: "key")
                    .badge(group.entries.count)
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            if let group = groups.first(where: { $0.service == selection }) {
                List(group.entries) { entry in
                    EntryRow(entry: entry)
                }
                .navigationTitle(group.service)
            } else if groups.isEmpty {
                ContentUnavailableView(
                    "No accounts", systemImage: "key", description: Text("Add one with the + button."))
            } else {
                ContentUnavailableView("Select a service", systemImage: "key")
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Add Account", systemImage: "plus") { adding = true }
                    .help("Add an account")
            }
            ToolbarItem {
                Button("Lock", systemImage: "lock") { model.lock() }
                    .help("Lock the vault")
            }
            ToolbarItem {
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .help("Settings")
            }
        }
        .sheet(isPresented: $adding) {
            AddSheet(selection: $selection, service: selection ?? "")
        }
    }
}

struct EntryRow: View {
    @Environment(AppModel.self) private var model
    let entry: Entry
    @State private var revealed = false
    @State private var editing = false
    @State private var confirmingDelete = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.account)
                Text(revealed ? entry.password : String(repeating: "•", count: 10))
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            Button("Copy Password", systemImage: "doc.on.doc") { model.copy(entry.password) }
                .help("Copy the password")
            Button(revealed ? "Hide Password" : "Show Password", systemImage: revealed ? "eye.slash" : "eye") {
                revealed.toggle()
            }
            .help(revealed ? "Hide the password" : "Show the password")
            Button("Change Password", systemImage: "pencil") { editing = true }
                .help("Change the password")
            Button("Delete Account", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                .help("Delete this account")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
        .sheet(isPresented: $editing) {
            EditSheet(entry: entry)
        }
        .confirmationDialog("Delete \(entry.service) / \(entry.account)?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                do {
                    try model.change { $0.remove(id: entry.id) }
                } catch {
                    model.message = error.localizedDescription
                }
            }
        }
    }
}

struct AddSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String?
    @State var service: String
    @State private var account = ""
    @State private var password = ""
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Service", text: $service, prompt: Text("github"))
            TextField("Account", text: $account, prompt: Text("me@example.com"))
            PasswordField(password: $password)
            if let error { Text(error).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    do {
                        var added: Entry?
                        try model.change { added = try $0.add(service: service, account: account, password: password) }
                        selection = added?.service
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .disabled(service.isEmpty || account.isEmpty || password.isEmpty)
            }
        }
    }
}

struct EditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: Entry
    @State private var password = ""
    @State private var error: String?

    var body: some View {
        Form {
            LabeledContent("Account", value: "\(entry.service) / \(entry.account)")
            PasswordField(password: $password)
            if let error { Text(error).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    do {
                        try model.change { try $0.setPassword(password, for: entry.id) }
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .disabled(password.isEmpty)
            }
        }
    }
}

/// The Settings window (Cmd-comma). It works locked or unlocked, because changing the mode unlocks by itself.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var changing = false
    @State private var error: String?

    var body: some View {
        Form {
            Toggle(
                "Ask for Touch ID to unlock",
                isOn: Binding(
                    get: { model.usesTouchID },
                    set: { on in
                        changing = true
                        Task {
                            do {
                                try await model.setTouchID(on)
                                error = nil
                            } catch {
                                self.error = error.localizedDescription
                            }
                            changing = false
                        }
                    })
            )
            .disabled(!model.hasVault || changing)
            Text(
                "When off, any program running as you can read the vault without a prompt. "
                    + "A copied vault file stays useless on another Mac either way. "
                    + "The setting also applies to the passpop command."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .frame(width: 440)
    }
}

/// A password field with a show/hide toggle and a generator.
struct PasswordField: View {
    @Binding var password: String
    @State private var revealed = false

    var body: some View {
        LabeledContent("Password") {
            HStack {
                Group {
                    if revealed {
                        TextField("Password", text: $password)
                    } else {
                        SecureField("Password", text: $password)
                    }
                }
                .labelsHidden()
                .font(.system(.body, design: .monospaced))
                Button(revealed ? "Hide Password" : "Show Password", systemImage: revealed ? "eye.slash" : "eye") {
                    revealed.toggle()
                }
                .labelStyle(.iconOnly)
                .help(revealed ? "Hide the password" : "Show the password")
                Button("Generate") {
                    if let generated = try? PasswordGenerator.generate() {
                        password = generated
                        revealed = true
                    }
                }
            }
        }
    }
}
