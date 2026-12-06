import XCTest

/// Pins the two rules that keep a remembered refusal from becoming a bug (`ApplicationVerdictCache`): it
/// must not answer for an attention lookup, and it must not outlive the process it described.
final class ApplicationVerdictCacheTests: XCTestCase {
    private let recorded = RefusedApplication(bundleId: "com.apple.appkit.xpc.ThemeWidgetControlViewService")

    func testNoRecordAlwaysAsksAgain() {
        XCTAssertFalse(ApplicationVerdictCache.refusalStillAnswers(nil, bundleId: "com.acme.app",
            evidence: .discovery))
    }

    func testSameProcessRefusedAgainWithoutAsking() {
        XCTAssertTrue(ApplicationVerdictCache.refusalStillAnswers(recorded,
            bundleId: "com.apple.appkit.xpc.ThemeWidgetControlViewService", evidence: .discovery))
    }

    /// The user went to it, and `ApplicationAdmissionResolver` admits an XPC process on attention. Inheriting
    /// the discovery refusal here would drop the window they just clicked.
    func testAttentionNeverInheritsADiscoveryRefusal() {
        XCTAssertFalse(ApplicationVerdictCache.refusalStillAnswers(recorded,
            bundleId: "com.apple.appkit.xpc.ThemeWidgetControlViewService", evidence: .attention))
    }

    /// macOS reuses pids. A refusal that outlived its process would make a real app permanently invisible.
    func testReusedPidWithADifferentBundleIdIsAskedProperly() {
        XCTAssertFalse(ApplicationVerdictCache.refusalStillAnswers(recorded, bundleId: "com.acme.app",
            evidence: .discovery))
    }

    /// Both nil is a match: two nil-bundle processes are indistinguishable here, and the per-pid drop on
    /// termination is what bounds that.
    func testNilBundleIdsMatchEachOther() {
        XCTAssertTrue(ApplicationVerdictCache.refusalStillAnswers(RefusedApplication(bundleId: nil),
            bundleId: nil, evidence: .discovery))
        XCTAssertFalse(ApplicationVerdictCache.refusalStillAnswers(RefusedApplication(bundleId: nil),
            bundleId: "com.acme.app", evidence: .discovery))
    }
}

final class ApplicationAdmissionResolverTests: XCTestCase {
    func testOrdinaryApplicationIsAdmittedDuringDiscovery() {
        XCTAssertTrue(ApplicationAdmissionResolver.accepts(isXpc: false, isZombie: false,
            isKnownUserFacingException: false, isWindowManager: false, evidence: .discovery))
    }

    func testUnengagedXpcProcessIsNotAdmittedDuringDiscovery() {
        XCTAssertFalse(ApplicationAdmissionResolver.accepts(isXpc: true, isZombie: false,
            isKnownUserFacingException: false, isWindowManager: false, evidence: .discovery))
    }

    func testExactAttentionAdmitsItsXpcOwner() {
        XCTAssertTrue(ApplicationAdmissionResolver.accepts(isXpc: true, isZombie: false,
            isKnownUserFacingException: false, isWindowManager: false, evidence: .attention))
    }

    func testKnownUserFacingXpcExceptionStillWorksDuringDiscovery() {
        XCTAssertTrue(ApplicationAdmissionResolver.accepts(isXpc: true, isZombie: false,
            isKnownUserFacingException: true, isWindowManager: false, evidence: .discovery))
    }

    func testZombieIsRejectedEvenWhenAttentionNamesIt() {
        XCTAssertFalse(ApplicationAdmissionResolver.accepts(isXpc: false, isZombie: true,
            isKnownUserFacingException: false, isWindowManager: false, evidence: .attention))
    }

    /// The window manager is a regular process, so nothing else refuses it; and a click on the desktop is
    /// exact attention on one of its surfaces, so the refusal has to hold for attention too.
    func testWindowManagerIsRejectedEvenWhenAttentionNamesIt() {
        XCTAssertFalse(ApplicationAdmissionResolver.accepts(isXpc: false, isZombie: false,
            isKnownUserFacingException: false, isWindowManager: true, evidence: .discovery))
        XCTAssertFalse(ApplicationAdmissionResolver.accepts(isXpc: false, isZombie: false,
            isKnownUserFacingException: false, isWindowManager: true, evidence: .attention))
    }
}

final class ApplicationPidResolverTests: XCTestCase {
    func testWindowServerPidSurvivesAnInvalidRunningApplicationPid() {
        XCTAssertEqual(ApplicationPidResolver.resolve(discoveredPid: 42, reportedPid: -1), 42)
    }

    func testDiscoveredPidRemainsCanonicalWhenLaunchServicesChanges() {
        XCTAssertEqual(ApplicationPidResolver.resolve(discoveredPid: 42, reportedPid: 99), 42)
    }

    func testRunningApplicationPidIsUsedWithoutDiscoveryEvidence() {
        XCTAssertEqual(ApplicationPidResolver.resolve(discoveredPid: nil, reportedPid: 42), 42)
    }

    func testInvalidPidsDoNotCreateAnApplicationIdentity() {
        XCTAssertNil(ApplicationPidResolver.resolve(discoveredPid: nil, reportedPid: -1))
        XCTAssertNil(ApplicationPidResolver.resolve(discoveredPid: 0, reportedPid: 0))
    }
}

final class WindowlessApplicationResolverTests: XCTestCase {
    private func accepts(isRegular: Bool = false, isTerminated: Bool = false,
                         hasPlaceholder: Bool = false, hasWindow: Bool = false) -> Bool {
        WindowlessApplicationResolver.shouldCreate(isRegular: isRegular, isTerminated: isTerminated,
            hasExistingPlaceholder: hasPlaceholder, hasNonPhantomWindow: hasWindow)
    }

    func testRegularWindowlessApplicationGetsPlaceholder() {
        XCTAssertTrue(accepts(isRegular: true))
    }

    func testAccessoryApplicationNeverGetsPlaceholder() {
        XCTAssertFalse(accepts())
    }

    func testExistingPlaceholderRealWindowAndTerminationPreventPlaceholder() {
        XCTAssertFalse(accepts(isRegular: true, hasPlaceholder: true))
        XCTAssertFalse(accepts(isRegular: true, hasWindow: true))
        XCTAssertFalse(accepts(isRegular: true, isTerminated: true))
    }
}
