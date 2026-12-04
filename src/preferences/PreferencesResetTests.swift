import XCTest

final class PreferencesResetTests: XCTestCase {
    private let domain = "com.lwouis.alt-tab-macos.tests.PreferencesReset"
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: domain)
        defaults.removePersistentDomain(forName: domain)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: domain)
    }

    func testSettingsAreWiped() {
        defaults.set("2", forKey: "appearanceSize")
        defaults.set("[]", forKey: "exceptions")
        PreferencesReset.resetAll(defaults, domain: domain)
        XCTAssertNil(defaults.object(forKey: "appearanceSize"))
        XCTAssertNil(defaults.object(forKey: "exceptions"))
    }

    func testMarkersSurvive() {
        defaults.set("true", forKey: "settingsWindowShownOnFirstLaunch")
        defaults.set("true", forKey: "screenRecordingPermissionSkipped")
        PreferencesReset.resetAll(defaults, domain: domain)
        XCTAssertEqual(defaults.string(forKey: "settingsWindowShownOnFirstLaunch"), "true")
        XCTAssertEqual(defaults.string(forKey: "screenRecordingPermissionSkipped"), "true")
    }

    func testAMarkerNeverSetStaysUnset() {
        defaults.register(defaults: ["settingsWindowShownOnFirstLaunch": "false"])
        defaults.set("2", forKey: "appearanceSize")
        PreferencesReset.resetAll(defaults, domain: domain)
        let saved = defaults.persistentDomain(forName: domain) ?? [:]
        XCTAssertNil(saved["settingsWindowShownOnFirstLaunch"])
    }
}
