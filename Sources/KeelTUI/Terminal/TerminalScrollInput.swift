/// Regions of a vertical scrolling surface. All coordinates are display cells.
public enum TerminalScrollTarget: Hashable, Sendable {
    case content, before, after, pageBefore, pageAfter, thumb, both

    /// The change committed by a click on a direction arrow or on the track.
    public var movement: TerminalScrollMovement? {
        switch self {
        case .before: .units(-1)
        case .after: .units(1)
        case .pageBefore: .pages(-1)
        case .pageAfter: .pages(1)
        default: nil
        }
    }
}

public extension TerminalWheelDirection {
    var verticalMovement: TerminalScrollMovement? {
        switch self {
        case .up: .units(-1)
        case .down: .units(1)
        default: nil
        }
    }
}

extension TerminalScrollLayout {
    func translated(column: Int, line: Int) -> Self {
        func move(_ frame: TerminalFrame) -> TerminalFrame {
            TerminalFrame(column: frame.column + column, line: frame.line + line, width: frame.width, height: frame.height)
        }
        return Self(scrollbar: scrollbar, contentFrame: move(contentFrame), spacingFrame: move(spacingFrame),
                    scrollbarFrame: move(scrollbarFrame), visibleFrame: move(visibleFrame), state: state, tableColumns: tableColumns)
    }
}

public extension TerminalScrollLayout {
    func frame(forVisibleIndex index: Int) -> TerminalFrame? {
        guard visibleRowRange.contains(index) else { return nil }
        return TerminalFrame(column: contentFrame.column, line: contentFrame.line + (index - state.offset),
                             width: contentFrame.width, height: 1).intersection(visibleFrame)
    }

    /// An item or display-row index for a cell inside the visible content range.
    func visibleIndex(at point: TerminalPoint) -> Int? {
        guard visibleFrame.contains(point), contentFrame.contains(point) else { return nil }
        let row = point.line - contentFrame.line
        guard row < state.visibleRange.count else { return nil }
        return state.offset + row
    }
}

public extension TerminalHitMap {
    /// Register a drawn scroll surface before its interactive children. Blank gutters,
    /// missing arrows and clipped areas do not acquire targets.
    mutating func addScrollLayout(_ layout: TerminalScrollLayout,
                                  clippedTo clip: TerminalFrame? = nil, scope: ID? = nil,
                                  id: (TerminalScrollTarget) -> ID) {
        let scrollbar = layout.scrollbar
        let visible = clip.map { layout.visibleFrame.intersection($0) } ?? layout.visibleFrame
        add(id(.content), in: layout.contentFrame, clippedTo: visible, input: .wheel, scope: scope)
        block(layout.gutterFrame.intersection(visible), scope: scope)
        let bar = layout.scrollbarFrame
        guard !bar.isEmpty, scrollbar.visibility == .whenNeeded, layout.state.isScrollable else { return }
        let geometry = TerminalScrollbarGeometry(state: layout.state, length: bar.height)
        func addRows(_ rows: Range<Int>, as part: TerminalScrollTarget) {
            guard !rows.isEmpty else { return }
            let glyph = scrollbar.glyph(for: part)
            guard glyph != " ", TerminalDisplayWidth.width(of: glyph) == 1 else { return }
            let frame = TerminalFrame(column: bar.column, line: bar.line + rows.lowerBound,
                                      width: bar.width, height: rows.count)
            add(id(part), in: frame, clippedTo: visible, input: part == .both ? .wheel : .both, scope: scope)
        }
        if let first = scrollbar.part(at: 0, length: bar.height, state: layout.state, geometry: geometry) {
            addRows(0..<1, as: first)
        }
        if bar.height > 1, let last = scrollbar.part(at: bar.height - 1, length: bar.height,
                                                     state: layout.state, geometry: geometry) {
            addRows(bar.height - 1..<bar.height, as: last)
        }
        addRows(geometry.trackRange.lowerBound..<geometry.thumbRange.lowerBound, as: .pageBefore)
        addRows(geometry.thumbRange, as: .thumb)
        addRows(geometry.thumbRange.upperBound..<geometry.trackRange.upperBound, as: .pageAfter)
    }
}

/// Captures the exact initial offset and grab position. Pass the pointer line even outside the bar.
public struct TerminalScrollbarDrag {
    private let initialLayout: TerminalScrollLayout
    private let startLine: Int
    private let grabbedCell: Int
    private let offsetWithinRow: Int

    public init?(at point: TerminalPoint, layout: TerminalScrollLayout) {
        let bar = layout.scrollbarFrame
        let geometry = TerminalScrollbarGeometry(state: layout.state, length: bar.height)
        let glyph = layout.scrollbar.style.thumb
        guard layout.scrollbar.visibility == .whenNeeded, glyph != " ", TerminalDisplayWidth.width(of: glyph) == 1,
              layout.visibleFrame.contains(point), bar.contains(point),
              geometry.thumbRange.contains(point.line - bar.line) else { return nil }
        initialLayout = layout
        startLine = point.line
        grabbedCell = point.line - bar.line - geometry.thumbRange.lowerBound
        let row = geometry.thumbRange.lowerBound - geometry.trackRange.lowerBound
        let travel = geometry.trackRange.count - geometry.thumbRange.count
        offsetWithinRow = travel == 0 ? 0 : layout.state.offset - Self.firstOffset(
            for: row, travel: travel, maximum: layout.state.maximumOffset)
    }

    public func offset(at line: Int) -> Int {
        offset(at: line, in: initialLayout)
    }

    /// Use the latest painted layout when the content or viewport changes during the drag.
    public func offset(at line: Int, in layout: TerminalScrollLayout) -> Int {
        let bar = layout.scrollbarFrame
        let maximum = layout.state.maximumOffset
        if line == startLine, bar == initialLayout.scrollbarFrame,
           layout.state.contentLength == initialLayout.state.contentLength,
           layout.state.viewportLength == initialLayout.state.viewportLength {
            return initialLayout.state.offset
        }
        let geometry = TerminalScrollbarGeometry(state: layout.state, length: bar.height)
        let travel = geometry.trackRange.count - geometry.thumbRange.count
        guard travel > 0 else { return layout.state.offset }
        let relative = line.subtractingReportingOverflow(bar.line)
        if relative.overflow { return line < bar.line ? 0 : maximum }
        let grabbed = min(grabbedCell, geometry.thumbRange.count - 1)
        let pointerRow = min(max(0, relative.partialValue), bar.height)
        let row = pointerRow - geometry.trackRange.lowerBound - grabbed
        if row <= 0 { return 0 }
        if row >= travel { return maximum }
        let lower = Self.firstOffset(for: row, travel: travel, maximum: maximum)
        let next = Self.firstOffset(for: row + 1, travel: travel, maximum: maximum)
        return lower + min(offsetWithinRow, max(0, next - lower - 1))
    }

    // Multiple content offsets can paint the same thumb row.
    private static func firstOffset(for row: Int, travel: Int, maximum: Int) -> Int {
        maximum - TerminalScrollbarGeometry.scale(travel - row, by: maximum, over: travel)
    }
}
