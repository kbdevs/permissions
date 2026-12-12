import AppKit
import CoreGraphics
import Foundation

struct SettingsWindowSnapshot: Equatable, Sendable {
    let pid: pid_t
    let frame: CGRect
    let visibleFrame: CGRect
}

enum SettingsWindowTracker {
    static let bundleIdentifier = "com.apple.systempreferences"

    @MainActor
    static var isSystemSettingsFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleIdentifier
    }

    @MainActor
    static var isSystemSettingsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    @MainActor
    static func locateMainWindow(requireFrontmost: Bool = false) -> SettingsWindowSnapshot? {
        if requireFrontmost && !isSystemSettingsFrontmost {
            return nil
        }

        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        let targetPIDs = Set(runningApps.map(\.processIdentifier))

        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        let screens = currentScreenDescriptors()
        var best: SettingsWindowSnapshot?

        for info in infoList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else {
                continue
            }
            let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t ?? 0
            let ownerName = info[kCGWindowOwnerName as String] as? String ?? ""
            let isSettings = (!targetPIDs.isEmpty && targetPIDs.contains(ownerPID))
                || ownerName == "System Settings"
                || ownerName == "System Preferences"
            guard isSettings else { continue }

            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  cgRect.width >= 360, cgRect.height >= 260 else {
                continue
            }

            let converted = appKitGeometry(for: cgRect, screens: screens)
            let snapshot = SettingsWindowSnapshot(
                pid: ownerPID,
                frame: converted.frame,
                visibleFrame: converted.visibleFrame
            )
            if let existing = best {
                if snapshot.frame.width * snapshot.frame.height > existing.frame.width * existing.frame.height {
                    best = snapshot
                }
            } else {
                best = snapshot
            }
        }

        return best
    }

    /// Computes the Codex-style anchored frame floating directly over the lower half of
    /// System Settings's detail pane so the app list sits immediately above the upward arrow.
    static func overlayFrame(
        for settingsFrame: CGRect,
        visibleFrame: CGRect,
        panelSize: CGSize
    ) -> CGRect {
        let insetFromRight: CGFloat = 14
        let rawX: CGFloat
        if settingsFrame.width >= panelSize.width + insetFromRight * 2 {
            rawX = settingsFrame.maxX - panelSize.width - insetFromRight
        } else {
            rawX = settingsFrame.midX - panelSize.width / 2
        }

        let minTopSpace: CGFloat = 240
        let maxTopSpace = max(minTopSpace, settingsFrame.height - panelSize.height - 24)
        let preferredTopSpace = min(max(settingsFrame.height * 0.56, minTopSpace), maxTopSpace)
        let rawY = settingsFrame.maxY - preferredTopSpace - panelSize.height

        let safeMinX = visibleFrame.minX + 8
        let safeMaxX = max(safeMinX, visibleFrame.maxX - panelSize.width - 8)
        let safeMinY = visibleFrame.minY + 8
        let safeMaxY = max(safeMinY, visibleFrame.maxY - panelSize.height - 8)

        let x = min(max(rawX, safeMinX), safeMaxX).rounded()
        let y = min(max(rawY, safeMinY), safeMaxY).rounded()
        return CGRect(x: x, y: y, width: panelSize.width, height: panelSize.height)
    }

    struct ScreenDescriptor {
        let frame: CGRect
        let visibleFrame: CGRect
        let cgBounds: CGRect
    }

    @MainActor
    private static func currentScreenDescriptors() -> [ScreenDescriptor] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            let displayID = CGDirectDisplayID(number.uint32Value)
            return ScreenDescriptor(
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                cgBounds: CGDisplayBounds(displayID)
            )
        }
    }

    static func appKitGeometry(
        for cgRect: CGRect,
        screens: [ScreenDescriptor]
    ) -> (frame: CGRect, visibleFrame: CGRect) {
        let matched = screens
            .filter { $0.cgBounds.intersects(cgRect) }
            .max { lhs, rhs in
                let a = lhs.cgBounds.intersection(cgRect)
                let b = rhs.cgBounds.intersection(cgRect)
                return (a.width * a.height) < (b.width * b.height)
            } ?? screens.first

        guard let screen = matched else {
            return (cgRect, cgRect)
        }

        let localX = cgRect.minX - screen.cgBounds.minX
        let localY = cgRect.minY - screen.cgBounds.minY
        let appKitFrame = CGRect(
            x: screen.frame.minX + localX,
            y: screen.frame.maxY - localY - cgRect.height,
            width: cgRect.width,
            height: cgRect.height
        )
        return (appKitFrame, screen.visibleFrame)
    }
}
