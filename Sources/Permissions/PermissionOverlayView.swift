import AppKit
import SwiftUI

@MainActor
final class PermissionOverlayState: ObservableObject {
    @Published var hostApp: HostApplication
    @Published var pane: PermissionPane
    @Published var isHoveringRow = false
    @Published var isDragging = false
    @Published var isGranted = false

    init(hostApp: HostApplication, pane: PermissionPane) {
        self.hostApp = hostApp
        self.pane = pane
    }
}

struct PermissionOverlayView: View {
    @ObservedObject var state: PermissionOverlayState
    let onDismiss: () -> Void
    let onDragStart: () -> Void
    let onDragEnd: (Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isBackHovered = false
    @State private var arrowFloating = false

    var body: some View {
        ZStack {
            VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(
                    colorScheme == .dark
                        ? Color(nsColor: NSColor(calibratedRed: 0.085, green: 0.088, blue: 0.095, alpha: 0.56))
                        : Color.white.opacity(0.62)
                )

            if state.isGranted {
                grantedContent
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                dragContent
                    .transition(.opacity)
            }
        }
        .frame(width: PermissionOverlayController.panelSize.width,
               height: PermissionOverlayController.panelSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(
                    colorScheme == .dark
                        ? Color.white.opacity(0.15)
                        : Color.black.opacity(0.12),
                    lineWidth: 1
                )
        )
        .animation(.easeOut(duration: 0.2), value: state.isGranted)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                arrowFloating = true
            }
        }
    }

    private var dragContent: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Button(action: onDismiss) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isBackHovered ? primaryTextColor : secondaryTextColor)
                    .frame(width: 28, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isBackHovered ? hoverFillColor : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isBackHovered = $0 }
            .help("Back to \(state.hostApp.displayName)")
            .accessibilityLabel("Dismiss and return to \(state.hostApp.displayName)")

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    CodexUpArrowIcon()
                        .frame(width: 22, height: 22)
                        .offset(y: (!state.isDragging && arrowFloating) ? -3.0 : 0.5)

                    instructionText
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.leading, 2)

                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(rowBackgroundColor)
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(rowBorderColor, lineWidth: 1)

                    if !state.isDragging {
                        HStack(spacing: 10) {
                            Image(nsImage: state.hostApp.icon)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 24, height: 24)

                            Text(state.hostApp.displayName)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(primaryTextColor)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            Spacer(minLength: 8)

                            Text(state.isHoveringRow ? "Drag ↑" : "")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(secondaryTextColor)
                                .opacity(state.isHoveringRow ? 1 : 0)
                                .animation(.easeOut(duration: 0.12), value: state.isHoveringRow)
                        }
                        .padding(.horizontal, 10)
                        .allowsHitTesting(false)
                    }

                    DraggableAppRowRepresentable(
                        hostApp: state.hostApp,
                        onHoverChange: { hovering in
                            state.isHoveringRow = hovering
                        },
                        onDragStart: onDragStart,
                        onDragEnd: onDragEnd
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .frame(height: 40)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.vertical, 14)
    }

    private var grantedContent: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color(nsColor: NSColor(calibratedRed: 0.204, green: 0.780, blue: 0.349, alpha: 1)))

            VStack(alignment: .leading, spacing: 2) {
                Text("\(state.pane.title) allowed")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(primaryTextColor)
                Text("Returning to \(state.hostApp.displayName)…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(secondaryTextColor)
            }

            Spacer()
        }
        .padding(.horizontal, 22)
    }

    private var instructionText: Text {
        var result = AttributedString("Drag ")
        result.foregroundColor = secondaryTextColor

        var appName = AttributedString(state.hostApp.displayName)
        appName.font = .system(size: 13, weight: .semibold)
        appName.foregroundColor = primaryTextColor
        result.append(appName)

        var middle = AttributedString(" to the list above to allow ")
        middle.foregroundColor = secondaryTextColor
        result.append(middle)

        var paneTitle = AttributedString(state.pane.title)
        paneTitle.font = .system(size: 13, weight: .semibold)
        paneTitle.foregroundColor = primaryTextColor
        result.append(paneTitle)

        return Text(result)
    }

    private var primaryTextColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.95) : Color.black.opacity(0.9)
    }

    private var secondaryTextColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.62) : Color.black.opacity(0.56)
    }

    private var hoverFillColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    private var rowBackgroundColor: Color {
        if state.isDragging {
            return colorScheme == .dark ? Color.black.opacity(0.18) : Color.black.opacity(0.04)
        }
        if state.isHoveringRow {
            return colorScheme == .dark ? Color.white.opacity(0.095) : Color.white.opacity(0.85)
        }
        return colorScheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.66)
    }

    private var rowBorderColor: Color {
        if state.isDragging {
            return colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.07)
        }
        if state.isHoveringRow {
            return colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.16)
        }
        return colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.10)
    }
}

private struct CodexUpArrowIcon: View {
    private let blueFill = Color(nsColor: NSColor(srgbRed: 0.039, green: 0.518, blue: 1.0, alpha: 1.0))

    var body: some View {
        ZStack {
            UpArrowShape()
                .fill(blueFill)
            UpArrowShape()
                .stroke(Color.white.opacity(0.95), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        }
        .shadow(color: Color.black.opacity(0.32), radius: 2.5, x: 0, y: 1.5)
    }
}

private struct UpArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let cx = rect.midX
        var p = Path()
        p.move(to: CGPoint(x: cx, y: rect.minY + h * 0.08))
        p.addLine(to: CGPoint(x: rect.maxX - w * 0.08, y: rect.minY + h * 0.49))
        p.addLine(to: CGPoint(x: cx + w * 0.17, y: rect.minY + h * 0.49))
        p.addLine(to: CGPoint(x: cx + w * 0.17, y: rect.maxY - h * 0.08))
        p.addLine(to: CGPoint(x: cx - w * 0.17, y: rect.maxY - h * 0.08))
        p.addLine(to: CGPoint(x: cx - w * 0.17, y: rect.minY + h * 0.49))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.08, y: rect.minY + h * 0.49))
        p.closeSubpath()
        return p
    }
}

private struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}
