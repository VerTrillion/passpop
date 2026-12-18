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

/// One row of the sidebar. A group belongs to the account, so the same service can be a row in several groups.
struct ServiceID: Hashable {
    var group: String?
    var service: String
}

struct VaultView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: ServiceID?
    @State private var search = ""
    @State private var adding = false

    var body: some View {
        let sections = model.vault?.sections(matching: search) ?? []
        let selected = sections.first { $0.group == selection?.group }?
            .services.first { $0.service == selection?.service }
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(sections, id: \.group) { section in
                    let rows = ForEach(section.services, id: \.service) { service in
                        Label(service.service, systemImage: "key")
                            .badge(service.entries.count)
                            .tag(ServiceID(group: section.group, service: service.service))
                    }
                    // A sidebar section with a header can be collapsed. Accounts in no group stay on top, bare.
                    if let group = section.group { Section(group) { rows } } else { rows }
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            if let selected {
                List(selected.entries) { entry in
                    EntryRow(entry: entry, selection: $selection)
                }
                .navigationTitle(selected.service)
            } else if sections.isEmpty {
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
            AddSheet(selection: $selection, service: selection?.service ?? "", group: selection?.group ?? "")
        }
    }
}

struct EntryRow: View {
    @Environment(AppModel.self) private var model
    let entry: Entry
    @Binding var selection: ServiceID?
    @State private var revealed = false
    @State private var editing = false
    @State private var confirmingDelete = false

    var body: some View {
        // Each field's buttons sit beside it, so it is clear what a copy button copies.
        // The right edge keeps the actions on the whole account.
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.account)
                    Button("Copy Account", systemImage: "doc.on.doc") { model.copy(entry.account, what: "account") }
                        .help("Copy the account name")
                }
                HStack(spacing: 6) {
                    Text(revealed ? entry.password : String(repeating: "•", count: 10))
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button("Copy Password", systemImage: "doc.on.doc") { model.copy(entry.password, what: "password") }
                        .help("Copy the password")
                    Button(revealed ? "Hide Password" : "Show Password", systemImage: revealed ? "eye.slash" : "eye") {
                        revealed.toggle()
                    }
                    .help(revealed ? "Hide the password" : "Show the password")
                }
            }
            Spacer()
            Button("Edit Account", systemImage: "pencil") { editing = true }
                .help("Change the names, the group or the password")
            Button("Delete Account", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                .help("Delete this account")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
        .sheet(isPresented: $editing) {
            EditSheet(
                entry: entry, selection: $selection,
                service: entry.service, account: entry.account, group: entry.group ?? "")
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
    @Binding var selection: ServiceID?
    @State var service: String
    @State var group: String
    @State private var account = ""
    @State private var password = ""
    @State private var error: String?

    var body: some View {
        Form {
            NameField(title: "Service", text: $service, prompt: "github", existing: model.vault?.services ?? [])
            TextField("Account", text: $account, prompt: Text("me@example.com"))
            NameField(title: "Group", text: $group, prompt: "none", existing: model.vault?.groups ?? [])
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
                        try model.change {
                            added = try $0.add(service: service, account: account, password: password, group: group)
                        }
                        selection = added.map { ServiceID(group: $0.group, service: $0.service) }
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
    @Binding var selection: ServiceID?
    @State var service: String
    @State var account: String
    @State var group: String
    @State private var password = ""
    @State private var error: String?

    private var unchanged: Bool {
        password.isEmpty && service == entry.service && account == entry.account && group == (entry.group ?? "")
    }

    var body: some View {
        Form {
            NameField(title: "Service", text: $service, existing: model.vault?.services ?? [])
            TextField("Account", text: $account)
            NameField(title: "Group", text: $group, prompt: "none", existing: model.vault?.groups ?? [])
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
                        // One write for everything. An empty password field means "keep the password".
                        var saved = entry
                        try model.change {
                            saved = try $0.rename(id: entry.id, service: service, account: account)
                            if !password.isEmpty { try $0.setPassword(password, for: entry.id) }
                            saved.group = try $0.setGroup(group, for: entry.id)
                        }
                        // Follow the account to its new row, or the detail pane would go empty.
                        selection = ServiceID(group: saved.group, service: saved.service)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .disabled(unchanged || service.isEmpty || account.isEmpty)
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

/// A text field with a pull-down of the names already in the vault. Typing a name that is not listed makes a new one.
struct NameField: View {
    let title: String
    @Binding var text: String
    var prompt = ""
    let existing: [String]
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField(title, text: $text, prompt: Text(prompt))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)  // as the form aligns its plain text fields
                    .focused($focused)
                Menu("Existing \(title)s", systemImage: "chevron.up.chevron.down") {
                    ForEach(existing, id: \.self) { name in
                        Button(name) { text = name }
                    }
                    Divider()
                    Button("New \(title)…") {
                        text = ""
                        focused = true
                    }
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(existing.isEmpty)
                .help("Choose a \(title.lowercased()) that is already in the vault")
            }
        }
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
