import Foundation

public struct TextField: View, PrimitiveView {
    public let placeholder: String?
    public let action: (String) -> Void
    private let draft: Binding<String>?

    @Environment(\.placeholderColor) private var placeholderColor: Color

    public init(placeholder: String? = nil, action: @escaping (String) -> Void) {
        self.placeholder = placeholder
        self.action = action
        self.draft = nil
    }

    /// Edits a caller-owned draft across the available width. The caller can validate
    /// or clear the draft on submit, or share the same action with an adjacent button.
    public init(text: Binding<String>, placeholder: String? = nil, onSubmit: @escaping () -> Void) {
        self.placeholder = placeholder
        self.draft = text
        self.action = { _ in onSubmit() }
    }

    static var size: Int? { 1 }

    func buildNode(_ node: Node) {
        setupEnvironmentProperties(node: node)
        let control = TextFieldControl(placeholder: placeholder ?? "", placeholderColor: placeholderColor, action: action)
        control.synchronize(draft)
        node.control = control
    }

    func updateNode(_ node: Node) {
        setupEnvironmentProperties(node: node)
        node.view = self
        let control = node.control as! TextFieldControl
        control.action = action
        control.synchronize(draft)
        control.placeholder = TerminalTextCells(placeholder ?? "")
        control.placeholderColor = placeholderColor
        control.layer.invalidate()
    }

    private class TextFieldControl: Control {
        private struct PointerHit {
            let point: TerminalPoint
            let origin: TerminalPoint
            let firstColumn: Int
            let character: Int?
        }

        var placeholder: TerminalTextCells
        var placeholderColor: Color
        var action: (String) -> Void

        private var draft: Binding<String>?
        private var selection = TerminalTextSelection()
        private var cells = TerminalTextCells("")
        private var draftRevision = 0
        private var firstColumn = 0
        private var clippedGlyphCells: Set<TerminalPoint> = []
        private var lastPointer: PointerHit?
        private var clickBeforeScroll: PointerHit?

        init(placeholder: String, placeholderColor: Color, action: @escaping (String) -> Void) {
            self.placeholder = TerminalTextCells(placeholder)
            self.placeholderColor = placeholderColor
            self.action = action
        }

        func synchronize(_ binding: Binding<String>?) {
            draft = binding
            guard let value = binding?.wrappedValue, selection.synchronize(value) else { return }
            draftRevision += 1
            cancelPointer()
            cells = TerminalTextCells(value)
            revealCaret()
        }

        override func size(proposedSize: Size) -> Size {
            if draft != nil { return Size(width: max(1, proposedSize.width), height: 1) }
            let ideal = Extended(max(cells.width, placeholder.width) + 1)
            return Size(width: min(ideal, max(1, proposedSize.width)), height: 1)
        }

        override func layout(size: Size) {
            super.layout(size: size)
            revealCaret()
        }

        private func revealCaret() {
            let width = max(1, layer.frame.size.width.intValue)
            let forward = selection.caret > selection.anchor
            // Keep the moving end of a selection visible, including both cells of its last glyph.
            let start = cells.column(atCharacterOffset: forward ? selection.caret - 1 : selection.caret)
            let end = cells.column(atCharacterOffset: selection.caret) - (forward ? 1 : 0)
            firstColumn = max(0, min(firstColumn, cells.width + 1 - width))
            firstColumn = min(firstColumn, start)
            if end - firstColumn >= width { firstColumn = end - width + 1 }
            if cells.glyph(at: firstColumn)?.continuation == true { firstColumn += 1 }
        }

        private func publishEdit() {
            cells = TerminalTextCells(selection.text)
            draft?.wrappedValue = selection.text
            revealCaret()
            layer.invalidate()
        }

        override func handleEvent(_ char: Character) {
            switch char {
            case "\n":
                selection.endInsertion()
                action(selection.text)
                guard draft == nil else { return }
                selection = TerminalTextSelection()
            case ASCII.DEL:
                selection.deleteBackward()
            default:
                selection.replaceSelection(with: String(char))
            }
            publishEdit()
        }

        override func handlePaste(_ value: String) {
            // Keep a single editable line. Never interpret pasted control bytes as terminal commands.
            let replacement = value.map { character -> String in
                if character.isNewline || character == "\t" { return " " }
                if character.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { return "" }
                return String(character)
            }.joined()
            selection.replaceSelection(with: replacement)
            publishEdit()
        }

        override func addPointerRegions(to layout: inout ControlPointerLayout, frame: TerminalFrame, clip: TerminalFrame) {
            clippedGlyphCells = layout.clippedGlyphCells
            layout.map.add(ControlPointerTarget(control: self, identity: draftRevision), in: clip)
        }

        override func cancelPointer() {
            lastPointer = nil
            clickBeforeScroll = nil
        }

        private func insertionOffset(at column: Int, width: Int) -> Int {
            if column < 0 { return max(0, cells.insertionOffset(atColumn: firstColumn) - 1) }
            if column >= width {
                let edge = cells.insertionOffset(atColumn: firstColumn + width)
                return max(edge, min(cells.characters.count, selection.caret + 1))
            }
            return cells.insertionOffset(atColumn: firstColumn + column)
        }

        override func handlePointer(_ gesture: TerminalPointerGesture<ControlPointerTarget>, clickCount: Int?,
                                    at point: TerminalPoint, origin: TerminalPoint) {
            let column = point.relative(to: origin).column
            let width = layer.frame.size.width.intValue
            let offset = insertionOffset(at: column, width: width)
            let visible = (0..<width).contains(column) && !clippedGlyphCells.contains(point)
            let character = visible ? cells.characterOffset(atColumn: firstColumn + column) : nil
            let hit = PointerHit(point: point, origin: origin, firstColumn: firstColumn, character: character)
            switch gesture {
            case .press:
                root.window?.focus(self)
                selection.placeCaret(at: offset)
                lastPointer = hit
            case .drag:
                guard point.column != lastPointer?.point.column || !(0..<width).contains(column) else { return }
                selection.extend(to: offset)
                lastPointer = hit
            case .release:
                // Revealing the caret can move the viewport underneath a stationary pointer.
                let stationary = point.column == lastPointer?.point.column
                let released = stationary ? lastPointer ?? hit : hit
                lastPointer = nil
                if clickCount == 1 {
                    if !stationary {
                        selection.placeCaret(at: offset)
                        revealCaret()
                        layer.invalidate()
                    }
                    // Compare viewports after the caret has been revealed, even when it moved on release.
                    clickBeforeScroll = released.firstColumn != firstColumn ? released : nil
                    return
                }
                let first = clickBeforeScroll
                clickBeforeScroll = nil
                let word = first?.point == point && first?.origin == origin ? first?.character : released.character
                if clickCount == 2, let word {
                    selection.selectWord(at: word)
                } else if !stationary {
                    if clickCount == nil { selection.extend(to: offset) }
                    else { selection.placeCaret(at: offset) }
                } else { return }
            case .wheel: return
            }
            revealCaret()
            layer.invalidate()
        }

        override func cell(at position: Position) -> Cell? {
            guard position.line == 0 else { return nil }
            let column = position.column.intValue + firstColumn
            let empty = selection.text.isEmpty
            let display = empty ? placeholder : cells
            let glyph = display.glyph(at: column)
            let atCaret = column == cells.column(atCharacterOffset: selection.caret) ||
                (glyph?.continuation == true && glyph?.index == selection.caret)
            return Cell(char: glyph?.character ?? " ", isContinuation: glyph?.continuation ?? false,
                        foregroundColor: empty ? placeholderColor : .default,
                        attributes: CellAttributes(underline: isFirstResponder && atCaret,
                                                   inverted: isFirstResponder && !empty && glyph.map { selection.range.contains($0.index) } == true))
        }

        override var selectable: Bool { true }

        override func becomeFirstResponder() {
            super.becomeFirstResponder()
            layer.invalidate()
        }

        override func resignFirstResponder() {
            super.resignFirstResponder()
            selection.endInsertion()
            layer.invalidate()
        }
    }
}

extension EnvironmentValues {
    public var placeholderColor: Color {
        get { self[PlaceholderColorEnvironmentKey.self] }
        set { self[PlaceholderColorEnvironmentKey.self] = newValue }
    }
}

private struct PlaceholderColorEnvironmentKey: EnvironmentKey {
    static var defaultValue: Color { .default }
}
