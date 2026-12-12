import AppKit
import SwiftUI

/// Guides users through granting macOS Privacy & Security permissions by floating a
/// Codex-style draggable app bar directly over System Settings.
@MainActor
public final class PermissionAssistant: ObservableObject {
    public static let shared = PermissionAssistant()

    @Published public private(set) var activePane: PermissionPane?

    private let controller = PermissionOverlayController()

    public init() {}

    /// Opens System Settings to `pane` and floats the draggable app bar over the Settings window.
    ///
    /// - Parameters:
    ///   - pane: The System Settings Privacy & Security pane to open.
    ///   - hostApp: Application metadata to drag. Defaults to `HostApplication.current`.
    ///   - check: Optional closure polled periodically to detect when permission is granted.
    ///            When `nil`, uses the pane's built-in check if available.
    ///   - onGranted: Called on the main actor once permission is granted.
    ///   - onDismiss: Called on the main actor if the user dismisses the overlay before granting.
    public func present(
        _ pane: PermissionPane,
        hostApp: HostApplication? = nil,
        check: (() -> Bool)? = nil,
        onGranted: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        let resolvedApp = hostApp ?? HostApplication.current
        let sourceFrame = NSApp.keyWindow?.frame ?? NSApp.mainWindow?.frame
        activePane = pane

        controller.present(
            pane: pane,
            hostApp: resolvedApp,
            sourceWindowFrame: sourceFrame,
            checkPermission: check,
            onGranted: { [weak self] in
                self?.activePane = nil
                onGranted?()
            },
            onDismiss: { [weak self] in
                self?.activePane = nil
                onDismiss?()
            }
        )
    }

    /// Dismisses the floating overlay if visible.
    public func dismiss(reactivateHostApp: Bool = false) {
        activePane = nil
        controller.dismiss(reactivateHostApp: reactivateHostApp)
    }
}

/// Optional Codex-style permission row for host onboarding sheets.
/// Transitions between `Allow`, a dashed `COMPLETE IN SYSTEM SETTINGS` state while active, and `Done ✓`.
public struct PermissionPromptRow: View {
    public let pane: PermissionPane
    public let subtitle: String
    public let iconSystemName: String
    public let isGranted: Bool
    public let check: (() -> Bool)?
    public let onGranted: (() -> Void)?

    @ObservedObject private var assistant: PermissionAssistant

    @MainActor
    public init(
        pane: PermissionPane,
        subtitle: String,
        iconSystemName: String = "lock.shield",
        isGranted: Bool,
        assistant: PermissionAssistant? = nil,
        check: (() -> Bool)? = nil,
        onGranted: (() -> Void)? = nil
    ) {
        self.pane = pane
        self.subtitle = subtitle
        self.iconSystemName = iconSystemName
        self.isGranted = isGranted
        self.assistant = assistant ?? .shared
        self.check = check
        self.onGranted = onGranted
    }

    private var isAwaitingSettings: Bool {
        !isGranted && assistant.activePane == pane
    }

    public var body: some View {
        Group {
            if isAwaitingSettings {
                Button {
                    assistant.present(pane, check: check, onGranted: onGranted)
                } label: {
                    Text("COMPLETE IN SYSTEM SETTINGS")
                        .font(.system(size: 11.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 62)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                .foregroundStyle(.secondary.opacity(0.35))
                        )
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 14) {
                    Image(systemName: iconSystemName)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(isGranted ? Color.green : Color.primary)
                        .frame(width: 36, height: 36)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(pane.title)
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if isGranted {
                        Label("Done", systemImage: "checkmark")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Allow") {
                            assistant.present(pane, check: check, onGranted: onGranted)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 62)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
            }
        }
        .animation(.easeOut(duration: 0.18), value: isAwaitingSettings)
        .animation(.easeOut(duration: 0.18), value: isGranted)
    }
}
