import AppKit
import QuartzCore
import SwiftUI

private final class FloatingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PermissionOverlayController {
    nonisolated static let panelSize = NSSize(width: 508, height: 106)

    private var panel: FloatingOverlayPanel?
    private var state: PermissionOverlayState?
    private var trackingTimer: Timer?
    private var pollTimer: Timer?
    private var workspaceObserver: NSObjectProtocol?
    private var lastAnchorFrame: CGRect?
    private var sourceLaunchOrigin: CGPoint?
    private var hasAnimatedEntrance = false
    private var dropPauseUntil: Date = .distantPast
    private var launchGraceUntil: Date = .distantPast

    private var checkPermission: (() -> Bool)?
    private var onGranted: (() -> Void)?
    private var onDismiss: (() -> Void)?

    var isPresented: Bool {
        trackingTimer != nil || pollTimer != nil || (panel?.isVisible == true)
    }

    deinit {
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    func present(
        pane: PermissionPane,
        hostApp: HostApplication,
        sourceWindowFrame: CGRect?,
        checkPermission: (() -> Bool)?,
        onGranted: (() -> Void)?,
        onDismiss: (() -> Void)?
    ) {
        stopTimers()

        self.checkPermission = checkPermission ?? { pane.builtInCheck() ?? false }
        self.onGranted = onGranted
        self.onDismiss = onDismiss
        self.lastAnchorFrame = nil
        self.hasAnimatedEntrance = false
        self.dropPauseUntil = .distantPast
        self.launchGraceUntil = Date().addingTimeInterval(2.5)

        if let sourceWindowFrame {
            self.sourceLaunchOrigin = CGPoint(
                x: sourceWindowFrame.midX - Self.panelSize.width / 2,
                y: sourceWindowFrame.midY - Self.panelSize.height / 2
            )
        } else {
            self.sourceLaunchOrigin = nil
        }

        let overlayState = PermissionOverlayState(hostApp: hostApp, pane: pane)
        self.state = overlayState

        let panel = buildPanel(state: overlayState)
        self.panel = panel

        // Open System Settings to the target Privacy pane and force it to front.
        NSWorkspace.shared.open(pane.settingsURL)
        activateSystemSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.activateSystemSettings()
            self?.tickWindowTracking()
        }

        if let snapshot = SettingsWindowTracker.locateMainWindow(), !snapshot.isOccludedAtAnchor {
            showAndTrack(panel: panel, snapshot: snapshot, animateEntrance: true)
        }

        startObservingWorkspace()
        startTrackingTimer()
        startPermissionPolling()
    }

    func dismiss(reactivateHostApp: Bool = false) {
        stopTimers()
        let dismissCallback = onDismiss
        onGranted = nil
        onDismiss = nil
        checkPermission = nil

        guard let panel else {
            if reactivateHostApp {
                NSApp.activate(ignoringOtherApps: true)
            }
            dismissCallback?()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                panel.orderOut(nil)
                panel.alphaValue = 1
                self?.lastAnchorFrame = nil
                if reactivateHostApp {
                    NSApp.activate(ignoringOtherApps: true)
                }
                dismissCallback?()
            }
        }
    }

    private func activateSystemSettings() {
        NSRunningApplication
            .runningApplications(withBundleIdentifier: SettingsWindowTracker.bundleIdentifier)
            .first?
            .activate(options: [.activateAllWindows])
    }

    private func buildPanel(state: PermissionOverlayState) -> FloatingOverlayPanel {
        let panel = self.panel ?? FloatingOverlayPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none

        let rootView = PermissionOverlayView(
            state: state,
            onDismiss: { [weak self] in
                self?.dismiss(reactivateHostApp: true)
            },
            onDragStart: { [weak self] in
                self?.state?.isDragging = true
            },
            onDragEnd: { [weak self] accepted in
                guard let self else { return }
                self.state?.isDragging = false
                if accepted {
                    // Briefly step aside so System Settings's "Quit & Reopen" sheet or password
                    // dialog is unobstructed; if permission is still missing afterward, the tracker
                    // automatically brings the bar back onto System Settings.
                    self.dropPauseUntil = Date().addingTimeInterval(1.6)
                    self.fadeOutPanelOnly()
                }
                self.checkPermissionNow()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                    self?.checkPermissionNow()
                }
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: Self.panelSize)
        panel.contentView = hosting
        panel.setContentSize(Self.panelSize)
        return panel
    }

    private func startObservingWorkspace() {
        stopObservingWorkspace()
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.tickWindowTracking()
            }
        }
    }

    private func stopObservingWorkspace() {
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }
    }

    private func startTrackingTimer() {
        trackingTimer?.invalidate()
        trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickWindowTracking()
            }
        }
    }

    private func startPermissionPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkPermissionNow()
            }
        }
    }

    private func stopTimers() {
        trackingTimer?.invalidate()
        trackingTimer = nil
        pollTimer?.invalidate()
        pollTimer = nil
        stopObservingWorkspace()
    }

    private func tickWindowTracking() {
        guard let panel, let state, !state.isGranted else { return }
        if state.isDragging {
            return
        }

        if Date() < dropPauseUntil {
            return
        }

        let inGrace = Date() < launchGraceUntil
        guard let snapshot = SettingsWindowTracker.locateMainWindow() else {
            if panel.isVisible && !inGrace {
                panel.orderOut(nil)
            }
            return
        }

        // Step aside while a modal dialog (e.g. "Quit & Reopen" or auth sheet) is active on
        // System Settings, or when another app's window actually covers System Settings.
        if snapshot.hasModalSheet || snapshot.isOccludedAtAnchor {
            if panel.isVisible {
                panel.orderOut(nil)
            }
            return
        }

        showAndTrack(panel: panel, snapshot: snapshot, animateEntrance: !hasAnimatedEntrance)
    }

    private func showAndTrack(panel: FloatingOverlayPanel, snapshot: SettingsWindowSnapshot, animateEntrance: Bool) {
        let targetFrame = SettingsWindowTracker.overlayFrame(
            for: snapshot.frame,
            visibleFrame: snapshot.visibleFrame,
            panelSize: Self.panelSize
        )

        if animateEntrance {
            hasAnimatedEntrance = true
            lastAnchorFrame = targetFrame

            let startOrigin = computeEntranceOrigin(target: targetFrame)
            panel.setFrame(NSRect(origin: startOrigin, size: Self.panelSize), display: true)
            panel.alphaValue = 0
            panel.level = .floating
            panel.orderFrontRegardless()

            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.36
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().setFrame(targetFrame, display: true)
                panel.animator().alphaValue = 1
            }
            return
        }

        if !panel.isVisible {
            lastAnchorFrame = targetFrame
            panel.setFrame(targetFrame, display: true)
            panel.alphaValue = 0
            panel.level = .floating
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
            return
        }

        // Always keep the floating bar ordered above System Settings while Settings is visible.
        panel.level = .floating
        panel.orderFrontRegardless()

        if let previous = lastAnchorFrame,
           abs(previous.minX - targetFrame.minX) < 1,
           abs(previous.minY - targetFrame.minY) < 1 {
            return
        }

        lastAnchorFrame = targetFrame
        panel.setFrame(targetFrame, display: true, animate: false)
    }

    private func computeEntranceOrigin(target: CGRect) -> CGPoint {
        guard let source = sourceLaunchOrigin else {
            return CGPoint(x: target.minX, y: target.minY - 18)
        }
        let dx = max(-140, min(140, source.x - target.minX))
        let dy = max(-90, min(90, source.y - target.minY))
        return CGPoint(x: (target.minX + dx).rounded(), y: (target.minY + dy).rounded())
    }

    private func fadeOutPanelOnly() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in
                panel.orderOut(nil)
                panel.alphaValue = 1
            }
        }
    }

    private func checkPermissionNow() {
        guard let state, !state.isGranted else { return }
        guard checkPermission?() == true else { return }

        state.isGranted = true
        stopTimers()

        let grantedCallback = onGranted
        onGranted = nil
        onDismiss = nil

        if let panel, panel.isVisible {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                self?.fadeOutPanelOnly()
                NSApp.activate(ignoringOtherApps: true)
                grantedCallback?()
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            grantedCallback?()
        }
    }
}
