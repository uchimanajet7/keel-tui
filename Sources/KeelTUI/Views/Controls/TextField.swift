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
        var placeholder: TerminalTextCells
        var placeholderColor: Color
        var action: (String) -> Void

        private var draft: Binding<String>?
        private var text = ""
        private var cells = TerminalTextCells("")
        private var anchor = 0
        private var caret = 0
        // A terminal can deliver a grapheme in fragments. Its insertion boundary may
        // temporarily lie inside the grapheme formed with the unchanged suffix.
        private var insertionByteOffset: Int?
        private var firstColumn = 0
        private var lastPointerColumn: Int?
        private var selection: Range<Int> { min(anchor, caret)..<max(anchor, caret) }

        init(placeholder: String, placeholderColor: Color, action: @escaping (String) -> Void) {
            self.placeholder = TerminalTextCells(placeholder)
            self.placeholderColor = placeholderColor
            self.action = action
        }

        func synchronize(_ binding: Binding<String>?) {
            draft = binding
            guard let value = binding?.wrappedValue, !value.utf8.elementsEqual(text.utf8) else { return }
            insertionByteOffset = nil
            text = value
            cells = TerminalTextCells(value)
            caret = value.count
            anchor = caret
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
            let column = cells.column(atCharacterOffset: caret)
            firstColumn = max(0, min(firstColumn, cells.width + 1 - width))
            firstColumn = min(firstColumn, column)
            if column - firstColumn >= width { firstColumn = column - width + 1 }
            if cells.glyph(at: firstColumn)?.continuation == true { firstColumn += 1 }
        }

        private func replaceSelection(with replacement: String) {
            let range: Range<String.Index>
            if let insertionByteOffset, selection.isEmpty {
                let index = text.utf8.index(text.utf8.startIndex, offsetBy: insertionByteOffset)
                range = index..<index
            } else {
                let lower = text.index(text.startIndex, offsetBy: selection.lowerBound)
                let upper = text.index(lower, offsetBy: selection.count)
                range = lower..<upper
            }
            let prefix = String(text.unicodeScalars[..<range.lowerBound]) + replacement
            text = prefix + String(text.unicodeScalars[range.upperBound...])
            cells = TerminalTextCells(text)
            insertionByteOffset = prefix.utf8.count
            caret = prefix.count
            anchor = caret
            draft?.wrappedValue = text
            revealCaret()
            layer.invalidate()
        }

        override func handleEvent(_ char: Character) {
            switch char {
            case "\n":
                insertionByteOffset = nil
                action(text)
                guard draft == nil else { return }
                anchor = 0
                caret = text.count
                replaceSelection(with: "")
            case ASCII.DEL:
                insertionByteOffset = nil
                if selection.isEmpty { anchor = max(0, caret - 1) }
                replaceSelection(with: "")
            default:
                replaceSelection(with: String(char))
            }
        }

        override func handlePaste(_ value: String) {
            // Keep a single editable line. Never interpret pasted control bytes as terminal commands.
            let replacement = value.map { character -> String in
                if character.isNewline || character == "\t" { return " " }
                if character.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { return "" }
                return String(character)
            }.joined()
            replaceSelection(with: replacement)
        }

        override func addPointerRegions(to layout: inout ControlPointerLayout, frame: TerminalFrame, clip: TerminalFrame) {
            layout.map.add(ControlPointerTarget(control: self), in: clip)
        }

        override func cancelPointer() { lastPointerColumn = nil }

        override func handlePointer(_ gesture: TerminalPointerGesture<ControlPointerTarget>, at point: TerminalPoint, origin: TerminalPoint) {
            let column = point.relative(to: origin).column
            let width = layer.frame.size.width.intValue
            // Outside the left edge, extend by a whole Character even if its last cell is wide.
            let offset = column < 0
                ? max(0, cells.insertionOffset(atColumn: firstColumn) - 1)
                : cells.insertionOffset(atColumn: firstColumn + min(column, width))
            switch gesture {
            case .press:
                insertionByteOffset = nil
                root.window?.focus(self)
                anchor = offset
                lastPointerColumn = point.column
            case .drag:
                guard point.column != lastPointerColumn || !(0..<width).contains(column) else { return }
                lastPointerColumn = point.column
            case .release:
                // Revealing the caret can move the viewport underneath a stationary pointer.
                let previous = lastPointerColumn
                lastPointerColumn = nil
                guard point.column != previous else { return }
            case .wheel: return
            }
            caret = offset
            revealCaret()
            layer.invalidate()
        }

        override func cell(at position: Position) -> Cell? {
            guard position.line == 0 else { return nil }
            let column = position.column.intValue + firstColumn
            let display = text.isEmpty ? placeholder : cells
            let glyph = display.glyph(at: column)
            let atCaret = column == cells.column(atCharacterOffset: caret) ||
                (glyph?.continuation == true && glyph?.index == caret)
            return Cell(char: glyph?.character ?? " ", isContinuation: glyph?.continuation ?? false,
                        foregroundColor: text.isEmpty ? placeholderColor : .default,
                        attributes: CellAttributes(underline: isFirstResponder && atCaret,
                                                   inverted: isFirstResponder && !text.isEmpty && glyph.map { selection.contains($0.index) } == true))
        }

        override var selectable: Bool { true }

        override func becomeFirstResponder() {
            super.becomeFirstResponder()
            layer.invalidate()
        }

        override func resignFirstResponder() {
            super.resignFirstResponder()
            insertionByteOffset = nil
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
