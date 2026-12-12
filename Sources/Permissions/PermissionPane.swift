import ApplicationServices
import CoreGraphics
import Foundation

/// A macOS System Settings Privacy & Security pane that accepts dragging an app into its list.
public enum PermissionPane: Hashable, Sendable {
    case fullDiskAccess
    case accessibility
    case screenRecording
    case inputMonitoring
    case appManagement
    case developerTools
    case automation
    case custom(anchor: String, title: String)

    public var anchor: String {
        switch self {
        case .fullDiskAccess: "Privacy_AllFiles"
        case .accessibility: "Privacy_Accessibility"
        case .screenRecording: "Privacy_ScreenCapture"
        case .inputMonitoring: "Privacy_ListenEvent"
        case .appManagement: "Privacy_AppBundles"
        case .developerTools: "Privacy_DevTools"
        case .automation: "Privacy_Automation"
        case .custom(let anchor, _): anchor
        }
    }

    public var title: String {
        switch self {
        case .fullDiskAccess: "Full Disk Access"
        case .accessibility: "Accessibility"
        case .screenRecording: "Screen Recording"
        case .inputMonitoring: "Input Monitoring"
        case .appManagement: "App Management"
        case .developerTools: "Developer Tools"
        case .automation: "Automation"
        case .custom(_, let title): title
        }
    }

    public var settingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }

    /// Best-effort built-in status probe when no custom `checkPermission` closure is supplied.
    /// Returns `nil` when the permission requires an app-specific probe (e.g. Full Disk Access).
    public func builtInCheck() -> Bool? {
        switch self {
        case .accessibility:
            return AXIsProcessTrusted()
        case .screenRecording:
            return CGPreflightScreenCaptureAccess()
        default:
            return nil
        }
    }
}
