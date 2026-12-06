import Cocoa

/// WindowServer-owned facts about one painted surface. A surface is not necessarily something the switcher
/// should offer: sheets, children, panels and menus are surfaces too.
struct PhysicalSurface {
    let wid: CGWindowID
    let bounds: CGRect
    let level: CGWindowLevel
    let parentWid: CGWindowID
    let isVisible: Bool
    let isFullscreen: Bool

    init(wid: CGWindowID, bounds: CGRect, level: CGWindowLevel, parentWid: CGWindowID = 0,
         isVisible: Bool = true, isFullscreen: Bool = false) {
        self.wid = wid
        self.bounds = bounds
        self.level = level
        self.parentWid = parentWid
        self.isVisible = isVisible
        self.isFullscreen = isFullscreen
    }

    init(_ raw: WsRawWindow) {
        self.init(wid: raw.wid, bounds: raw.bounds,
            level: CGWindowLevel(raw.level), parentWid: raw.parentWid,
            isVisible: WsWindowState.isVisible(raw), isFullscreen: WsWindowState.isFullscreen(raw))
    }

    var isSubstantial: Bool {
        bounds.width >= WindowAdmissionResolver.minimumWidth &&
            bounds.height >= WindowAdmissionResolver.minimumHeight
    }

    /// Below the ordinary window level: the desktop's layer, where placement admits nothing
    /// (`WindowAdmissionResolver.admissiblePlacement`).
    var isInDesktopLayer: Bool { level < WindowAdmissionResolver.normalLevel }
}

/// Accessibility-owned meaning for a physical surface. Nil fields are evidence too: broken/custom toolkits
/// often expose a real AXWindow root while omitting the conventional subrole.
struct SemanticSurface: Equatable {
    let title: String?
    let subrole: String?
    let role: String?
    let isMain: Bool?
    var titleBarButtons: TitleBarButtons = .all

    var hasTitle: Bool { !(title ?? "").isEmpty }
    var isWindowRole: Bool { role == kAXWindowRole }
}

enum WindowAdmissionEvidence: Equatable {
    case discovery
    case attention
}

enum WindowAdmissionReason: String, Equatable {
    case invalidWindowId
    case attachedSurface
    case fullscreenChrome
    case exactAttention
    case awaitingAccessibility
    case conventionalWindow
    case mainWindow
    case customWindowRoot
    case auxiliarySurface
    case unplaceableSurface
    case untitledDialog
    case undersizedCustomSurface
    case nonWindowRole
    case unsupportedSemantics
}

/// The user-facing result is deliberately richer than a Boolean. A painted surface may itself be a switch
/// destination, represent another destination, need more evidence, or be known not to be one. The app acts
/// only on `isDestination` and `reason`: the other three cases all mean "not admitted" (and are re-decided on
/// the next semantic refresh), and `represent`'s `parentWid` is not consumed. They label the outcome for tests.
enum SwitchDestinationDecision: Equatable {
    case destination(WindowAdmissionReason)
    case represent(parentWid: CGWindowID, WindowAdmissionReason)
    case latent(WindowAdmissionReason)
    case reject(WindowAdmissionReason)

    var reason: WindowAdmissionReason {
        switch self {
        case let .destination(reason), let .represent(_, reason), let .latent(reason), let .reject(reason):
            return reason
        }
    }

    var isDestination: Bool {
        if case .destination = self { return true }
        return false
    }
}

/// Resolves physical, semantic and behavioral evidence into a switch destination. Rules run in a fixed order
/// rather than being scored: WindowServer parentage, then the vetoes (an auxiliary subrole, placement), then
/// exact attention, then AX conventions and size. Attention runs before discovery's placement check but
/// applies the same placement gate itself.
enum WindowAdmissionResolver {
    static let minimumWidth: CGFloat = 100
    static let minimumHeight: CGFloat = 50
    static let normalLevel: CGWindowLevel = 0

    /// Whether ordinary discovery should pay the AX acquisition cost. Level zero is a cheap positive hint,
    /// never a rejection: a substantial surface above it is inspected too, and exact attention bypasses this
    /// optimization entirely. The desktop's layer is skipped, since placement rejects it whatever AX says.
    static func shouldAcquireSemantics(_ physical: PhysicalSurface) -> Bool {
        physical.wid != 0 && physical.parentWid == 0 && !physical.isInDesktopLayer &&
            (physical.level == normalLevel || physical.isSubstantial)
    }

    static func resolve(_ physical: PhysicalSurface, _ semantic: SemanticSurface?,
                        evidence: WindowAdmissionEvidence = .discovery,
                        describedSiblings: [PhysicalSurface] = []) -> SwitchDestinationDecision {
        guard physical.wid != 0 else { return .reject(.invalidWindowId) }
        guard physical.parentWid == 0 else { return .represent(parentWid: physical.parentWid, .attachedSurface) }
        if let semantic, isAuxiliary(semantic.subrole) { return .reject(.auxiliarySurface) }
        if evidence == .attention { return attentionDecision(physical, semantic, describedSiblings) }
        guard let semantic else { return .latent(.awaitingAccessibility) }
        guard admissiblePlacement(physical, semantic) else { return .reject(.unplaceableSurface) }
        if semantic.isWindowRole && semantic.isMain == true { return .destination(.mainWindow) }
        if semantic.subrole == kAXStandardWindowSubrole { return .destination(.conventionalWindow) }
        if semantic.subrole == kAXDialogSubrole {
            return semantic.hasTitle ? .destination(.conventionalWindow) : .latent(.untitledDialog)
        }
        if semantic.isWindowRole && semantic.hasTitle && physical.isSubstantial {
            return .destination(.customWindowRoot)
        }
        guard semantic.isWindowRole else { return .reject(.nonWindowRole) }
        guard physical.isSubstantial else { return .latent(.undersizedCustomSurface) }
        return .latent(.unsupportedSemantics)
    }

    private static func isAuxiliary(_ subrole: String?) -> Bool {
        subrole == kAXFloatingWindowSubrole || subrole == kAXSystemDialogSubrole
    }

    /// **Above the ordinary window level, a subrole is not authority; `kAXMain` is.** A surface an app places
    /// over its own document windows is a HUD, a panel, an overlay or a presentation, and only the last of
    /// those is somewhere to switch to. AppKit reserves `kAXMain` for the one window an app would restore the
    /// user to, and it survives the app going to the background (measured across Chrome, TextEdit and
    /// ChatGPT, all reporting `AXMain` true for a background window), so it is a fact about the surface
    /// rather than about who is in front.
    ///
    /// The subrole cannot do this job. ChatGPT's dictation strip is a 720x84 bar at level 3 that Chromium
    /// describes as a titled `AXDialog`, and its floating sidebar as `AXStandardWindow`; the same two
    /// subroles name the ordinary windows of every AppKit app. Gating them by placement is what separates
    /// them, and it is why this is one rule over every subrole.
    ///
    /// Covering the screen is the other positive vouch: a fullscreen surface is where the user already is,
    /// whatever level the WindowServer parks it at.
    ///
    /// **Below the ordinary level, nothing vouches.** That is the desktop's layer: the wallpaper and the
    /// desktop icons. QSpace Pro 7.0.4 draws its own desktop there, a screen-sized `AXWindow` with subrole
    /// `AXUnknown` and no title at the desktop level, and once an icon on it is selected and no other
    /// QSpace window is open, AppKit makes it the app's main window: `AXMain` true (measured on macOS 27).
    /// A replacement desktop is not somewhere to switch to.
    private static func admissiblePlacement(_ physical: PhysicalSurface, _ semantic: SemanticSurface?) -> Bool {
        guard !physical.isInDesktopLayer else { return false }
        return physical.level == normalLevel || physical.isFullscreen || semantic?.isMain == true
    }

    /// **Exact attention fills a silence; it does not overrule an answer.** Every attention channel names a
    /// wid, which says where the user's attention went, never what the surface IS. The focus-based channels
    /// (the app's own focus notification and the activation read) read `kAXFocusedWindow`, and that attribute
    /// names floating panels and borderless HUDs where `kAXMain` names neither, measured across ~100 installed
    /// apps.
    ///
    /// Which is why `admissiblePlacement` binds here too, and it is the whole reason the gate holds. An app
    /// that key-focuses its own HUD reaches attention exactly as a real window does — ChatGPT's dictation
    /// strip takes focus the moment it appears — so a placement rule that discovery applied and attention did
    /// not would only delay the surface by one focus event.
    ///
    /// What attention does buy is the benefit of the doubt on meaning. A role that is not a window still
    /// refuses it: that is the flattest refusal accessibility can make, and a surface the app calls a group is
    /// not a switch destination however the focus got there. A role it FAILED to read is not that refusal — a
    /// nil role is the absence of an answer, and reading absence as a verdict is the mistake
    /// `WindowElementAcquisition` exists to prevent.
    ///
    /// Attention never refuses what discovery admits. Emacs 29.4 (emacsformacosx.com) reports its frames as
    /// role `AXTextField`, subrole `AXStandardWindow`, and discovery accepts them on the subrole
    /// (`testExactAttentionKeepsAStandardWindowWithATextFieldRole`).
    private static func attentionDecision(_ physical: PhysicalSurface, _ semantic: SemanticSurface?,
                                          _ describedSiblings: [PhysicalSurface]) -> SwitchDestinationDecision {
        guard admissiblePlacement(physical, semantic) else { return .reject(.unplaceableSurface) }
        if semantic == nil, let owner = fullscreenChromeOwner(physical, describedSiblings) {
            return .represent(parentWid: owner, .fullscreenChrome)
        }
        guard let semantic, semantic.role != nil, !semantic.isWindowRole else { return .destination(.exactAttention) }
        let discovery = resolve(physical, semantic)
        return discovery.isDestination ? discovery : .reject(.nonWindowRole)
    }

    /// **A fullscreen window's toolbar is a window of its own, and accessibility does not list it.** AppKit
    /// hosts the toolbar of a fullscreen window in a separate `NSToolbarFullScreenWindow` at the top of the
    /// screen, overlapping the content window, absent from `kAXWindows` (measured on Terminal and TextEdit).
    /// Chrome's fullscreen toolbar has the same shape: a level-0, parentless 2560x158 strip at y=0 over its
    /// 2560x1318 content window at y=122, which accessibility could not describe, and which attention named;
    /// `testExactAttentionTakesAnUndescribedFullscreenToolbarForItsWindow` pins it.
    ///
    /// It is recognized by where it sits: ordered in, overlapping a described fullscreen window of the same
    /// app that is on a Space a display is showing, as a strip across that window's full width whose top
    /// edge is within its own height of the window's top (Chrome's strip at y=0 over content at y=122; the QA
    /// rig's 1280x150 strip at y=30 over a window at y=0). Its own Space type is not asked for: a surface
    /// ordered in over a shown fullscreen window can only be on that Space, and a window AppKit lets onto a
    /// fullscreen Space reads mask 0x40 there, not the 0x20 its fullscreen window does (measured on the QA
    /// rig's strip, macOS 27). That is also why the shape matters: a Settings or About window opened over the
    /// fullscreen window overlaps it too, and is named on attention before accessibility describes it. A
    /// native tab shares the window's frame exactly, and a window beside it in Split View does not overlap
    /// it, so neither is taken for its toolbar.
    private static func fullscreenChromeOwner(_ physical: PhysicalSurface,
                                              _ describedSiblings: [PhysicalSurface]) -> CGWindowID? {
        guard physical.isVisible else { return nil }
        let strip = physical.bounds
        return describedSiblings.first {
            $0.wid != physical.wid && $0.isFullscreen && $0.isVisible && $0.bounds != strip &&
                !$0.bounds.intersection(strip).isEmpty && $0.bounds.minX == strip.minX &&
                $0.bounds.width == strip.width && strip.minY < $0.bounds.minY + strip.height
        }?.wid
    }
}

/// The title-bar buttons a tile offers for its window.
struct TitleBarButtons: OptionSet, Equatable {
    let rawValue: UInt8
    static let close = TitleBarButtons(rawValue: 1)
    static let minimize = TitleBarButtons(rawValue: 2)
    static let fullscreen = TitleBarButtons(rawValue: 4)
    static let all: TitleBarButtons = [.close, .minimize, .fullscreen]

    /// Close is offered when the window has a close button, which is what closing presses for another app's
    /// window. Minimize and fullscreen are offered when the window has the button, or else when it accepts the
    /// change, so a missing button alone doesn't hide a change the window would take. Measured: TextEdit's Open
    /// dialog reports a standard window with no buttons and refuses both. The settable reads cost a round trip
    /// each, so they run only for a missing button.
    static func offered(closeButton: Bool, minimizeButton: Bool, fullScreenButton: Bool,
                        minimizeSettable: () -> Bool, fullScreenSettable: () -> Bool) -> TitleBarButtons {
        var offered = TitleBarButtons()
        if closeButton { offered.insert(.close) }
        if minimizeButton || minimizeSettable() { offered.insert(.minimize) }
        if fullScreenButton || fullScreenSettable() { offered.insert(.fullscreen) }
        return offered
    }
}
