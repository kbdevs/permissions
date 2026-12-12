import XCTest
@testable import Permissions

final class PermissionsTests: XCTestCase {
    func testSettingsURLs() {
        XCTAssertEqual(
            PermissionPane.fullDiskAccess.settingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        )
        XCTAssertEqual(
            PermissionPane.accessibility.settingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        )
        XCTAssertEqual(
            PermissionPane.screenRecording.settingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        )
        XCTAssertEqual(
            PermissionPane.custom(anchor: "Privacy_Microphone", title: "Microphone").settingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        )
    }

    func testOverlayAnchorsInsideSettingsDetailPane() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 945)
        let settings = CGRect(x: 120, y: 160, width: 715, height: 640)
        let size = CGSize(width: 476, height: 104)

        let frame = SettingsWindowTracker.overlayFrame(for: settings, visibleFrame: screen, panelSize: size)

        XCTAssertEqual(frame.size, size)
        XCTAssertEqual(frame.maxX, settings.maxX - 14)
        XCTAssertGreaterThanOrEqual(settings.maxY - frame.maxY, 240)
        XCTAssertGreaterThanOrEqual(frame.minY, settings.minY)
        XCTAssertTrue(screen.contains(frame))
    }

    func testOverlayClampsToVisibleScreenWhenSettingsPartiallyOffscreen() {
        let screen = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let settings = CGRect(x: 900, y: -120, width: 715, height: 640)
        let size = CGSize(width: 476, height: 104)

        let frame = SettingsWindowTracker.overlayFrame(for: settings, visibleFrame: screen, panelSize: size)

        XCTAssertGreaterThanOrEqual(frame.minX, screen.minX + 8)
        XCTAssertLessThanOrEqual(frame.maxX, screen.maxX - 8)
        XCTAssertGreaterThanOrEqual(frame.minY, screen.minY + 8)
        XCTAssertLessThanOrEqual(frame.maxY, screen.maxY - 8)
    }

    func testMultiMonitorCGToAppKitConversion() {
        let primary = SettingsWindowTracker.ScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945),
            cgBounds: CGRect(x: 0, y: 0, width: 1512, height: 982)
        )
        let secondary = SettingsWindowTracker.ScreenDescriptor(
            frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1055),
            cgBounds: CGRect(x: 1512, y: -98, width: 1920, height: 1080)
        )

        let cgSettingsOnSecondary = CGRect(x: 1712, y: 102, width: 715, height: 640)
        let converted = SettingsWindowTracker.appKitGeometry(
            for: cgSettingsOnSecondary,
            screens: [primary, secondary]
        )

        XCTAssertEqual(converted.visibleFrame, secondary.visibleFrame)
        XCTAssertEqual(converted.frame.minX, 1712)
        XCTAssertEqual(converted.frame.minY, 1080 - 200 - 640)
    }
}
