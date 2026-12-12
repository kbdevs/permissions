import AppKit
import QuartzCore
import SwiftUI

private final class FloatingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PermissionOverlayController {
    static let panelSize = NSSize(width: 476, height: 104)

    private var panel: FloatingOverlayPanel?
    private var state: PermissionOverlayState?
    private var trackingTimer: Timer?
    private var pollTimer: Timer?
    private var lastAnchorFrame: CGRect?
    private var sourceLaunchOrigin: CGPoint?
    private var hasAnimatedEntrance = false
    private var hidAfterAcceptedDrop = false
    private var launchGraceUntil: Date = .distantPast

    private var checkPermission: (() -> Bool)?
    private var onGranted: (() -> Void)?
    private var onDismiss: (() -> Void)?

    var isPresented: Bool {
        trackingTimer != nil || pollTimer != nil || (panel?.isVisible == true)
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
        self.hidAfterAcceptedDrop = false
        self.launchGraceUntil = Date().addingTimeInterval(2.4)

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

        // Open System Settings to the target Privacy pane.
        NSWorkspace.shared.open(pane.settingsURL)

        // Immediately position if System Settings is already open; otherwise tracking picks it up as it appears.
        if let snapshot = SettingsWindowTracker.locateMainWindow(requireFrontmost: false) {
            showAndTrack(panel: panel, snapshot: snapshot, animateEntrance: true)
        }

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
                    // Hide the drag bar right away so System Settings's "Quit & Reopen"
                    // sheet or toggle row is completely unobstructed.
                    self.hidAfterAcceptedDrop = true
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

    private func startTrackingTimer() {
        trackingTimer?.invalidate()
        trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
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
    }

    private func tickWindowTracking() {
        guard let panel, let state, !state.isGranted else { return }
        if state.isDragging || hidAfterAcceptedDrop {
            return
        }

        let inGrace = Date() < launchGraceUntil
        let settingsFrontmost = SettingsWindowTracker.isSystemSettingsFrontmost
        let selfFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier

        if !settingsFrontmost && !selfFrontmost && !inGrace {
            if panel.isVisible {
                panel.orderOut(nil)
            }
            return
        }

        guard let snapshot = SettingsWindowTracker.locateMainWindow(requireFrontmost: false) else {
            if !inGrace && !SettingsWindowTracker.isSystemSettingsRunning {
                dismiss(reactivateHostApp: false)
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
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
            return
        }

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
        // Glide noticeably from the direction of the host app window toward System Settings
        // without flying excessively far across ultra-wide displays.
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
