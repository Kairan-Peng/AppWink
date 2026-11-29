import XCTest
@testable import AppWinkRuntime

final class ApplicationToggleDecisionPolicyTests: XCTestCase {
    func testFrontmostTargetWithAnApplicationWindowRequestsHide() {
        XCTAssertEqual(ApplicationToggleDecisionPolicy().decision(isTargetFrontmost: true, hasApplicationWindow: true), .hide)
    }

    func testWindowlessFrontmostTargetRequestsActivation() {
        XCTAssertEqual(ApplicationToggleDecisionPolicy().decision(isTargetFrontmost: true, hasApplicationWindow: false), .systemEquivalentActivate)
    }

    func testBackgroundTargetWithWindowsRequestsActivation() {
        XCTAssertEqual(ApplicationToggleDecisionPolicy().decision(isTargetFrontmost: false, hasApplicationWindow: true), .systemEquivalentActivate)
    }
}
