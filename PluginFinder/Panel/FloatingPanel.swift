import AppKit

/// A Spotlight-style panel: floats above the DAW and takes keyboard input
/// without activating PluginFinder, so the DAW stays the active app.
final class FloatingPanel: NSPanel {
    var onResignKey: (() -> Void)?
    var onCancel: (() -> Void)?
    /// A letter pressed with ⌘ alone; true when it was used. Handled here because the focused text
    /// field keeps these from SwiftUI.
    var onCommand: ((String) -> Bool)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        isOpaque = false
        backgroundColor = .clear
        minSize = NSSize(width: 480, height: 280)
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { standardWindowButton($0)?.isHidden = true }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Makes the first editable text field first responder, laying out the content first
    /// so the field exists the first time the panel is shown.
    func focusSearchField() {
        contentView?.layoutSubtreeIfNeeded()
        if let field = contentView.flatMap(Self.firstEditableTextField) {
            makeFirstResponder(field)
        }
    }

    private static func firstEditableTextField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap(firstEditableTextField).first
    }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased(), onCommand?(key) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
