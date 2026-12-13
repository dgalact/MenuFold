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
    /// nil, если экранов сейчас нет (сон, закрытая крышка) — тогда длину не трогаем.
    private static var collapsedLength: CGFloat? {
        guard let narrowest = NSScreen.screens.map(\.frame.width).filter({ $0 > 0 }).min() else { return nil }
        return (narrowest * 0.45).rounded(.down)
    }

    /// На экране шире этого одной черты длиной меньше половины экрана не хватает:
    /// при коротком меню программы значки просто сдвигаются влево. Нужна вторая черта.
    private static let wideScreenWidth: CGFloat = 2000

    private static var needsExtraSeparator: Bool {
        (NSScreen.screens.map(\.frame.width).max() ?? 0) >= wideScreenWidth
    }

    private enum ItemOrder {
        case separatorLeft
        case separatorRight
        /// Окна элементов ещё не разложены (накладываются) или недоступны.
        case unknown
    }
    private static let expandedLength: CGFloat = 14
    private static let autoHideChoices: [(titleKey: String, seconds: Int)] = [
        ("auto_hide_off", 0), ("auto_hide_5", 5), ("auto_hide_10", 10), ("auto_hide_30", 30), ("auto_hide_60", 60),
    ]

    private var toggleItem: NSStatusItem!
    private var separatorItem: NSStatusItem!
    /// Вторая черта для широких экранов. Новый элемент macOS ставит у левого края,
    /// поэтому на место её один раз перетаскивает пользователь.
    private var extraSeparatorItem: NSStatusItem?
    /// Вторая черта, если она сейчас нужна (показана).
    private var activeExtraSeparator: NSStatusItem? {
        extraSeparatorItem?.isVisible == true ? extraSeparatorItem : nil
    }
    private var isCollapsed = false
    private var autoHideTask: Task<Void, Never>?
    private var menuIsOpen = false
    private var isShowingAlert = false

    private var autoHideSeconds: Int {
        get { UserDefaults.standard.object(forKey: Keys.autoHideSeconds) as? Int ?? 10 }
        set { UserDefaults.standard.set(newValue, forKey: Keys.autoHideSeconds) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Вторая копия (например, из build/) мешала бы первой: общие настройки и позиции.
        if let bundleID = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
               .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            log.notice("another MenuFold is already running, quitting")
            NSApp.terminate(nil)
            return
        }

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

        updateExtraSeparator()
        updateToggleImage()
        updateToolTips()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isCollapsed {
                    // Набор экранов сменился: проще показать значки и спрятать заново.
                    self.expand()
                }
                self.updateExtraSeparator()
            }
        }

        if !UserDefaults.standard.bool(forKey: Keys.didShowIntro) {
            UserDefaults.standard.set(true, forKey: Keys.didShowIntro)
            // Не блокируем запуск модальным окном.
            Task { @MainActor in self.showHelp() }
        } else {
            scheduleStartupCollapse()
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
        extraSeparatorItem?.length = Self.expandedLength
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
        extraSeparatorItem?.length = Self.expandedLength
        extraSeparatorItem?.button?.image = Self.separatorImage()
        updateToggleImage()
        scheduleAutoHide()
    }

    /// При запуске macOS 27 раскладывает элементы не сразу: до этого их окна накладываются
    /// и порядок не определить. Ждём реальных позиций (до 5 с) и только потом прячем.
    private func scheduleStartupCollapse() {
        autoHideTask?.cancel()
        autoHideTask = Task { @MainActor [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                if self.itemOrder() != .unknown { break }
            }
            guard let self, !Task.isCancelled else { return }
            if self.menuIsOpen || NSEvent.modifierFlags.contains(.command) {
                self.scheduleAutoHide()
            } else {
                self.collapse(userInitiated: false)
            }
        }
    }

    private func collapse(userInitiated: Bool) {
        guard !isCollapsed, let length = Self.collapsedLength else { return }
        switch itemOrder() {
        case .separatorLeft:
            break
        case .separatorRight:
            if userInitiated { showWrongOrderAlert() }
            return
        case .unknown:
            // Автоматически прятать вслепую нельзя: если черта правее стрелки,
            // стрелка уйдёт за край. По щелчку пользователя элементы уже разложены.
            guard userInitiated else {
                log.notice("item order unknown, automatic hide skipped")
                return
            }
        }
        autoHideTask?.cancel()
        autoHideTask = nil
        let extraPlaced = extraSeparatorIsPlaced()
        isCollapsed = true
        separatorItem.button?.image = nil
        separatorItem.length = length
        if let extra = activeExtraSeparator, extraPlaced {
            extra.button?.image = nil
            extra.length = length
        }
        updateToggleImage()
        if activeExtraSeparator != nil, !extraPlaced, userInitiated {
            showAlert(title: L10n.string("extra_separator_title"), text: L10n.string("extra_separator_text"))
        }
    }

    /// Создаёт или убирает вторую черту по ширине экранов. Убираем через isVisible,
    /// чтобы macOS запомнила место, куда её поставили.
    private func updateExtraSeparator() {
        if Self.needsExtraSeparator {
            if extraSeparatorItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: Self.expandedLength)
                item.autosaveName = "MenuFoldSeparator2"
                item.behavior = []
                if let button = item.button {
                    button.image = Self.separatorImage()
                    button.target = self
                    button.action = #selector(separatorClicked(_:))
                    button.toolTip = L10n.string("tooltip_extra_separator")
                }
                extraSeparatorItem = item
            }
            extraSeparatorItem?.isVisible = true
        } else {
            extraSeparatorItem?.length = Self.expandedLength
            extraSeparatorItem?.isVisible = false
        }
    }

    /// Вторая черта стоит вплотную левее первой. Иначе растягивать её нельзя:
    /// справа от первой черты она сдвинула бы видимые значки, а у левого края
    /// просто ничего бы не дала.
    private func extraSeparatorIsPlaced() -> Bool {
        guard let extraFrame = activeExtraSeparator?.button?.window?.frame,
              let separatorFrame = separatorItem.button?.window?.frame,
              extraFrame.width > 0, separatorFrame.width > 0 else { return false }
        let gap = separatorFrame.minX - extraFrame.maxX
        log.debug("extra=\(NSStringFromRect(extraFrame), privacy: .public) separator=\(NSStringFromRect(separatorFrame), privacy: .public)")
        return gap >= -1 && gap <= 4
    }

    /// Если разделитель оказался правее стрелки, растягивать его нельзя:
    /// он вытолкнет за экран саму стрелку, и вернуть значки будет нечем.
    ///
    /// Главный источник — реальные окна кнопок. В macOS 27 сразу после запуска
    /// они условные и накладываются; тогда пробуем позиции, которые macOS
    /// сохраняет после перетаскивания с Cmd (больше — значит левее), и только
    /// если сохранены обе.
    private func itemOrder() -> ItemOrder {
        if let separatorFrame = separatorItem.button?.window?.frame,
           let toggleFrame = toggleItem.button?.window?.frame,
           separatorFrame.width > 0, toggleFrame.width > 0,
           !separatorFrame.intersects(toggleFrame) {
            log.debug("separator=\(NSStringFromRect(separatorFrame), privacy: .public) toggle=\(NSStringFromRect(toggleFrame), privacy: .public)")
            return separatorFrame.maxX <= toggleFrame.minX + 1 ? .separatorLeft : .separatorRight
        }
        let defaults = UserDefaults.standard
        let prefix = "NSStatusItem Preferred Position "
        if let separatorPos = defaults.object(forKey: prefix + "MenuFoldSeparator") as? Double,
           let togglePos = defaults.object(forKey: prefix + "MenuFoldToggle") as? Double {
            log.debug("saved positions: separator=\(separatorPos) toggle=\(togglePos)")
            return separatorPos > togglePos ? .separatorLeft : .separatorRight
        }
        return .unknown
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
        extraSeparatorItem?.button?.toolTip = L10n.string("tooltip_extra_separator")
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
        switch SMAppService.mainApp.status {
        case .enabled: login.state = .on
        case .requiresApproval: login.state = .mixed
        default: login.state = .off
        }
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
    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
        toggleItem.menu = nil
    }

    // Действия меню выполняются внутри performClick; всё, что может показать окно,
    // откладываем, чтобы меню успело отвязаться от стрелки.
    @objc private func menuToggle() {
        Task { @MainActor in
            self.isCollapsed ? self.expand() : self.collapse(userInitiated: true)
        }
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
        Task { @MainActor in
            let service = SMAppService.mainApp
            do {
                switch service.status {
                case .enabled:
                    try service.unregister()
                case .requiresApproval:
                    // Автозапуск ждёт подтверждения в Системных настройках → Объекты входа.
                    SMAppService.openSystemSettingsLoginItems()
                default:
                    try service.register()
                    if service.status == .requiresApproval {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
            } catch {
                self.showAlert(title: L10n.string("login_error_title"), text: error.localizedDescription)
            }
        }
    }

    @objc private func menuHelp() {
        Task { @MainActor in self.showHelp() }
    }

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
        guard !isShowingAlert else { return }
        isShowingAlert = true
        defer { isShowingAlert = false }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: L10n.string("ok"))
        alert.runModal()
    }
}
