import Foundation

public struct Text: View, PrimitiveView {
    private var text: String?
    
    private var _attributedText: Any?
    
    @available(macOS 12, *)
    private var attributedText: AttributedString? { _attributedText as? AttributedString }
    
    @Environment(\.foregroundColor) private var foregroundColor: Color
    @Environment(\.bold) private var bold: Bool
    @Environment(\.italic) private var italic: Bool
    @Environment(\.underline) private var underline: Bool
    @Environment(\.strikethrough) private var strikethrough: Bool
    
    public init(_ text: String) {
        self.text = text
    }
    
    @available(macOS 12, *)
    public init(_ attributedText: AttributedString) {
        self._attributedText = attributedText
    }
    
    static var size: Int? { 1 }
    
    func buildNode(_ node: Node) {
        setupEnvironmentProperties(node: node)
        node.control = TextControl(
            text: text,
            attributedText: _attributedText,
            foregroundColor: foregroundColor,
            bold: bold,
            italic: italic,
            underline: underline,
            strikethrough: strikethrough
        )
    }
    
    func updateNode(_ node: Node) {
        setupEnvironmentProperties(node: node)
        node.view = self
        let control = node.control as! TextControl
        control.setText(text, attributed: _attributedText)
        control.foregroundColor = foregroundColor
        control.bold = bold
        control.italic = italic
        control.underline = underline
        control.strikethrough = strikethrough
        control.layer.invalidate()
    }
    
    private class TextControl: Control {
        var cells: TerminalTextCells

        var _attributedText: Any?
        
        @available(macOS 12, *)
        var attributedText: AttributedString? { _attributedText as? AttributedString }
        
        var foregroundColor: Color
        var bold: Bool
        var italic: Bool
        var underline: Bool
        var strikethrough: Bool
        
        init(
            text: String?,
            attributedText: Any?,
            foregroundColor: Color,
            bold: Bool,
            italic: Bool,
            underline: Bool,
            strikethrough: Bool
        ) {
            self.cells = TerminalTextCells(text ?? (attributedText as? AttributedString).map { String($0.characters) } ?? "")
            self._attributedText = attributedText
            self.foregroundColor = foregroundColor
            self.bold = bold
            self.italic = italic
            self.underline = underline
            self.strikethrough = strikethrough
        }
        
        func setText(_ text: String?, attributed: Any?) {
            _attributedText = attributed
            cells = TerminalTextCells(text ?? attributedText.map { String($0.characters) } ?? "")
        }

        override func size(proposedSize: Size) -> Size {
            return Size(width: Extended(cells.width), height: 1)
        }
        
        override func cell(at position: Position) -> Cell? {
            guard position.line == 0 else { return nil }
            guard let glyph = cells.glyph(at: position.column.intValue) else { return .init(char: " ") }
            if #available(macOS 12, *), let attributedText {
                let characters = attributedText.characters
                let i = characters.index(characters.startIndex, offsetBy: glyph.index)
                let char = attributedText[i ..< characters.index(after: i)]
                let cellAttributes = CellAttributes(
                    bold: char.bold ?? bold,
                    italic: char.italic ?? italic,
                    underline: char.underline ?? underline,
                    strikethrough: char.strikethrough ?? strikethrough,
                    inverted: char.inverted ?? false
                )
                return Cell(
                    char: glyph.character, isContinuation: glyph.continuation,
                    foregroundColor: char.foregroundColor ?? foregroundColor,
                    backgroundColor: char.backgroundColor,
                    attributes: cellAttributes
                )
            }
            return Cell(char: glyph.character, isContinuation: glyph.continuation,
                        foregroundColor: foregroundColor,
                        attributes: CellAttributes(bold: bold, italic: italic, underline: underline, strikethrough: strikethrough))
        }
    }
}
