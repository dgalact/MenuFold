import Foundation

/// Язык интерфейса: системный (русский, если система на русском, иначе английский)
/// или выбранный вручную в меню.
enum AppLanguage: String, CaseIterable {
    case system
    case english = "en"
    case russian = "ru"

    static let defaultsKey = "language"

    static var current: AppLanguage {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(AppLanguage.init) ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }

    var resolvedCode: String {
        switch self {
        case .english, .russian:
            return rawValue
        case .system:
            // Первый поддерживаемый язык из списка системы, иначе английский.
            for identifier in Locale.preferredLanguages {
                switch Locale.Language(identifier: identifier).languageCode?.identifier {
                case "ru": return "ru"
                case "en": return "en"
                default: continue
                }
            }
            return "en"
        }
    }

    /// Название пункта в меню выбора языка.
    var menuTitle: String {
        switch self {
        case .system: return L10n.string("lang_system")
        case .english: return "English"
        case .russian: return "Русский"
        }
    }
}

enum L10n {
    static func string(_ key: String) -> String {
        guard let entry = table[key] else { return key }
        return entry[AppLanguage.current.resolvedCode] ?? entry["en"] ?? key
    }

    private static let table: [String: [String: String]] = [
        "tooltip_toggle": [
            "en": "MenuFold: click to hide/show icons, right-click for menu",
            "ru": "MenuFold: щелчок — скрыть/показать значки, правый щелчок — меню",
        ],
        "tooltip_separator": [
            "en": "MenuFold: icons to the left of this divider are hidden (Cmd-drag to arrange)",
            "ru": "MenuFold: значки левее этой черты прячутся (перетаскивание с Cmd)",
        ],
        "show_icons": ["en": "Show Icons", "ru": "Показать значки"],
        "hide_icons": ["en": "Hide Icons", "ru": "Скрыть значки"],
        "auto_hide": ["en": "Auto-Hide", "ru": "Автоскрытие"],
        "auto_hide_off": ["en": "Off", "ru": "Выключено"],
        "auto_hide_5": ["en": "5 seconds", "ru": "5 секунд"],
        "auto_hide_10": ["en": "10 seconds", "ru": "10 секунд"],
        "auto_hide_30": ["en": "30 seconds", "ru": "30 секунд"],
        "auto_hide_60": ["en": "1 minute", "ru": "1 минута"],
        "launch_at_login": ["en": "Launch at Login", "ru": "Запускать при входе"],
        "language": ["en": "Language", "ru": "Язык"],
        "lang_system": ["en": "System Default", "ru": "Как в системе"],
        "help": ["en": "How to Use…", "ru": "Как пользоваться…"],
        "quit": ["en": "Quit MenuFold", "ru": "Выйти из MenuFold"],
        "ok": ["en": "Got It", "ru": "Понятно"],
        "login_error_title": [
            "en": "Could not change launch at login",
            "ru": "Не удалось изменить автозапуск",
        ],
        "help_text": [
            "en": """
            MenuFold added an arrow and a thin divider to its left in the menu bar.

            1. Hold Cmd and drag the icons you want to hide to the left of the divider. \
            Keep the icons that should always stay visible to the right of it.
            2. Click the arrow to hide or show the icons. Clicking the divider also hides them.
            3. Right-click the arrow for the menu: auto-hide, launch at login, language, quit.

            The divider must stay to the left of the arrow, otherwise hiding is disabled. \
            Control Center items (clock, battery, Wi-Fi) cannot be hidden this way. \
            Quitting MenuFold brings all icons back.
            """,
            "ru": """
            В строке меню появились стрелка и тонкая черта левее неё.

            1. Зажми Cmd и перетащи значки, которые нужно прятать, левее черты. \
            Значки, которые должны быть видны всегда, оставь правее черты.
            2. Щелчок по стрелке прячет и показывает значки. Щелчок по черте тоже прячет.
            3. Правый щелчок по стрелке — меню: автоскрытие, автозапуск, язык, выход.

            Черта должна стоять левее стрелки, иначе скрытие не включится. \
            Значки Пункта управления (часы, батарея, Wi-Fi) этим способом не прячутся. \
            При выходе из MenuFold все значки возвращаются.
            """,
        ],
        "tooltip_extra_separator": [
            "en": "MenuFold: second divider for wide screens. Cmd-drag it right next to the left of the first divider",
            "ru": "MenuFold: вторая черта для широкого экрана. Перетащи её с Cmd вплотную левее первой черты",
        ],
        "extra_separator_title": [
            "en": "Place the second divider",
            "ru": "Поставь вторую черту",
        ],
        "extra_separator_text": [
            "en": "This screen is too wide for one divider to push the icons off. MenuFold added a second divider. Hold Cmd and drag it right next to the left of the first divider (to the right of the icons you hide). Until then only part of the icons is hidden.",
            "ru": "Экран слишком широкий: одной черты не хватает, чтобы вытолкнуть значки. MenuFold добавил вторую черту. Зажми Cmd и перетащи её вплотную левее первой черты (правее значков, которые прячешь). Пока она не на месте, значки прячутся не полностью.",
        ],
        "wrong_order_title": [
            "en": "The divider is to the right of the arrow",
            "ru": "Черта стоит правее стрелки",
        ],
        "wrong_order_text": [
            "en": "Hold Cmd and drag the MenuFold divider to the left of the arrow, then try again. Otherwise the arrow would be pushed off the screen together with the icons.",
            "ru": "Зажми Cmd и перетащи черту MenuFold левее стрелки, затем повтори. Иначе стрелка уйдёт за край экрана вместе со значками.",
        ],
    ]
}
