import AppKit
import SwiftUI

struct BoostCodeEditor: NSViewRepresentable {
    let language: BoostCode
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let tv = BoostTextView(frame: .zero)
        tv.isRichText = false
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        scroll.documentView = tv
        tv.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 21
        style.maximumLineHeight = 21
        tv.defaultParagraphStyle = style
        tv.typingAttributes[.paragraphStyle] = style
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.backgroundColor = NSColor(white: 0.985, alpha: 1)
        tv.textColor = .black
        tv.insertionPointColor = .black
        tv.textContainerInset = NSSize(width: 38, height: 10)
        tv.textContainer?.lineFragmentPadding = 0
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let tv = view.documentView as? BoostTextView else { return }
        tv.save = { text = $0 }
        if tv.language != language || tv.string != text {
            tv.language = language
            tv.string = text
            tv.refresh()
        }
    }
}

/// Keep presentation out of the stored source, the undo stack and the pasteboard.
private final class BoostTextView: NSTextView {
    var language = BoostCode.css
    var save: (String) -> Void = { _ in }
    private var choices: [String] = []
    private var selected = 0
    private let menuView = NSScrollView()
    private var lineStarts = [0]
    private var swatches: [(range: NSRange, color: BoostCode.CSSColor)] = []
    private weak var picker: NSView?
    private var hoverArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func didChangeText() {
        super.didChangeText()
        save(string)
        refresh()
        if !hasMarkedText(), selectedRange().length == 0, !isUndoingOrRedoing { suggest() }
    }

    private var isUndoingOrRedoing: Bool {
        undoManager?.isUndoing == true || undoManager?.isRedoing == true
    }

    func refresh() {
        dismissSuggestions()
        picker?.removeFromSuperview()
        let source = string as NSString
        lineStarts = [0]
        var offset = 0
        while offset < source.length {
            offset = NSMaxRange(source.lineRange(for: NSRange(location: offset, length: 0)))
            if offset < source.length || source.character(at: offset - 1) == 10 { lineStarts.append(offset) }
        }
        gutter.needsDisplay = true
        guard let layoutManager, let textStorage, !hasMarkedText() else { return }
        let range = NSRange(location: 0, length: source.length)
        let spans = language.spans(string)
        // Reserve room beside the literal without inserting attachments in the CSS.
        textStorage.beginEditing()
        if !swatches.isEmpty { textStorage.removeAttribute(.kern, range: range) }
        swatches = spans.compactMap { span in
            guard span.kind == .hex, span.range.location > 0,
                  let color = BoostCode.CSSColor(source.substring(with: span.range)) else { return nil }
            let before = source.rangeOfComposedCharacterSequence(at: span.range.location - 1)
            guard !source.substring(with: before).contains(where: \.isNewline) else { return nil }
            textStorage.addAttribute(.kern, value: 15, range: before)
            return (span.range, color)
        }
        textStorage.endEditing()
        typingAttributes.removeValue(forKey: .kern)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        for span in spans {
            let color: NSColor
            switch span.kind {
            case .property: color = NSColor(hex: "#0000FF")
            case .keyword: color = NSColor(hex: language == .css ? "#E00000" : "#0000FF")
            case .selector: color = NSColor(hex: "#E00000")
            case .string: color = NSColor(hex: "#A31515")
            case .comment: color = NSColor(hex: "#008000")
            case .number: color = NSColor(hex: "#098658")
            case .hex: continue
            }
            layoutManager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: span.range)
        }
    }

    override var textContainerOrigin: NSPoint { NSPoint(x: 68, y: 10) }

    private func swatchRect(_ range: NSRange) -> NSRect {
        guard let layoutManager, let textContainer, NSMaxRange(range) <= (textStorage?.length ?? 0) else { return .zero }
        let glyph = layoutManager.glyphIndexForCharacter(at: range.location)
        let r = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        return NSRect(x: textContainerOrigin.x + r.minX - 13, y: textContainerOrigin.y + r.midY - 5.5, width: 11, height: 11)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !swatches.isEmpty, let layoutManager, let textContainer else { return }
        let visible = layoutManager.glyphRange(forBoundingRect: dirtyRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
            .insetBy(dx: -15, dy: 0), in: textContainer)
        let characters = layoutManager.characterRange(forGlyphRange: visible, actualGlyphRange: nil)
        for (range, color) in swatches {
            if range.location >= NSMaxRange(characters) { break }
            if NSMaxRange(range) <= characters.location { continue }
            let rect = swatchRect(range)
            guard dirtyRect.intersects(rect) else { continue }
            NSColor(hex: color.rgb).withAlphaComponent(color.opacity).setFill()
            rect.fill()
            NSColor.black.setStroke()
            NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard !swatches.isEmpty, !hasMarkedText() else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let picker, picker.frame.insetBy(dx: -12, dy: -10).contains(point) { return }
        picker?.removeFromSuperview()
        let index = characterIndexForInsertion(at: NSPoint(x: point.x + 8, y: point.y))
        guard let (range, color) = swatches.first(where: { abs($0.range.location - index) <= 1 && swatchRect($0.range).contains(point) }) else { return }
        dismissSuggestions()
        let rect = swatchRect(range)
        let view = NSHostingView(rootView: BoostCodeColorPicker(color: color) { [weak self] value in
            guard let self, self.picker != nil else { return }
            self.replaceToken(value, in: range)
        })
        let size = view.fittingSize
        let x = min(rect.maxX + 2, visibleRect.maxX - size.width - 16)
        let y = rect.maxY + size.height + 6 < visibleRect.maxY ? rect.maxY + 6 : rect.minY - size.height - 6
        view.frame = NSRect(origin: NSPoint(x: x, y: y), size: size)
        addSubview(view)
        picker = view
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === hoverArea { picker?.removeFromSuperview() }
    }

    override func scrollWheel(with event: NSEvent) {
        dismissSuggestions()
        picker?.removeFromSuperview()
        super.scrollWheel(with: event)
    }

    private final class Gutter: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) { (superview as? BoostTextView)?.drawNumbers(dirtyRect) }
    }

    private let gutter = Gutter()
    override func layout() {
        super.layout()
        if gutter.superview == nil { addSubview(gutter) }
        gutter.frame = NSRect(x: 0, y: 0, width: 52, height: bounds.height)
    }

    private func drawNumbers(_ dirtyRect: NSRect) {
        guard let layoutManager, let font else { return }
        let cursor = selectedRange().location
        for (i, start) in lineStarts.enumerated() {
            let rect = start == textStorage?.length ? layoutManager.extraLineFragmentRect :
                layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: start), effectiveRange: nil)
            let y = textContainerOrigin.y + rect.minY
            if y > dirtyRect.maxY { break }
            if y + 21 < dirtyRect.minY { continue }
            let active = cursor >= start && (i + 1 == lineStarts.count || cursor < lineStarts[i + 1])
            let number = String(i + 1) as NSString
            let ink = active ? NSColor(hex: "#237893") : NSColor.gray
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
            number.draw(at: NSPoint(x: 41 - number.size(withAttributes: attributes).width, y: y + 1), withAttributes: attributes)
        }
    }

    override func mouseDown(with event: NSEvent) {
        picker?.removeFromSuperview()
        dismissSuggestions()
        super.mouseDown(with: event)
        gutter.needsDisplay = true
    }

    override func resignFirstResponder() -> Bool {
        picker?.removeFromSuperview()
        dismissSuggestions()
        return super.resignFirstResponder()
    }

    private func dismissSuggestions() {
        menuView.removeFromSuperview()
        choices = []
    }

    private var preceding: String { (string as NSString).substring(to: selectedRange().location) }

    private func suggest() {
        guard let scroll = enclosingScrollView, let window else { return }
        let source = preceding
        choices = language.suggestions(source)
        guard !choices.isEmpty else { return }
        selected = 0
        let caret = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        let rect = scroll.convert(window.convertFromScreen(caret), from: nil)
        let width = min(430, scroll.bounds.width - 12)
        guard width > 2 else { return }
        let height = CGFloat(min(choices.count, 12)) * 21 + 2
        let x = max(0, min(rect.minX - 28, scroll.bounds.width - width - 16))
        let below = rect.maxY + 2
        let y = below + height <= scroll.bounds.height ? below : max(0, rect.minY - height - 2)
        menuView.frame = NSRect(x: x, y: y, width: width, height: height)
        menuView.hasVerticalScroller = true
        menuView.borderType = .lineBorder
        let list = FlippedView(frame: NSRect(x: 0, y: 0, width: width - 2, height: CGFloat(choices.count) * 21))
        let image = suggestionIcon()
        for (i, value) in choices.enumerated() {
            let button = NSButton(title: value, target: self, action: #selector(choose(_:)))
            button.image = image
            button.imagePosition = .imageLeading
            button.imageScaling = .scaleProportionallyDown
            button.isBordered = false
            button.alignment = .left
            button.font = font
            button.tag = i
            button.wantsLayer = true
            button.frame = NSRect(x: 0, y: CGFloat(i) * 21, width: width - 2, height: 21)
            list.addSubview(button)
        }
        menuView.documentView = list
        scroll.addSubview(menuView)
        highlight()
    }

    /// Give both languages the same icon column without adding spaces to the completion.
    private func suggestionIcon() -> NSImage? {
        let name = language == .js ? "chevron.left.forwardslash.chevron.right" : "wrench"
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium)) else { return nil }
        let icon = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { bounds in
            let size = symbol.size
            symbol.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                        from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        icon.isTemplate = true
        return icon
    }

    private func highlight(previous: Int? = nil) {
        guard let list = menuView.documentView else { return }
        let prefix = language.prefix(preceding)
        for case let button as NSButton in list.subviews {
            if let previous, button.tag != previous && button.tag != selected { continue }
            let active = button.tag == selected
            button.contentTintColor = active ? .white : NSColor(white: 0.38, alpha: 1)
            let title = NSMutableAttributedString(string: choices[button.tag], attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                .foregroundColor: active ? NSColor.white : NSColor(white: 0.12, alpha: 1)
            ])
            let match = (title.string as NSString).range(of: prefix, options: .caseInsensitive)
            if match.location != NSNotFound {
                title.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .bold),
                                     .foregroundColor: NSColor(hex: active ? "#9CDCFE" : "#0066BF")], range: match)
            }
            button.attributedTitle = title
            button.layer?.backgroundColor = (active ? NSColor(hex: "#0060C0") : NSColor(white: 0.95, alpha: 1)).cgColor
            if active { list.scrollToVisible(button.frame) }
        }
    }

    @objc private func choose(_ button: NSButton) { accept(button.tag) }

    /// Undoing a picker drag or completion should restore the characters typed just before it.
    private func replaceToken(_ value: String, in range: NSRange) {
        breakUndoCoalescing()
        insertText(value, replacementRange: range)
        breakUndoCoalescing()
        dismissSuggestions()
    }

    private func accept(_ index: Int) {
        guard choices.indices.contains(index) else { return }
        let source = preceding
        let length = language.prefix(source).utf16.count
        let range = NSRange(location: selectedRange().location - length, length: length)
        let declaration = source.split(omittingEmptySubsequences: false) { $0 == ";" || $0 == "{" }.last
        let suffix = (string as NSString).substring(from: NSMaxRange(range))
        let property = language == .css && declaration?.contains(":") == false && !suffix.hasPrefix(":")
        let value = choices[index]
        replaceToken(value + (property ? ": ;" : ""), in: range)
        if property {
            setSelectedRange(NSRange(location: range.location + value.utf16.count + 2, length: 0))
            suggest()
        }
    }

    override func keyDown(with event: NSEvent) {
        if let picker {
            picker.removeFromSuperview()
            if event.keyCode == 53 { return }
        }
        if event.keyCode == 49, event.modifierFlags.contains(.control), !hasMarkedText(), selectedRange().length == 0 {
            dismissSuggestions()
            suggest()
            return
        }
        if !choices.isEmpty {
            switch event.keyCode {
            case 125, 126:
                let previous = selected
                selected = (selected + (event.keyCode == 125 ? 1 : -1) + choices.count) % choices.count
                highlight(previous: previous)
                return
            case 36, 48, 76: accept(selected); return
            case 53: dismissSuggestions(); return
            default: dismissSuggestions()
            }
        }
        if !hasMarkedText(), selectedRange().length == 0, event.modifierFlags.intersection([.command, .control]).isEmpty {
            let at = selectedRange().location
            let next = (string as NSString).substring(from: at).first
            let typed = event.characters ?? ""
            if let close = ["{": "}", "(": ")", "[": "]"][typed], next == nil || next?.isWhitespace == true {
                insertText(typed + close, replacementRange: selectedRange())
                setSelectedRange(NSRange(location: at + 1, length: 0))
                return
            }
            if typed.count == 1, "}]);".contains(typed), next == typed.first {
                setSelectedRange(NSRange(location: at + 1, length: 0))
                return
            }
            if event.keyCode == 36 && !event.modifierFlags.contains(.option) {
                let line = preceding.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
                let indent = String(line.prefix(while: { $0.isWhitespace }))
                let opening = line.last == "{"
                let lead = "\n" + indent + (opening ? "  " : "")
                insertText(lead + (opening && next == "}" ? "\n" + indent : ""), replacementRange: selectedRange())
                setSelectedRange(NSRange(location: at + lead.utf16.count, length: 0))
                return
            }
        }
        super.keyDown(with: event)
        gutter.needsDisplay = true
    }
}
