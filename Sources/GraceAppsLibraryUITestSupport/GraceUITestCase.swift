#if canImport(XCTest) && (os(iOS) || os(macOS) || os(tvOS))
import XCTest

/// Shared `XCTestCase` base class for UI tests providing low-latency polling helpers
/// that avoid `waitForExistence`'s ~1.0s initial delay when elements are already on screen.
open class GraceUITestCase: XCTestCase {

    /// Checks `.exists` immediately, then polls every `pollInterval` up to `timeout` before asserting.
    @discardableResult
    public func waitFor(
        _ element: XCUIElement,
        timeout: TimeInterval = 10,
        pollInterval: TimeInterval = 0.05,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        if element.exists {
            return element
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(pollInterval))
            if element.exists {
                return element
            }
        }
        XCTFail("Expected element \(element) to exist within \(timeout)s", file: file, line: line)
        return element
    }

    /// Waits without asserting for `element` to appear within `timeout`.
    @discardableResult
    public func waitToAppear(
        _ element: XCUIElement,
        timeout: TimeInterval = 5,
        pollInterval: TimeInterval = 0.05
    ) -> Bool {
        if element.exists {
            return true
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(pollInterval))
            if element.exists {
                return true
            }
        }
        return false
    }

    /// Checks `!element.exists` immediately, then polls every `pollInterval` up to `timeout` before asserting.
    public func waitForDisappearance(
        _ element: XCUIElement,
        timeout: TimeInterval = 10,
        pollInterval: TimeInterval = 0.05,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if !element.exists {
            return
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(pollInterval))
            if !element.exists {
                return
            }
        }
        XCTFail("Expected element \(element) to disappear within \(timeout)s", file: file, line: line)
    }
}
#endif
