import AppKit
import Foundation

/// Metadata for the application bundle being dragged into System Settings.
public struct HostApplication: @unchecked Sendable {
    public let displayName: String
    public let bundleURL: URL
    public let icon: NSImage

    public init(displayName: String, bundleURL: URL, icon: NSImage) {
        self.displayName = displayName
        self.bundleURL = bundleURL
        self.icon = icon
    }

    @MainActor
    public static var current: HostApplication {
        let bundle = Bundle.main
        let bundleURL = bundle.bundleURL
        let rawName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? bundleURL.deletingPathExtension().lastPathComponent
        let displayName = rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Application"
            : rawName
        let icon = loadIcon(for: bundle, bundleURL: bundleURL)
        return HostApplication(displayName: displayName, bundleURL: bundleURL, icon: icon)
    }

    @MainActor
    private static func loadIcon(for bundle: Bundle, bundleURL: URL) -> NSImage {
        if let iconFile = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String {
            let trimmed = iconFile.hasSuffix(".icns") ? String(iconFile.dropLast(5)) : iconFile
            if let url = bundle.url(forResource: trimmed, withExtension: "icns"),
               let image = NSImage(contentsOf: url) {
                image.isTemplate = false
                return image
            }
        }
        if let url = bundle.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            image.isTemplate = false
            return image
        }
        let workspaceIcon = NSWorkspace.shared.icon(forFile: bundleURL.path)
        if workspaceIcon.isValid {
            workspaceIcon.isTemplate = false
            return workspaceIcon
        }
        if let appIcon = NSApp.applicationIconImage, appIcon.isValid {
            let copy = appIcon.copy() as? NSImage ?? appIcon
            copy.isTemplate = false
            return copy
        }
        return NSImage(size: NSSize(width: 64, height: 64))
    }
}
