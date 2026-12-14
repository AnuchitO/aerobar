import AppKit

/// Draws every visible workspace side by side inside ONE status item, so
/// macOS treats them as a single menu-bar item and nothing can ever land
/// between two numbers. Each workspace gets an equal-width "slot"; this
/// view does its own drawing, click, hover, tooltip and accessibility
/// handling per slot.
final class WorkspaceStripView: NSView {
    struct Content: Equatable {
        var names: [String] = []
        var activeName: String?
        var isReachable = false
        var slotWidth: CGFloat = 0
        var fontSize: CGFloat = 13
        /// Side of the active badge, before clamping to the bar height.
        var badgeSide: CGFloat = 23
    }

    var onSelect: (String) -> Void = { _ in }

    var content = Content() {
        didSet {
            guard content != oldValue else { return }
            needsDisplay = true
            rebuildSlotInfo()
        }
    }

    private var hoveredIndex: Int? {
        didSet { if hoveredIndex != oldValue { needsDisplay = true } }
    }

    private var pressedIndex: Int? {
        didSet { if pressedIndex != oldValue { needsDisplay = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        rebuildSlotInfo()
    }

    private func slotRect(_ index: Int) -> NSRect {
        NSRect(x: CGFloat(index) * content.slotWidth, y: 0, width: content.slotWidth, height: bounds.height)
    }

    private func slotIndex(for event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return content.names.indices.first { slotRect($0).contains(point) }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        for (index, name) in content.names.enumerated() {
            let slot = slotRect(index)
            let isActive = content.isReachable && name == content.activeName

            NSGraphicsContext.saveGraphicsState()
            // A slot narrower than the badge clips it rather than letting
            // it spill into its neighbour.
            NSBezierPath(rect: slot).addClip()

            drawWash(in: slot, isActive: isActive, index: index)
            if isActive {
                drawBadge(name, in: slot)
            } else {
                let color: NSColor = content.isReachable ? .secondaryLabelColor : .tertiaryLabelColor
                let font = NSFont.monospacedDigitSystemFont(ofSize: content.fontSize, weight: .regular)
                draw(name, centeredIn: slot, font: font, color: color)
            }

            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Faint translucent wash for hover (inactive slots only) and a
    /// stronger one while the mouse button is held down.
    private func drawWash(in slot: NSRect, isActive: Bool, index: Int) {
        let alpha: CGFloat
        if pressedIndex == index {
            alpha = 0.15
        } else if hoveredIndex == index && !isActive {
            alpha = 0.07
        } else {
            return
        }
        NSColor.labelColor.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: slot.insetBy(dx: 2, dy: 3), xRadius: 4, yRadius: 4).fill()
    }

    /// A white rounded square with the character drawn to fill it, matching
    /// macOS's own Input Source (language) menu-bar glyph.
    private func drawBadge(_ name: String, in slot: NSRect) {
        let side = max(12, min(bounds.height - 4, content.badgeSide))
        let rect = NSRect(x: slot.midX - side / 2, y: slot.midY - side / 2, width: side, height: side)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()

        let font = NSFont.monospacedDigitSystemFont(ofSize: side * 0.62, weight: .bold)
        draw(name, centeredIn: rect, font: font, color: .black)
    }

    private func draw(_ text: String, centeredIn rect: NSRect, font: NSFont, color: NSColor) {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let size = string.size()
        string.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    // MARK: - Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseEntered(with event: NSEvent) {
        hoveredIndex = slotIndex(for: event)
    }

    override func mouseMoved(with event: NSEvent) {
        hoveredIndex = slotIndex(for: event)
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
    }

    override func mouseDown(with event: NSEvent) {
        // Cmd-drag is how the user moves menu-bar items; leave it to AppKit.
        guard !event.modifierFlags.contains(.command) else {
            super.mouseDown(with: event)
            return
        }
        pressedIndex = slotIndex(for: event)
    }

    /// Like a button: fires only if released over the slot it was pressed on.
    override func mouseUp(with event: NSEvent) {
        defer { pressedIndex = nil }
        guard let index = pressedIndex, index == slotIndex(for: event),
              content.names.indices.contains(index) else { return }
        onSelect(content.names[index])
    }

    // MARK: - Tooltips and accessibility

    private func toolTip(for name: String) -> String {
        content.isReachable ? "Switch to AeroSpace workspace \(name)" : "AeroSpace is not reachable"
    }

    private func rebuildSlotInfo() {
        removeAllToolTips()
        var elements: [SlotAccessibilityElement] = []
        for (index, name) in content.names.enumerated() {
            addToolTip(slotRect(index), owner: self, userData: nil)

            let element = SlotAccessibilityElement()
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel(toolTip(for: name))
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(slotRect(index))
            element.onPress = { [weak self] in self?.onSelect(name) }
            elements.append(element)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityChildren(elements)
    }
}

extension WorkspaceStripView: NSViewToolTipOwner {
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let index = content.names.indices.first(where: { slotRect($0).contains(point) }) else { return "" }
        return toolTip(for: content.names[index])
    }
}

private final class SlotAccessibilityElement: NSAccessibilityElement {
    var onPress: () -> Void = {}

    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}
