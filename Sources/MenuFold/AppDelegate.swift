import AppKit
import ServiceManagement
import os

private let log = Logger(subsystem: "org.menufold.mac", category: "bar")

/// Скрытие значков строки меню приёмом Hidden Bar.
///
/// В строке меню два своих элемента: стрелка (переключатель) и разделитель левее неё.
/// Значки, которые пользователь перетащил с Cmd левее разделителя, прячутся, когда
/// разделитель растягивается на большую ширину и выталкивает их за край экрана.
/// Чужие значки программа не трогает, поэтому разрешения не нужны.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Keys {
        static let autoHideSeconds = "autoHideSeconds"
        static let didShowIntro = "didShowIntro"
    }

    /// macOS 27 выкидывает из раскладки элемент длиной от половины ширины экрана
    /// (раньше система просто обрезала длину), поэтому берём 45% самого узкого экрана.
    private static var collapsedLength: CGFloat {
        let narrowest = NSScreen.screens.map(\.frame.width).min() ?? 1440
        return (narrowest * 0.45).rounded(.down)
    }
    private static let expandedLength: CGFloat = 14
    private static let autoHideChoices: [(titleKey: String, seconds: Int)] = [
        ("auto_hide_off", 0), ("auto_hide_5", 5), ("auto_hide_10", 10), ("auto_hide_30", 30), ("auto_hide_60", 60),
    ]

    private var toggleItem: NSStatusItem!
    private var separatorItem: NSStatusItem!
    private var isCollapsed = false
    private var autoHideTask: Task<Void, Never>?
    private var menuIsOpen = false

    private var autoHideSeconds: Int {
        get { UserDefaults.standard.object(forKey: Keys.autoHideSeconds) as? Int ?? 10 }
        set { UserDefaults.standard.set(newValue, forKey: Keys.autoHideSeconds) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Порядок важен: элемент, созданный позже, встаёт левее. Разделитель — левее стрелки.
        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        toggleItem.autosaveName = "MenuFoldToggle"
        toggleItem.behavior = []
        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(toggleClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        separatorItem = NSStatusBar.system.statusItem(withLength: Self.expandedLength)
        separatorItem.autosaveName = "MenuFoldSeparator"
        separatorItem.behavior = []
        if let button = separatorItem.button {
            button.image = Self.separatorImage()
            button.target = self
            button.action = #selector(separatorClicked(_:))
        }

        updateToggleImage()
        updateToolTips()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isCollapsed else { return }
                self.separatorItem.length = Self.collapsedLength
            }
        }

        if !UserDefaults.standard.bool(forKey: Keys.didShowIntro) {
            UserDefaults.standard.set(true, forKey: Keys.didShowIntro)
            showHelp()
        } else {
            // Даём строке меню разложить элементы, затем прячем значки.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(800))
                self.collapse(userInitiated: false)
            }
        }
    }

    /// Повторный запуск MenuFold (из Spotlight или Finder) показывает значки —
    /// запасной путь, если стрелка вдруг ушла за край экрана.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        expand()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        // При выходе возвращаем значки на место.
        separatorItem?.length = Self.expandedLength
    }

    // MARK: - Скрытие и показ

    @objc private func toggleClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
            || event?.modifierFlags.contains(.option) == true
        if wantsMenu {
            showMenu()
        } else if isCollapsed {
            expand()
        } else {
            collapse(userInitiated: true)
        }
    }

    @objc private func separatorClicked(_ sender: NSStatusBarButton) {
        collapse(userInitiated: true)
    }

    private func expand() {
        guard isCollapsed else { return }
        isCollapsed = false
        separatorItem.length = Self.expandedLength
        separatorItem.button?.image = Self.separatorImage()
        updateToggleImage()
        scheduleAutoHide()
    }

    private func collapse(userInitiated: Bool) {
        guard !isCollapsed else { return }
        guard separatorIsLeftOfToggle() else {
            if userInitiated { showWrongOrderAlert() }
            return
        }
        autoHideTask?.cancel()
        autoHideTask = nil
        isCollapsed = true
        separatorItem.button?.image = nil
        separatorItem.length = Self.collapsedLength
        updateToggleImage()
    }

    /// Если разделитель оказался правее стрелки, растягивать его нельзя:
    /// он вытолкнет за экран саму стрелку, и вернуть значки будет нечем.
    ///
    /// Сначала смотрим позиции, которые macOS сохраняет после перетаскивания с Cmd
    /// (расстояние от правого края: больше — значит левее). Если их нет, сравниваем
    /// окна кнопок, но в macOS 27 они бывают условными и накладываются — тогда
    /// считаем порядок исходным (разделитель создаётся левее стрелки).
    private func separatorIsLeftOfToggle() -> Bool {
        let defaults = UserDefaults.standard
        let prefix = "NSStatusItem Preferred Position "
        if let separatorPos = defaults.object(forKey: prefix + "MenuFoldSeparator") as? Double,
           let togglePos = defaults.object(forKey: prefix + "MenuFoldToggle") as? Double {
            log.debug("saved positions: separator=\(separatorPos) toggle=\(togglePos)")
            return separatorPos > togglePos
        }
        guard
            let separatorFrame = separatorItem.button?.window?.frame,
            let toggleFrame = toggleItem.button?.window?.frame,
            !separatorFrame.intersects(toggleFrame)
        else {
            log.debug("order unknown, assuming default")
            return true
        }
        log.debug("separator=\(NSStringFromRect(separatorFrame), privacy: .public) toggle=\(NSStringFromRect(toggleFrame), privacy: .public)")
        return separatorFrame.maxX <= toggleFrame.minX + 1
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        let seconds = autoHideSeconds
        guard seconds > 0 else { autoHideTask = nil; return }
        autoHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            if self.menuIsOpen || NSEvent.modifierFlags.contains(.command) {
                // Пользователь в меню или перетаскивает значки — подождать ещё.
                self.scheduleAutoHide()
            } else {
                self.collapse(userInitiated: false)
            }
        }
    }

    private func updateToggleImage() {
        let name = isCollapsed ? "chevron.left" : "chevron.right"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: L10n.string(isCollapsed ? "show_icons" : "hide_icons"))
        image?.isTemplate = true
        toggleItem.button?.image = image
    }

    private func updateToolTips() {
        toggleItem.button?.toolTip = L10n.string("tooltip_toggle")
        separatorItem.button?.toolTip = L10n.string("tooltip_separator")
    }

    private static func separatorImage() -> NSImage {
        let size = NSSize(width: 4, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 2, height: rect.height - 2), xRadius: 1, yRadius: 1).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: - Меню

    private func showMenu() {
        let menu = NSMenu()
        menu.delegate = self

        let toggleTitle = L10n.string(isCollapsed ? "show_icons" : "hide_icons")
        menu.addItem(withTitle: toggleTitle, action: #selector(menuToggle), keyEquivalent: "").target = self
        menu.addItem(.separator())

        let autoHide = NSMenuItem(title: L10n.string("auto_hide"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for choice in Self.autoHideChoices {
            let item = NSMenuItem(title: L10n.string(choice.titleKey), action: #selector(setAutoHide(_:)), keyEquivalent: "")
            item.target = self
            item.tag = choice.seconds
            item.state = choice.seconds == autoHideSeconds ? .on : .off
            submenu.addItem(item)
        }
        autoHide.submenu = submenu
        menu.addItem(autoHide)

        let login = NSMenuItem(title: L10n.string("launch_at_login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        let language = NSMenuItem(title: L10n.string("language"), action: nil, keyEquivalent: "")
        let languageMenu = NSMenu()
        for lang in AppLanguage.allCases {
            let item = NSMenuItem(title: lang.menuTitle, action: #selector(setLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = lang.rawValue
            item.state = lang == AppLanguage.current ? .on : .off
            languageMenu.addItem(item)
        }
        language.submenu = languageMenu
        menu.addItem(language)

        menu.addItem(withTitle: L10n.string("help"), action: #selector(menuHelp), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L10n.string("quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        toggleItem.menu = menu
        toggleItem.button?.performClick(nil)
        toggleItem.menu = nil
    }

    func menuWillOpen(_ menu: NSMenu) { menuIsOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuIsOpen = false }

    @objc private func menuToggle() {
        isCollapsed ? expand() : collapse(userInitiated: true)
    }

    @objc private func setAutoHide(_ sender: NSMenuItem) {
        autoHideSeconds = sender.tag
        if !isCollapsed { scheduleAutoHide() }
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let lang = AppLanguage(rawValue: raw) else { return }
        AppLanguage.current = lang
        updateToolTips()
        updateToggleImage()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showAlert(title: L10n.string("login_error_title"), text: error.localizedDescription)
        }
    }

    @objc private func menuHelp() { showHelp() }

    // MARK: - Окна

    private func showHelp() {
        if isCollapsed { expand() }
        autoHideTask?.cancel()
        showAlert(
            title: "MenuFold",
            text: L10n.string("help_text")
        )
        scheduleAutoHide()
    }

    private func showWrongOrderAlert() {
        showAlert(
            title: L10n.string("wrong_order_title"),
            text: L10n.string("wrong_order_text")
        )
    }

    private func showAlert(title: String, text: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: L10n.string("ok"))
        alert.runModal()
    }
}
