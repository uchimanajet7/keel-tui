import Foundation

@MainActor
class Renderer {
    var layer: Layer

    /// Even though we only redraw invalidated parts of the screen, terminal
    /// drawing is currently still slow, as it involves moving the cursor
    /// position and printing a character there.
    /// This cache stores the screen content to see if printing is necessary.
    private var cache: [[Cell?]] = []
    /// Cells where composition or clipping removed part of a wide glyph in the last paint.
    private(set) var clippedGlyphCells: Set<TerminalPoint> = []

    /// The current cursor position, which might need to be updated before
    /// printing.
    private var currentPosition: Position?
    private let write: (String) -> Void

    private var currentForegroundColor: Color? = nil
    private var currentBackgroundColor: Color? = nil

    private var currentAttributes = CellAttributes()

    weak var application: Application?

    init(layer: Layer, write: @escaping (String) -> Void = { FileHandle.standardOutput.write(Data($0.utf8)) }) {
        self.write = write
        self.layer = layer
        setCache()
    }

    /// Draw only the invalidated part of the layer.
    func update() {
        if let invalidated = layer.invalidated {
            draw(rect: invalidated)
            layer.invalidated = nil
        }
    }

    func setCache() {
        currentPosition = nil
        clippedGlyphCells.removeAll(keepingCapacity: true)
        cache = .init(repeating: .init(repeating: nil, count: layer.frame.size.width.intValue), count: layer.frame.size.height.intValue)
    }

    /// Draw a specific area, or the entire layer if the area is nil.
    func draw(rect: Rect? = nil) {
        if rect == nil { layer.invalidated = nil }
        let rect = rect ?? Rect(position: .zero, size: layer.frame.size)
        let width = layer.frame.size.width.intValue, height = layer.frame.size.height.intValue
        let top = max(0, rect.minLine.intValue), bottom = min(height - 1, rect.maxLine.intValue)
        // Damage to either half of a wide glyph also invalidates its neighbor.
        let left = max(0, rect.minColumn.intValue - 1), right = min(width - 1, rect.maxColumn.intValue + 1)
        guard top <= bottom, left <= right else { return }
        for line in top...bottom {
            for column in left...right {
                let position = Position(column: Extended(column), line: Extended(line))
                let point = TerminalPoint(column: column, line: line)
                if !clippedGlyphCells.isEmpty { clippedGlyphCells.remove(point) }
                guard let painted = layer.paintedCell(at: position) else { continue }
                var cell = painted.cell
                if cell.isContinuation || TerminalDisplayWidth.width(of: cell.char) == 2 {
                    let adjacent = column + (cell.isContinuation ? -1 : 1)
                    let neighbor = (0..<width).contains(adjacent)
                        ? layer.paintedCell(at: Position(column: Extended(adjacent), line: position.line)) : nil
                    if neighbor?.source != painted.source || neighbor?.cell.char != cell.char ||
                        neighbor?.cell.isContinuation == cell.isContinuation {
                        clippedGlyphCells.insert(point)
                        cell.char = " "
                        cell.isContinuation = false
                    }
                }
                drawPixel(cell, at: position)
            }
        }
    }

    private func drawPixel(_ cell: Cell, at position: Position) {
        guard position.column >= 0, position.line >= 0, position.column < layer.frame.size.width, position.line < layer.frame.size.height else {
            return
        }
        if cache[position.line.intValue][position.column.intValue] != cell {
            cache[position.line.intValue][position.column.intValue] = cell
            guard !cell.isContinuation else { return }
            if self.currentPosition != position {
                write(EscapeSequence.moveTo(position))
                self.currentPosition = position
            }
            if self.currentForegroundColor != cell.foregroundColor {
                write(cell.foregroundColor.foregroundEscapeSequence)
                self.currentForegroundColor = cell.foregroundColor
            }
            let backgroundColor = cell.backgroundColor ?? .default
            if self.currentBackgroundColor != backgroundColor {
                write(backgroundColor.backgroundEscapeSequence)
                self.currentBackgroundColor = backgroundColor
            }
            self.updateAttributes(cell.attributes)
            write(String(cell.char))
            self.currentPosition?.column += Extended(TerminalDisplayWidth.width(of: cell.char))
        }
    }

    private func updateAttributes(_ attributes: CellAttributes) {
        if currentAttributes.bold != attributes.bold || currentAttributes.dim != attributes.dim {
            // SGR 22 resets both bold and dim, so restore the complete intensity state.
            write(EscapeSequence.disableBold)
            if attributes.bold { write(EscapeSequence.enableBold) }
            if attributes.dim { write(EscapeSequence.enableDim) }
        }
        if currentAttributes.italic != attributes.italic {
            if attributes.italic { write(EscapeSequence.enableItalic) }
            else { write(EscapeSequence.disableItalic) }
        }
        if currentAttributes.underline != attributes.underline {
            if attributes.underline { write(EscapeSequence.enableUnderline) }
            else { write(EscapeSequence.disableUnderline) }
        }
        if currentAttributes.strikethrough != attributes.strikethrough {
            if attributes.strikethrough { write(EscapeSequence.enableStrikethrough) }
            else { write(EscapeSequence.disableStrikethrough) }
        }
        if currentAttributes.inverted != attributes.inverted {
            if attributes.inverted { write(EscapeSequence.enableInverted) }
            else { write(EscapeSequence.disableInverted) }
        }
        currentAttributes = attributes
    }

}
