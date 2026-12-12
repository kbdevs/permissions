import AppKit
import CoreGraphics
import Foundation

struct SettingsWindowSnapshot: Equatable, Sendable {
    let pid: pid_t
    let windowNumber: Int
    let frame: CGRect
    let visibleFrame: CGRect
    let isOccludedAtAnchor: Bool
    let hasModalSheet: Bool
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

    /// Locates System Settings's main on-screen window in AppKit coordinates and reports
    /// whether another app window currently covers the overlay's anchor region or whether
    /// System Settings is presenting a modal sheet/dialog (e.g. "Quit & Reopen").
    @MainActor
    static func locateMainWindow(
        ignoringPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        panelSize: CGSize = PermissionOverlayController.panelSize
    ) -> SettingsWindowSnapshot? {
        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        let targetPIDs = Set(runningApps.map(\.processIdentifier))

        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        let screens = currentScreenDescriptors()

        struct Candidate {
            let index: Int
            let pid: pid_t
            let windowNumber: Int
            let cgRect: CGRect
            let frame: CGRect
            let visibleFrame: CGRect
        }

        var settingsCandidates: [Candidate] = []
        var settingsOtherWindows: [(index: Int, cgRect: CGRect)] = []
        var otherAppWindows: [(index: Int, cgRect: CGRect)] = []

        for (index, info) in infoList.enumerated() {
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0 else { continue }

            let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t ?? 0
            if ownerPID == ignoringPID { continue }

            let ownerName = info[kCGWindowOwnerName as String] as? String ?? ""
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  cgRect.width > 10, cgRect.height > 10 else {
                continue
            }

            let isSettings = (!targetPIDs.isEmpty && targetPIDs.contains(ownerPID))
                || ownerName == "System Settings"
                || ownerName == "System Preferences"

            if isSettings {
                if cgRect.width >= 360, cgRect.height >= 260 {
                    let converted = appKitGeometry(for: cgRect, screens: screens)
                    let winNum = info[kCGWindowNumber as String] as? Int ?? 0
                    settingsCandidates.append(
                        Candidate(
                            index: index,
                            pid: ownerPID,
                            windowNumber: winNum,
                            cgRect: cgRect,
                            frame: converted.frame,
                            visibleFrame: converted.visibleFrame
                        )
                    )
                } else if cgRect.width >= 180, cgRect.height >= 120 {
                    // System Settings alert/sheet (e.g. "Quit & Reopen" or auth dialog)
                    settingsOtherWindows.append((index: index, cgRect: cgRect))
                }
            } else {
                // Ignore transparent/tiny desktop helpers; track normal overlapping app windows.
                let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
                if alpha > 0.05, cgRect.width >= 120, cgRect.height >= 120 {
                    otherAppWindows.append((index: index, cgRect: cgRect))
                }
            }
        }

        guard let main = settingsCandidates.max(by: {
            $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
        }) else {
            return nil
        }

        // Convert the proposed AppKit overlay frame back to CG rect on the matched screen to test occlusion.
        let desiredAppKitOverlay = overlayFrame(
            for: main.frame,
            visibleFrame: main.visibleFrame,
            panelSize: panelSize
        )
        let overlayCG = cgRect(fromAppKit: desiredAppKitOverlay, relativeTo: main.frame, mainCG: main.cgRect)

        // System Settings is considered occluded at the overlay spot only if another app window
        // in front of System Settings covers more than 55% of the overlay area.
        let overlayArea = max(1, overlayCG.width * overlayCG.height)
        let isOccluded = otherAppWindows.contains { other in
            guard other.index < main.index else { return false }
            let intersection = other.cgRect.intersection(overlayCG)
            guard !intersection.isNull, !intersection.isEmpty else { return false }
            return (intersection.width * intersection.height) / overlayArea > 0.55
        }

        let hasModalSheet = settingsOtherWindows.contains { sheet in
            sheet.index < main.index && sheet.cgRect.intersects(main.cgRect)
        }

        return SettingsWindowSnapshot(
            pid: main.pid,
            windowNumber: main.windowNumber,
            frame: main.frame,
            visibleFrame: main.visibleFrame,
            isOccludedAtAnchor: isOccluded,
            hasModalSheet: hasModalSheet
        )
    }

    /// Computes the Codex-style anchored frame docked cleanly near the bottom of
    /// System Settings's detail pane so the apps list sits wide open above the upward arrow.
    static func overlayFrame(
        for settingsFrame: CGRect,
        visibleFrame: CGRect,
        panelSize: CGSize
    ) -> CGRect {
        let rightInset: CGFloat = 14
        let bottomInset: CGFloat = 18

        let rawX: CGFloat
        if settingsFrame.width >= panelSize.width + rightInset * 2 {
            rawX = settingsFrame.maxX - panelSize.width - rightInset
        } else {
            rawX = settingsFrame.midX - panelSize.width / 2
        }

        let rawY = settingsFrame.minY + bottomInset

        let safeMinX = visibleFrame.minX + 8
        let safeMaxX = max(safeMinX, visibleFrame.maxX - panelSize.width - 8)
        let safeMinY = visibleFrame.minY + 8
        let safeMaxY = max(safeMinY, visibleFrame.maxY - panelSize.height - 8)

        let x = min(max(rawX, safeMinX), safeMaxX).rounded()
        let y = min(max(rawY, safeMinY), safeMaxY).rounded()
        return CGRect(x: x, y: y, width: panelSize.width, height: panelSize.height)
    }

    private static func cgRect(fromAppKit rect: CGRect, relativeTo mainAppKit: CGRect, mainCG: CGRect) -> CGRect {
        let dx = rect.minX - mainAppKit.minX
        let dyFromTop = mainAppKit.maxY - rect.maxY
        return CGRect(
            x: mainCG.minX + dx,
            y: mainCG.minY + dyFromTop,
            width: rect.width,
            height: rect.height
        )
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
