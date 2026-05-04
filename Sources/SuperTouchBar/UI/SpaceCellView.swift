import Cocoa

/// Touch Bar custom cell.
///
/// IMPORTANT: must be an NSButton (not a plain NSView) — Touch Bar input lands
/// as direct-touch NSTouch events that flow through NSButton's internal touch
/// handling. NSView.mouseDown does not fire (mouse events ≠ direct touch),
/// and NSClickGestureRecognizer attached to a plain NSView also does not
/// receive Touch Bar taps in NSCustomTouchBarItem context. Confirmed in this
/// project after testing both paths. MTMR/Pock follow the same pattern.
///
/// Active highlight is rendered via `layer.backgroundColor` instead of an
/// NSButton bezel so we can use the system accent color directly.
final class SpaceCellView: NSButton {
    private var clickHandler: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true

        // Strip the default bezel so our layer background shows through.
        isBordered = false
        bezelStyle = .rounded
        imagePosition = .imageLeft
        imageScaling = .scaleProportionallyDown
        imageHugsTitle = true
        font = NSFont.systemFont(ofSize: 12, weight: .medium)
        title = ""

        target = self
        action = #selector(handleClick)
    }

    required init?(coder: NSCoder) { fatalError("not implemented") }

    // NSButton's intrinsicContentSize varies with content kind:
    //   text-only  (desktop "1")     → ~14×16
    //   image+text (fullscreen)      → ~80×22
    //   image-only (tile composite)  → ~52×22
    // That gave the three cell types visibly different heights and uneven
    // margins. Force a uniform 28pt height across all kinds.
    //
    // Horizontal padding is split:
    //   - single-app fullscreen (icon + label) is information-dense (the
    //     app name already eats width); use tight margins (3pt total)
    //   - other kinds (tile composite, desktop label-only) use breathing
    //     room (12pt total)
    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        let uniformHeight: CGFloat = 28
        let minWidth: CGFloat = 36
        let isSingleAppFullscreen = (imagePosition == .imageLeft && image != nil)
        let horizontalPadding: CGFloat = isSingleAppFullscreen ? 1 : 12
        let contentWidth = base.width >= 0 ? base.width : 0
        return NSSize(
            width: max(contentWidth + horizontalPadding, minWidth),
            height: uniformHeight
        )
    }

    @objc private func handleClick() {
        clickHandler?()
    }

    func configure(
        icon: NSImage?,
        text: String,
        active: Bool,
        onClick: @escaping () -> Void
    ) {
        // Don't override `image.size` here — IconResolver sets 22×22 for
        // single icons and a wider intrinsic size for composite (tile) icons.
        image = icon

        if text.isEmpty && icon != nil {
            // Image-only cells (e.g. tile with composite icon, no label).
            imagePosition = .imageOnly
            attributedTitle = NSAttributedString(string: "")
        } else {
            imagePosition = .imageLeft
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: active ? NSColor.white : NSColor.labelColor,
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            ]
            attributedTitle = NSAttributedString(string: text, attributes: attrs)
        }

        // Disable implicit CALayer animations so the highlight flips instantly
        // on Mission Control space switch — no fade-in lag.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = active
            ? NSColor.controlAccentColor.cgColor
            : NSColor(white: 0.20, alpha: 0.85).cgColor
        CATransaction.commit()

        clickHandler = onClick
        needsDisplay = true
    }
}
