enum ShortcutStylePreference: CaseIterable, SymbolChoicePreference {
    case focusOnRelease
    case doNothingOnRelease

    var localizedString: LocalizedString {
        switch self {
            case .focusOnRelease: return NSLocalizedString("Focus", comment: "")
            case .doNothingOnRelease: return NSLocalizedString("Hold", comment: "")
        }
    }

    var symbol: Symbols {
        switch self {
            case .focusOnRelease: return .cursorarrowRays
            case .doNothingOnRelease: return .pauseRectangle
        }
    }
}

enum ShowHowPreference: CaseIterable, ChoicePreference {
    case show
    case hide
    case showAtTheEnd

    var localizedString: LocalizedString {
        switch self {
            case .show: return NSLocalizedString("Show", comment: "")
            case .showAtTheEnd: return NSLocalizedString("Show at the end", comment: "")
            case .hide: return NSLocalizedString("Hide", comment: "")
        }
    }
}

/// Stored under `switcherOrder`; `Preferences.migrateWindowOrder` reads the old `windowOrder` key.
enum WindowOrderPreference: CaseIterable, ChoicePreference {
    case space
    case alphabetical

    var localizedString: LocalizedString {
        switch self {
            case .space: return NSLocalizedString("Space order", comment: "")
            case .alphabetical: return NSLocalizedString("Alphabetical order", comment: "")
        }
    }
}

enum AppsToShowPreference: CaseIterable, ChoicePreference {
    case all
    case active
    case nonActive

    var localizedString: LocalizedString {
        switch self {
            case .all: return NSLocalizedString("All apps", comment: "")
            case .active: return NSLocalizedString("Active app", comment: "")
            case .nonActive: return NSLocalizedString("Non-active apps", comment: "")
        }
    }
}

enum SpacesToShowPreference: CaseIterable, ChoicePreference {
    case all
    case visible
    case nonVisible

    var localizedString: LocalizedString {
        switch self {
            case .all: return NSLocalizedString("All Spaces", comment: "")
            case .visible: return NSLocalizedString("Visible Spaces", comment: "")
            case .nonVisible: return NSLocalizedString("Non-visible Spaces", comment: "")
        }
    }
}

enum AppWindowsPanelSpaces: CaseIterable, ChoicePreference {
    case allSpaces
    case currentSpace

    var localizedString: LocalizedString {
        switch self {
            case .allSpaces: return NSLocalizedString("All Spaces", comment: "")
            case .currentSpace: return NSLocalizedString("Current Space only", comment: "")
        }
    }
}

enum ScreensToShowPreference: CaseIterable, ChoicePreference {
    case all
    case showingAltTab

    var localizedString: LocalizedString {
        switch self {
            case .all: return NSLocalizedString("All screens", comment: "")
            case .showingAltTab: return NSLocalizedString("Current screen only", comment: "")
        }
    }
}

enum ShowOnScreenPreference: CaseIterable, ChoicePreference {
    case active
    case includingMouse
    case includingMenubar

    var localizedString: LocalizedString {
        switch self {
            case .active: return NSLocalizedString("Active screen", comment: "")
            case .includingMouse: return NSLocalizedString("Screen including mouse", comment: "")
            case .includingMenubar: return NSLocalizedString("Screen including menu bar", comment: "")
        }
    }
}

enum ShowTitlesPreference: CaseIterable, ChoicePreference {
    case windowTitle
    case appName
    case appNameAndWindowTitle
    case noTitle

    var localizedString: LocalizedString {
        switch self {
            case .windowTitle: return NSLocalizedString("Window title", comment: "")
            case .appName: return NSLocalizedString("App name", comment: "")
            case .appNameAndWindowTitle: return NSLocalizedString("App name - window title", comment: "")
            case .noTitle: return NSLocalizedString("None", comment: "")
        }
    }
}

enum AppearanceSizePreference: CaseIterable, SymbolChoicePreference {
    case small
    case medium
    case large

    var localizedString: LocalizedString {
        switch self {
            case .small: return NSLocalizedString("Small", comment: "")
            case .medium: return NSLocalizedString("Medium", comment: "")
            case .large: return NSLocalizedString("Large", comment: "")
        }
    }

    var symbol: Symbols {
        switch self {
            case .small: return .moonphaseWaningGibbousInverse
            case .medium: return .moonphaseLastQuarterInverse
            case .large: return .moonphaseWaningCrescentInverse
        }
    }
}

extension ExceptionHidePreference: ChoicePreference {
    var localizedString: LocalizedString {
        switch self {
            case .none: return NSLocalizedString("Don't hide", comment: "")
            case .always: return NSLocalizedString("Always", comment: "")
            case .whenNoOpenWindow: return NSLocalizedString("When no open window", comment: "")
        }
    }
}

extension ExceptionIgnorePreference: ChoicePreference {
    var localizedString: LocalizedString {
        switch self {
            case .none: return NSLocalizedString("Never", comment: "")
            case .always: return NSLocalizedString("Always", comment: "")
            case .whenFullscreen: return NSLocalizedString("When fullscreen", comment: "")
        }
    }
}

/// A preference with a fixed set of choices, stored as the index of the chosen case (`indexAsString`): reordering
/// the cases changes what saved values mean, so new cases go at the end. The exception enums are stored by raw value
/// instead, inside the exceptions JSON.
protocol ChoicePreference {
    var localizedString: LocalizedString { get }
}

/// SF Symbol names, drawn with `NSImage.fromSymbol`.
enum Symbols: String {
    case plus = "plus"
    case minus = "minus"
    case cursorarrowRays = "cursorarrow.rays"
    case pauseRectangle = "pause.rectangle"
    case moonphaseWaningGibbousInverse = "moonphase.waning.gibbous.inverse"
    case moonphaseLastQuarterInverse = "moonphase.last.quarter.inverse"
    case moonphaseWaningCrescentInverse = "moonphase.waning.crescent.inverse"
}

protocol SymbolChoicePreference: ChoicePreference {
    var symbol: Symbols { get }
}

typealias LocalizedString = String
