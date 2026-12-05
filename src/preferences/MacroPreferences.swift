enum ShortcutStylePreference: CaseIterable, SfSymbolMacroPreference {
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

enum ShowHowPreference: CaseIterable, MacroPreference {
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

enum WindowOrderPreference: CaseIterable, MacroPreference {
    case recentlyFocused
    case recentlyCreated
    case alphabetical
    case space

    var localizedString: LocalizedString {
        switch self {
            case .recentlyFocused: return NSLocalizedString("Recently Focused First", comment: "")
            case .recentlyCreated: return NSLocalizedString("Recently Created First", comment: "")
            case .alphabetical: return NSLocalizedString("Alphabetical Order", comment: "")
            case .space: return NSLocalizedString("Space Order", comment: "")
        }
    }
}

enum AppsToShowPreference: CaseIterable, MacroPreference {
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

enum SpacesToShowPreference: CaseIterable, MacroPreference {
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

enum AppWindowsPanelSpaces: CaseIterable, MacroPreference {
    case allSpaces
    case currentSpace

    var localizedString: LocalizedString {
        switch self {
            case .allSpaces: return NSLocalizedString("All Spaces", comment: "")
            case .currentSpace: return NSLocalizedString("Current Space only", comment: "")
        }
    }
}

enum ScreensToShowPreference: CaseIterable, MacroPreference {
    case all
    case showingAltTab

    var localizedString: LocalizedString {
        switch self {
            case .all: return NSLocalizedString("All screens", comment: "")
            case .showingAltTab: return NSLocalizedString("Current screen only", comment: "")
        }
    }
}

enum ShowOnScreenPreference: CaseIterable, MacroPreference {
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

/// Stored under the `showTabsAsWindows` key.
enum GroupTabsPreference: CaseIterable, MacroPreference {
    case singleWindow
    case separateWindows

    var localizedString: LocalizedString {
        switch self {
            case .singleWindow: return NSLocalizedString("Show single window for all tabs", comment: "")
            case .separateWindows: return NSLocalizedString("Show separate window for each tab", comment: "")
        }
    }
}

enum ShowTitlesPreference: CaseIterable, MacroPreference {
    case windowTitle
    case appName
    case appNameAndWindowTitle
    case noTitle

    var localizedString: LocalizedString {
        switch self {
            case .windowTitle: return NSLocalizedString("Window Title", comment: "")
            case .appName: return NSLocalizedString("Application Name", comment: "")
            case .appNameAndWindowTitle: return NSLocalizedString("Application Name - Window Title", comment: "")
            case .noTitle: return NSLocalizedString("None", comment: "")
        }
    }
}

enum AppearanceSizePreference: CaseIterable, SfSymbolMacroPreference {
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

/// Stored by raw value in the exceptions JSON, so the raw values must not change.
enum ExceptionHidePreference: String, CaseIterable, MacroPreference, Codable {
    case none = "0"
    case always = "1"
    case whenNoOpenWindow = "2"
    case windowTitleContains = "3"

    var localizedString: LocalizedString {
        switch self {
            case .none: return NSLocalizedString("Don't hide", comment: "")
            case .always: return NSLocalizedString("Always", comment: "")
            case .whenNoOpenWindow: return NSLocalizedString("When no open window", comment: "")
            case .windowTitleContains: return NSLocalizedString("Window title contains", comment: "")
        }
    }
}

/// Stored by raw value in the exceptions JSON, so the raw values must not change.
enum ExceptionIgnorePreference: String, CaseIterable, MacroPreference, Codable {
    case none = "0"
    case always = "1"
    case whenFullscreen = "2"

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
protocol MacroPreference {
    var localizedString: LocalizedString { get }
}

/// SF Symbol names, drawn with `NSImage.fromSymbol`.
enum Symbols: String {
    case plus = "plus"
    case minus = "minus"
    case minusCircleFill = "minus.circle.fill"
    case cursorarrowRays = "cursorarrow.rays"
    case pauseRectangle = "pause.rectangle"
    case moonphaseWaningGibbousInverse = "moonphase.waning.gibbous.inverse"
    case moonphaseLastQuarterInverse = "moonphase.last.quarter.inverse"
    case moonphaseWaningCrescentInverse = "moonphase.waning.crescent.inverse"
}

protocol SfSymbolMacroPreference: MacroPreference {
    var symbol: Symbols { get }
}

typealias LocalizedString = String
