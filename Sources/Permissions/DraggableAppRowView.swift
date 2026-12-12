import AppKit
import SwiftUI

struct DraggableAppRowRepresentable: NSViewRepresentable {
    let hostApp: HostApplication
    let onHoverChange: (Bool) -> Void
    let onDragStart: () -> Void
    let onDragEnd: (Bool) -> Void

    func makeNSView(context: Context) -> DraggableAppRowNSView {
        let view = DraggableAppRowNSView(hostApp: hostApp)
        view.onHoverChange = onHoverChange
        view.onDragStart = onDragStart
        view.onDragEnd = onDragEnd
        return view
    }

    func updateNSView(_ nsView: DraggableAppRowNSView, context: Context) {
        nsView.hostApp = hostApp
        nsView.onHoverChange = onHoverChange
        nsView.onDragStart = onDragStart
        nsView.onDragEnd = onDragEnd
    }
}

final class DraggableAppRowNSView: NSView, NSDraggingSource, NSPasteboardItemDataProvider {
    var hostApp: HostApplication
    var onHoverChange: ((Bool) -> Void)?
    var onDragStart: (() -> Void)?
    var onDragEnd: ((Bool) -> Void)?

    private var mouseDownPoint: NSPoint?
    private var didStartDrag = false
    private var trackingArea: NSTrackingArea?

    init(hostApp: HostApplication) {
        self.hostApp = hostApp
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChange?(true)
        NSCursor.openHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChange?(false)
        NSCursor.arrow.set()
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.openHand.set()
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
        NSCursor.closedHand.set()
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        didStartDrag = false
        NSCursor.openHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        if hypot(current.x - start.x, current.y - start.y) < 3 { return }

        didStartDrag = true

        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setDataProvider(self, forTypes: [.fileURL])

        let dragItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        let ghost = makeDragGhostImage()
        let ghostOrigin = NSPoint(
            x: current.x - min(34, ghost.size.width * 0.25),
            y: current.y - ghost.size.height / 2
        )
        dragItem.setDraggingFrame(NSRect(origin: ghostOrigin, size: ghost.size), contents: ghost)

        onDragStart?()
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    func pasteboard(
        _ pasteboard: NSPasteboard?,
        item: NSPasteboardItem,
        provideDataForType type: NSPasteboard.PasteboardType
    ) {
        guard type == .fileURL else { return }
        item.setData(hostApp.bundleURL.dataRepresentation, forType: .fileURL)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        [.copy, .link, .generic]
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        didStartDrag = false
        mouseDownPoint = nil
        NSCursor.arrow.set()
        let accepted = !operation.isEmpty
        Task { @MainActor [weak self] in
            self?.onDragEnd?(accepted)
        }
    }

    /// Renders a crisp, compact Codex-style `[icon] App Name` pill to follow the cursor during drag.
    private func makeDragGhostImage() -> NSImage {
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let textColor = isDark ? NSColor(calibratedWhite: 0.96, alpha: 1) : NSColor(calibratedWhite: 0.12, alpha: 1)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
        ]
        let titleSize = (hostApp.displayName as NSString).size(withAttributes: titleAttrs)
        let iconSide: CGFloat = 22
        let paddingH: CGFloat = 10
        let gap: CGFloat = 8
        let height: CGFloat = 34
        let width = ceil(paddingH + iconSide + gap + min(titleSize.width, 220) + paddingH + 2)
        let size = NSSize(width: width, height: height)

        let image = NSImage(size: size, flipped: false) { rect in
            let pillRect = rect.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: pillRect, xRadius: 9, yRadius: 9)

            let fill = isDark
                ? NSColor(calibratedRed: 0.14, green: 0.14, blue: 0.15, alpha: 0.94)
                : NSColor(calibratedWhite: 0.97, alpha: 0.95)
            fill.setFill()
            path.fill()

            let stroke = isDark
                ? NSColor.white.withAlphaComponent(0.22)
                : NSColor.black.withAlphaComponent(0.14)
            stroke.setStroke()
            path.lineWidth = 1
            path.stroke()

            let iconRect = NSRect(
                x: paddingH,
                y: (rect.height - iconSide) / 2,
                width: iconSide,
                height: iconSide
            )
            self.hostApp.icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)

            let textRect = NSRect(
                x: paddingH + iconSide + gap,
                y: (rect.height - titleSize.height) / 2,
                width: min(titleSize.width, 220),
                height: titleSize.height
            )
            (self.hostApp.displayName as NSString).draw(in: textRect, withAttributes: titleAttrs)
            return true
        }
        image.isTemplate = false
        return image
    }
}
