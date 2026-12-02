import Foundation

/// An application action carried through presentation and wrapping.
public struct TerminalBindingAction: Equatable {
    public var id: String
    public var isEnabled: Bool
    public init(id: String, isEnabled: Bool = true) {
        self.id = id
        self.isEnabled = isEnabled
    }
}

public struct TerminalActionRegion: Equatable {
    public let action: TerminalBindingAction
    public let frame: TerminalFrame
}

public struct TerminalStyledTextSegment: Equatable {
    public var text: String
    public var style: TerminalStyle
    public var action: TerminalBindingAction?

    public init(_ text: String, style: TerminalStyle = .plain) {
        self.init(text, style: style, action: nil)
    }

    public init(_ text: String, style: TerminalStyle = .plain, action: TerminalBindingAction?) {
        self.text = text
        self.style = style
        self.action = action
    }
}

public enum TerminalTextWrapPolicy: Equatable, Sendable {
    /// Prefer whitespace boundaries and hard-wrap tokens that have no usable boundary.
    case wordBoundary
}

public struct TerminalTextHit: Equatable {
    public let sourceLine: Int
    /// Offsets in Swift Characters within the original input line, including embedded newlines.
    public let characterRange: Range<Int>
    public let frame: TerminalFrame
}

public struct TerminalWrappedLine: Equatable {
    public let line: TerminalModalLine
    public let sourceLine: Int
    public let characterRange: Range<Int>
    /// Width of the synthetic continuation indent in display cells.
    public let indentWidth: Int

    /// Map a visible cell back to the complete source character and its painted cells.
    public func hit(at point: TerminalPoint, in frame: TerminalFrame) -> TerminalTextHit? {
        hit(at: point, in: frame, clippedTo: frame)
    }

    /// Keep the row's text origin when a canvas or parent shows only part of the row.
    public func hit(at point: TerminalPoint, in frame: TerminalFrame, clippedTo clip: TerminalFrame) -> TerminalTextHit? {
        let visible = frame.intersection(clip)
        guard visible.contains(point), point.line == frame.line else { return nil }
        let cells = TerminalTextCells(line.text)
        let column = point.column - frame.column
        guard column >= indentWidth, let glyph = cells.glyph(at: column) else { return nil }
        let indentCount = cells.characters.count - characterRange.count
        let index = characterRange.lowerBound + glyph.index - indentCount
        let start = cells.column(atCharacterOffset: glyph.index)
        let width = TerminalDisplayWidth.width(of: glyph.character)
        let glyphFrame = TerminalFrame(column: frame.column + start, line: point.line, width: width, height: 1)
        guard characterRange.contains(index), glyphFrame.intersection(visible) == glyphFrame else { return nil }
        return TerminalTextHit(sourceLine: sourceLine, characterRange: index..<index + 1, frame: glyphFrame)
    }
}

public enum TerminalTextLayout {
    private struct StyledCharacter {
        let character: Character
        let style: TerminalStyle
        let action: TerminalBindingAction?
    }

    public static func wrap(
        _ text: String, width: Int, style: TerminalStyle = .plain, continuationIndent: String = "",
        policy: TerminalTextWrapPolicy = .wordBoundary
    ) -> [TerminalModalLine] {
        wrap([TerminalModalLine(text: text, style: style, continuationIndent: continuationIndent)], width: width, policy: policy)
    }

    public static func wrap(_ lines: [TerminalModalLine], width: Int,
                            policy: TerminalTextWrapPolicy = .wordBoundary) -> [TerminalModalLine] {
        wrapWithSource(lines, width: width, policy: policy).map(\.line)
    }

    /// Keep original line and Character ranges while wrapping, including repeated text and empty lines.
    public static func wrapWithSource(_ lines: [TerminalModalLine], width: Int,
                                      policy: TerminalTextWrapPolicy = .wordBoundary) -> [TerminalWrappedLine] {
        var result: [TerminalWrappedLine] = []
        for (source, line) in lines.enumerated() {
            let segments = line.segments
            var segment = 0, segmentEnd = segments.first?.text.utf8.count ?? 0
            var byte = 0, start = 0, index = 0
            var characters: [StyledCharacter] = []
            var emptyStyle = line.style
            // A style boundary can bisect a grapheme. Its leading scalar supplies the style and action.
            for character in line.text {
                while byte >= segmentEnd, segment + 1 < segments.count {
                    segment += 1
                    segmentEnd += segments[segment].text.utf8.count
                }
                let run = segments[segment]
                if character == "\r" || character == "\n" || character == "\r\n" {
                    appendRows(characters, source: source, start: start, width: width, line: line,
                               emptyStyle: emptyStyle, into: &result)
                    start = index + 1
                    characters.removeAll(keepingCapacity: true)
                    emptyStyle = run.style
                } else {
                    characters.append(StyledCharacter(character: character, style: run.style, action: run.action))
                }
                byte += String(character).utf8.count
                index += 1
            }
            appendRows(characters, source: source, start: start, width: width, line: line,
                       emptyStyle: emptyStyle, into: &result)
        }
        return result
    }

    private static func appendRows(_ characters: [StyledCharacter], source: Int, start: Int, width: Int,
                                   line: TerminalModalLine, emptyStyle: TerminalStyle, into result: inout [TerminalWrappedLine]) {
        guard width > 0, !characters.isEmpty else {
            result.append(TerminalWrappedLine(line: TerminalModalLine(text: "", style: characters.first?.style ?? emptyStyle),
                                              sourceLine: source, characterRange: start..<start, indentWidth: 0))
            return
        }
        let indent = TerminalDisplayWidth.truncate(line.continuationIndent, toWidth: width - 1)
        let indentWidth = TerminalDisplayWidth.width(of: indent)
        var first = 0
        while first < characters.count {
            let prefix = first == 0 ? 0 : indentWidth
            var fit = first, used = prefix
            var lastBreak: Int?, sawWord = false
            while fit < characters.count {
                let character = characters[fit].character
                let size = TerminalDisplayWidth.width(of: character)
                if used + size > width { break }
                if character.isWhitespace {
                    if sawWord { lastBreak = fit }
                } else { sawWord = true }
                used += size
                fit += 1
            }
            if fit == first { fit += 1 }
            var end = fit, next = fit
            if fit < characters.count {
                if sawWord && characters[fit].character.isWhitespace { lastBreak = fit }
                if let boundary = lastBreak {
                    end = boundary
                    next = boundary
                    while next < characters.count && characters[next].character.isWhitespace { next += 1 }
                }
            }
            var segments: [TerminalStyledTextSegment] = []
            if first > 0 && !indent.isEmpty {
                segments.append(TerminalStyledTextSegment(indent, style: line.continuationIndentStyle))
            }
            for unit in characters[first..<end] {
                if let i = segments.indices.last, segments[i].style == unit.style, segments[i].action == unit.action {
                    segments[i].text.append(unit.character)
                } else {
                    segments.append(TerminalStyledTextSegment(String(unit.character), style: unit.style, action: unit.action))
                }
            }
            result.append(TerminalWrappedLine(line: TerminalModalLine(segments: segments), sourceLine: source,
                                              characterRange: (start + first)..<(start + end), indentWidth: prefix))
            first = next
        }
    }
}

extension TerminalScrollLayout {
    func textHit(at point: TerminalPoint, rows: [TerminalWrappedLine]) -> TerminalTextHit? {
        guard let index = visibleIndex(at: point), rows.indices.contains(index) else { return nil }
        let row = TerminalFrame(column: contentFrame.column, line: point.line, width: contentFrame.width, height: 1)
        return rows[index].hit(at: point, in: row, clippedTo: visibleFrame)
    }
}
