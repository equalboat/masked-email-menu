import AppKit
import Security
import ServiceManagement

// MARK: - Keychain

/// The API token lives only in the login Keychain, never in files or defaults.
private enum KeychainStore {
    private static let service = "local.masked-email-menu"
    private static let account = "fastmail-api-token"

    static func token() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty
        else { return nil }
        return value
    }

    @discardableResult
    static func save(_ token: String) -> Bool {
        clear()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: Data(token.utf8),
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var newItem: NSMenuItem!
    private var labeledItem: NSMenuItem!
    private var recentsItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var isCreating = false
    private var statusResetTask: Task<Void, Never>?

    private let recentsKey = "recentMaskedEmails"
    private let maxRecents = 8
    private let labelsKey = "recentMaskedEmailLabels"

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        buildStatusItem()
        if KeychainStore.token() == nil {
            // First launch: ask once, and stay usable if the user declines.
            _ = promptForToken()
        }
    }

    private func buildMainMenu() {
        // LSUIElement apps show no menu bar, but a main menu is still what makes
        // Cmd-V / Cmd-C reach the text fields in our modal dialogs.
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit Masked Email",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        restoreStatusImage()

        let menu = NSMenu()
        menu.autoenablesItems = false

        newItem = NSMenuItem(title: "New Masked Email", action: #selector(newMaskedEmail), keyEquivalent: "")
        newItem.target = self
        menu.addItem(newItem)

        labeledItem = NSMenuItem(title: "New with Label…", action: #selector(newWithLabel), keyEquivalent: "")
        labeledItem.target = self
        menu.addItem(labeledItem)

        recentsItem = NSMenuItem(title: "Recent Addresses", action: nil, keyEquivalent: "")
        recentsItem.submenu = NSMenu()
        menu.addItem(recentsItem)
        rebuildRecentsMenu()

        menu.addItem(.separator())

        let tokenItem = NSMenuItem(title: "Set API Token…", action: #selector(setToken), keyEquivalent: "")
        tokenItem.target = self
        menu.addItem(tokenItem)

        loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLoginItem), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)
        refreshLoginItemState()

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.target = NSApp
        menu.addItem(quitItem)

        menu.delegate = self
        statusItem.menu = menu
        updateEnabledState()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshLoginItemState()
    }

    // MARK: Actions

    @objc private func newMaskedEmail() {
        startCreate(label: "")
    }

    @objc private func newWithLabel() {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "New Masked Email"
        alert.informativeText = "Enter a website (example.com) or a note (“Newsletter for mum”)."
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.placeholderString = "example.com"
        field.font = .systemFont(ofSize: 13)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let label = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        startCreate(label: label)
    }

    @objc private func setToken() {
        _ = promptForToken()
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                if service.status != .requiresApproval { try service.register() }
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            showFailure("Couldn’t change “Open at Login”", detail: error.localizedDescription)
        }
        refreshLoginItemState()
    }

    @objc private func copyRecent(_ sender: NSMenuItem) {
        guard let address = sender.representedObject as? String else { return }
        copyToPasteboard(address)
        flashStatus("checkmark.circle.fill")
    }

    // MARK: Creating

    private func startCreate(label: String) {
        guard !isCreating else { return }

        var token = KeychainStore.token()
        if token == nil {
            guard promptForToken() else { return }
            token = KeychainStore.token()
        }
        guard let token, !token.isEmpty else { return }

        isCreating = true
        updateEnabledState()
        setStatusImage("ellipsis.circle", description: "Creating masked address…")

        let (forDomain, description) = maskedEmailLabel(label)
        let client = FastmailClient(token: token)

        Task {
            do {
                let email = try await client.create(forDomain: forDomain, description: description)
                finishSuccess(email, label: description)
            } catch {
                finishFailure(error)
            }
        }
    }

    private func finishSuccess(_ email: String, label: String) {
        copyToPasteboard(email)
        addRecent(email, label: label)
        isCreating = false
        updateEnabledState()
        flashStatus("checkmark.circle.fill")
        statusItem.button?.toolTip = "Copied \(email)"
    }

    private func finishFailure(_ error: Error) {
        isCreating = false
        updateEnabledState()
        restoreStatusImage()
        statusItem.button?.toolTip = "Masked Email"

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn’t create a masked address"
        alert.informativeText = error.localizedDescription
        if error.localizedDescription.contains("rejected the API token") {
            alert.addButton(withTitle: "Set API Token…")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                _ = promptForToken()
            }
        } else {
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    private func copyToPasteboard(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }

    // MARK: Token prompt

    @discardableResult
    private func promptForToken() -> Bool {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "Fastmail API Token"
        alert.informativeText = """
            Create a token at app.fastmail.com/settings/security/tokens with the \
            Masked Email scope, then paste it here. It is stored in your Keychain.
            """
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Open Fastmail")

        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.placeholderString = "Paste your API token"
        field.font = .systemFont(ofSize: 13)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        var response = alert.runModal()
        while response == .alertThirdButtonReturn {
            if let url = URL(string: "https://app.fastmail.com/settings/security/tokens") {
                NSWorkspace.shared.open(url)
            }
            response = alert.runModal()
        }
        guard response == .alertFirstButtonReturn else { return false }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }

        guard KeychainStore.save(value) else {
            showFailure("Couldn’t save the token", detail: "The Keychain refused to store the API token.")
            return false
        }
        statusItem.button?.toolTip = "Masked Email"
        return true
    }

    // MARK: Menu state

    private func updateEnabledState() {
        newItem?.isEnabled = !isCreating
        labeledItem?.isEnabled = !isCreating
        recentsItem?.isEnabled = !isCreating && !recents().isEmpty
    }

    private func rebuildRecentsMenu() {
        let menu = NSMenu()
        let addresses = recents()
        if addresses.isEmpty {
            let empty = NSMenuItem(title: "No addresses yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for address in addresses {
                let label = labels()[address] ?? ""
                let title = label.isEmpty ? address : "\(address)  (\(label))"
                let item = NSMenuItem(title: title, action: #selector(copyRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = address
                item.toolTip = "Copy \(address)"
                menu.addItem(item)
            }
        }
        recentsItem?.submenu = menu
        updateEnabledState()
    }

    private func recents() -> [String] {
        UserDefaults.standard.stringArray(forKey: recentsKey) ?? []
    }

    private func labels() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: labelsKey) as? [String: String] ?? [:]
    }

    private func addRecent(_ email: String, label: String) {
        var list = recents().filter { $0 != email }
        list.insert(email, at: 0)
        list = Array(list.prefix(maxRecents))
        var names = labels()
        names[email] = label
        UserDefaults.standard.set(names.filter { list.contains($0.key) }, forKey: labelsKey)
        UserDefaults.standard.set(list, forKey: recentsKey)
        rebuildRecentsMenu()
    }

    private func refreshLoginItemState() {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    // MARK: Status icon

    private func setStatusImage(_ symbol: String, description: String) {
        statusResetTask?.cancel()
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
        image?.isTemplate = true
        statusItem?.button?.image = image
        statusItem?.button?.toolTip = description
    }

    private func restoreStatusImage() {
        setStatusImage("theatermasks", description: "Masked Email")
        // Prefer the bundled mask; the symbol above covers a missing file.
        guard let url = Bundle.main.url(forResource: "venetian-mask", withExtension: "svg"),
              let mask = NSImage(contentsOf: url) else { return }
        mask.size = NSSize(width: 20, height: 20)
        mask.isTemplate = true
        mask.accessibilityDescription = "Masked Email"
        statusItem?.button?.image = mask
    }

    private func flashStatus(_ symbol: String) {
        setStatusImage(symbol, description: "Copied to clipboard")
        statusResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.restoreStatusImage()
        }
    }

    private func showFailure(_ title: String, detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

// MARK: - Entry point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
