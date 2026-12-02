import Foundation

public struct TerminalListRow: Equatable {
    public var index: Int
    public var text: String
    public var isSelected: Bool

    public init(index: Int, text: String, isSelected: Bool) {
        self.index = index
        self.text = text
        self.isSelected = isSelected
    }
}

/// Caller-owned single-row items with independent selection and viewing positions.
public struct TerminalSelectableList: Equatable {
    /// Item text; drawing clips each item to one row at the usable content width.
    public var rows: [String]
    /// The selected item index; call `revealSelection()` after assigning it to reveal it.
    public var selectedIndex: Int
    /// The first viewed item, normalized and saved when measuring or moving.
    public var scrollOffset: Int
    /// Indicator configuration; each list item occupies one unwrapped display row.
    public var scrollbar: TerminalScrollbar
    private var viewportHeight = 0
    private var selectionNeedsReveal = true

    /// Creates a list; a nonzero initial selection is revealed unless an offset was supplied.
    public init(rows: [String], selectedIndex: Int = 0, scrollOffset: Int = 0,
                scrollbar: TerminalScrollbar = TerminalScrollbar()) {
        self.rows = rows
        self.selectedIndex = rows.isEmpty ? 0 : min(max(0, selectedIndex), rows.count - 1)
        self.scrollOffset = max(0, scrollOffset)
        self.scrollbar = scrollbar
        self.selectionNeedsReveal = selectedIndex != 0 && scrollOffset == 0
    }

    /// Moves selection using the most recently measured viewport, or the supplied frame.
    public mutating func handle(_ key: TerminalKey, in frame: TerminalFrame? = nil) {
        if let frame { _ = layout(in: frame) }
        switch key {
        case .arrowDown:
            moveSelection(by: 1)
        case .arrowUp:
            moveSelection(by: -1)
        case .home:
            moveToStart()
        case .end:
            moveToEnd()
        case .pageDown:
            moveSelection(by: viewportHeight)
        case .pageUp:
            moveSelection(by: -viewportHeight)
        case .character(let character) where character == "j":
            moveSelection(by: 1)
        case .character(let character) where character == "k":
            moveSelection(by: -1)
        default:
            break
        }
    }

    /// Moves selection without wrapping, and reveals the resulting selected item.
    public mutating func moveSelection(by delta: Int) {
        var selection = TerminalScrollState(contentLength: rows.count, viewportLength: 1, offset: selectedIndex)
        selection.move(.units(delta))
        selectedIndex = selection.offset
        revealSelection()
    }

    /// Selects and reveals the first item.
    public mutating func moveToStart() {
        selectedIndex = 0
        revealSelection()
    }

    /// Selects and reveals the last item.
    public mutating func moveToEnd() {
        selectedIndex = max(0, rows.count - 1)
        revealSelection()
    }

    /// Slices single-row items and saves the normalized offset for the next input.
    public mutating func visibleRows(height: Int) -> [TerminalListRow] {
        let state = resolve(height: height)
        return state.visibleRange.map {
            TerminalListRow(index: $0, text: rows[$0], isSelected: $0 == selectedIndex)
        }
    }

    /// Normalizes and saves the viewing position without changing selection.
    public mutating func normalizedScrollOffset(height: Int) -> Int {
        resolve(height: height).offset
    }

    /// Resolves the content frame and viewport in single-row item units.
    public mutating func layout(in frame: TerminalFrame) -> TerminalScrollLayout {
        var layout = scrollbar.layout(in: frame, contentLength: rows.count, offset: scrollOffset)
        layout.state = resolve(height: layout.state.viewportLength)
        return layout
    }

    /// Moves only the viewing position, leaving the selected item unchanged.
    public mutating func scroll(_ movement: TerminalScrollMovement, in frame: TerminalFrame? = nil) {
        selectionNeedsReveal = false
        var state = frame.map { layout(in: $0).state } ?? resolve(height: viewportHeight)
        state.move(movement)
        scrollOffset = state.offset
    }

    /// Explicitly requests that the selected row become visible.
    public mutating func revealSelection() {
        selectionNeedsReveal = true
        _ = resolve(height: viewportHeight)
    }

    /// Marks the selected item with `›` and styles its entire content row, including trailing space.
    /// The marker column and its gap shrink first to leave room for a two-cell character.
    /// Row strings and indices do not include the marker. The scrollbar and its spacing stay separate.
    /// `background` is the normal surface color, independent of row and selection styles.
    @discardableResult
    public mutating func draw(on canvas: inout TerminalCanvas, frame: TerminalFrame,
                              style: TerminalStyle = .plain,
                              selectedStyle: TerminalStyle = TerminalStyle(isReversed: true),
                              background: Color? = nil) -> TerminalScrollLayout {
        let layout = layout(in: frame).clipped(to: canvas.bounds)
        canvas.clear(frame: frame, style: TerminalStyle(background: background))
        let content = layout.contentFrame
        let markerWidth = min(2, max(0, content.width - 2))
        for index in layout.visibleRowRange {
            let text = rows[index].split(maxSplits: 1, omittingEmptySubsequences: false,
                                         whereSeparator: { $0.isNewline }).first.map(String.init) ?? ""
            let isSelected = index == selectedIndex
            let itemStyle = isSelected ? selectedStyle : style
            let rowStyle = itemStyle.background(itemStyle.background ?? background)
            let line = content.line + (index - layout.state.offset)
            if isSelected {
                canvas.clear(frame: TerminalFrame(column: content.column, line: line, width: content.width, height: 1),
                             style: rowStyle)
                canvas.draw("›", column: content.column, line: line, maxWidth: markerWidth, style: rowStyle)
            }
            canvas.draw(text, column: content.column + markerWidth, line: line,
                        maxWidth: content.width - markerWidth, style: rowStyle)
        }
        scrollbar.draw(on: &canvas, layout: layout, background: background)
        return layout
    }

    private mutating func resolve(height: Int) -> TerminalScrollState {
        viewportHeight = max(0, height)
        selectedIndex = min(max(0, selectedIndex), max(0, rows.count - 1))
        var state = TerminalScrollState(contentLength: rows.count, viewportLength: viewportHeight, offset: scrollOffset)
        if selectionNeedsReveal, viewportHeight > 0 {
            if !rows.isEmpty { state.move(.reveal(selectedIndex ..< selectedIndex + 1)) }
            selectionNeedsReveal = false
        }
        scrollOffset = state.offset
        return state
    }
}

/// Wrapped text and the shared layout used to slice and draw it.
public struct TerminalTextViewportLayout: Equatable {
    /// All display rows after wrapping at the final content width.
    public var wrappedLines: [String] { sourceRows.map { $0.line.text } }
    public let sourceRows: [TerminalWrappedLine]
    /// Content/spacing/scrollbar geometry and the normalized display-row state.
    public internal(set) var scroll: TerminalScrollLayout
    /// The wrapped rows within the visible content area.
    public var visibleLines: [String] { sourceRows[scroll.visibleRowRange].map { $0.line.text } }

    public func textHit(at point: TerminalPoint) -> TerminalTextHit? {
        scroll.textHit(at: point, rows: sourceRows)
    }
}

/// A caller-owned viewport that wraps plain text or slices already laid-out rows.
public struct TerminalTextViewport: Equatable {
    /// Logical input lines for frame-based wrapping, or display rows for height-only slicing.
    public var lines: [String]
    /// The first display row, normalized and saved when measuring or moving.
    public var scrollOffset: Int
    /// Indicator, gutter, and content spacing for frame-based wrapping and drawing.
    public var scrollbar: TerminalScrollbar
    private var viewportHeight = 0
    private var lastFrame: TerminalFrame?

    /// Creates a viewport; measure or draw it before requesting viewport-sized movement.
    public init(lines: [String], scrollOffset: Int = 0, scrollbar: TerminalScrollbar = TerminalScrollbar()) {
        self.lines = lines
        self.scrollOffset = max(0, scrollOffset)
        self.scrollbar = scrollbar
    }

    /// Appends content without automatically following its end.
    public mutating func append(_ line: String) {
        lines.append(line)
    }

    /// Applies navigation after resolving the current content and viewport dimensions.
    /// Pass a frame on resize; otherwise the most recent measurement is reused.
    public mutating func handle(_ key: TerminalKey, in frame: TerminalFrame? = nil) {
        if let frame { _ = layout(in: frame) }
        switch key {
        case .arrowDown:
            scroll(by: 1)
        case .arrowUp:
            scroll(by: -1)
        case .home:
            scroll(.start)
        case .end:
            scroll(.end)
        case .pageDown:
            scroll(.pages(1))
        case .pageUp:
            scroll(.pages(-1))
        case .character(let character) where character == "j":
            scroll(by: 1)
        case .character(let character) where character == "k":
            scroll(by: -1)
        default:
            break
        }
    }

    /// Moves by display rows using the last measured viewport.
    public mutating func scroll(by delta: Int) {
        scroll(.units(delta))
    }

    /// Moves in display rows using the last measurement, optionally resolving a new frame first.
    public mutating func scroll(_ movement: TerminalScrollMovement, in frame: TerminalFrame? = nil) {
        var state: TerminalScrollState
        if let frame = frame ?? lastFrame {
            state = layout(in: frame).scroll.state
        } else {
            state = TerminalScrollState(contentLength: lines.count, viewportLength: viewportHeight, offset: scrollOffset)
        }
        state.move(movement)
        scrollOffset = state.offset
    }

    /// Moves to the end of already laid-out rows, replacing any remembered wrapped frame.
    public mutating func scrollToBottom(height: Int) {
        _ = visibleLines(height: height)
        scroll(.end)
    }

    /// Slices already laid-out rows without wrapping and saves the normalized offset.
    public mutating func visibleLines(height: Int) -> [String] {
        lastFrame = nil
        viewportHeight = max(0, height)
        let state = TerminalScrollState(contentLength: lines.count, viewportLength: viewportHeight, offset: scrollOffset)
        scrollOffset = state.offset
        return Array(lines[state.visibleRange])
    }

    /// Allocates the scrollbar and spacing before wrapping at the final content width.
    public mutating func layout(in frame: TerminalFrame) -> TerminalTextViewportLayout {
        var wrapped: [TerminalWrappedLine] = []
        let input = lines.map { TerminalModalLine(text: $0) }
        let layout = scrollbar.layout(in: frame, offset: scrollOffset) { width in
            wrapped = TerminalTextLayout.wrapWithSource(input, width: width)
            return wrapped.count
        }
        lastFrame = frame
        viewportHeight = layout.state.viewportLength
        scrollOffset = layout.state.offset
        return TerminalTextViewportLayout(sourceRows: wrapped, scroll: layout)
    }

    /// Draws wrapped rows and the indicator without overlapping the content.
    /// `background` fills the normal surface; `style` applies to the text only.
    @discardableResult
    public mutating func draw(on canvas: inout TerminalCanvas, frame: TerminalFrame,
                              style: TerminalStyle = .plain, background: Color? = nil) -> TerminalTextViewportLayout {
        var layout = layout(in: frame)
        layout.scroll = layout.scroll.clipped(to: canvas.bounds)
        canvas.clear(frame: frame, style: TerminalStyle(background: background))
        let content = layout.scroll.contentFrame
        for index in layout.scroll.visibleRowRange {
            let line = content.line + (index - layout.scroll.state.offset)
            canvas.draw(layout.sourceRows[index].line.text, column: content.column, line: line,
                        maxWidth: content.width, style: style.background(style.background ?? background))
        }
        scrollbar.draw(on: &canvas, layout: layout.scroll, background: background)
        return layout
    }
}

public struct TerminalFocusCoordinator: Equatable {
    public var sections: [TerminalPaneID]
    public var activeSection: TerminalPaneID

    public init(sections: [TerminalPaneID], activeSection: TerminalPaneID? = nil) {
        self.sections = sections
        self.activeSection = activeSection ?? sections.first ?? TerminalPaneID(rawValue: "")
    }

    public mutating func handle(_ key: TerminalKey) -> Bool {
        guard key == .tab else { return false }
        activateNextSection()
        return true
    }

    public mutating func activateNextSection() {
        guard !sections.isEmpty else { return }
        guard let index = sections.firstIndex(of: activeSection) else {
            activeSection = sections[0]
            return
        }
        activeSection = sections[(index + 1) % sections.count]
    }

    public mutating func activatePreviousSection() {
        guard !sections.isEmpty else { return }
        guard let index = sections.firstIndex(of: activeSection) else {
            activeSection = sections[0]
            return
        }
        activeSection = sections[index == 0 ? sections.count - 1 : index - 1]
    }
}

public struct TerminalStatusBarItem: Equatable {
    /// Set an ID to associate this item with an application action.
    public var actionID: String?
    public var showsWhenDisabled: Bool
    public var shortcut: String
    public var label: String
    public var compactLabel: String?
    public var retentionPriority: Int
    public var isVisible: Bool
    public var isEnabled: Bool
    public var shortcutStyle: TerminalStyle?
    public var labelStyle: TerminalStyle?

    public init(
        shortcut: String, label: String, compactLabel: String? = nil, retentionPriority: Int = 0,
        isVisible: Bool = true, isEnabled: Bool = true, shortcutStyle: TerminalStyle? = nil,
        labelStyle: TerminalStyle? = nil
    ) {
        self.init(shortcut: shortcut, label: label, compactLabel: compactLabel, retentionPriority: retentionPriority,
                  isVisible: isVisible, isEnabled: isEnabled, shortcutStyle: shortcutStyle, labelStyle: labelStyle,
                  actionID: nil)
    }

    public init(
        shortcut: String,
        label: String,
        compactLabel: String? = nil,
        retentionPriority: Int = 0,
        isVisible: Bool = true,
        isEnabled: Bool = true,
        shortcutStyle: TerminalStyle? = nil,
        labelStyle: TerminalStyle? = nil,
        actionID: String?,
        showsWhenDisabled: Bool = false
    ) {
        self.actionID = actionID
        self.showsWhenDisabled = showsWhenDisabled
        self.shortcut = shortcut
        self.label = label
        self.compactLabel = compactLabel
        self.retentionPriority = retentionPriority
        self.isVisible = isVisible
        self.isEnabled = isEnabled
        self.shortcutStyle = shortcutStyle
        self.labelStyle = labelStyle
    }
}

public struct TerminalStatusBar: Equatable {
    private struct ResolvedItem {
        var item: TerminalStatusBarItem
        var label: String

        var width: Int {
            TerminalDisplayWidth.width(of: item.shortcut) + 1 + TerminalDisplayWidth.width(of: label)
        }
    }

    private struct ResolvedLayout {
        var items: [ResolvedItem]

        var content: String {
            guard !items.isEmpty else { return "" }
            return " " + items.map { "\($0.item.shortcut) \($0.label)" }.joined(separator: "  ") + " "
        }
    }

    public var items: [TerminalStatusBarItem]
    public var shortcutStyle: TerminalStyle
    public var labelStyle: TerminalStyle
    public var backgroundStyle: TerminalStyle

    public init(
        items: [TerminalStatusBarItem],
        shortcutStyle: TerminalStyle = .plain,
        labelStyle: TerminalStyle = .plain,
        backgroundStyle: TerminalStyle = .plain
    ) {
        self.items = items
        self.shortcutStyle = shortcutStyle
        self.labelStyle = labelStyle
        self.backgroundStyle = backgroundStyle
    }

    public func text(width: Int) -> String {
        guard width > 0 else { return "" }
        return TerminalDisplayWidth.padRight(resolvedLayout(width: width).content, toWidth: width)
    }

    private struct Run {
        let text: String
        let style: TerminalStyle
        let frame: TerminalFrame
        let action: TerminalBindingAction?
    }

    private func runs(in frame: TerminalFrame) -> [Run] {
        guard !frame.isEmpty else { return [] }
        var column = frame.column + 1
        var runs: [Run] = []
        for resolved in resolvedLayout(width: frame.width).items {
            let item = resolved.item
            let action = item.actionID.map { TerminalBindingAction(id: $0, isEnabled: item.isEnabled) }
            func append(_ text: String, style: TerminalStyle) {
                let width = TerminalDisplayWidth.width(of: text)
                let region = TerminalFrame(column: column, line: frame.line, width: width, height: 1)
                runs.append(Run(text: text, style: style, frame: region, action: action))
                column += width
            }
            append(item.shortcut, style: item.shortcutStyle ?? shortcutStyle)
            column += 1
            append(resolved.label, style: item.labelStyle ?? labelStyle)
            column += 2
        }
        return runs
    }

    /// Measure shortcut and label cells in the supplied frame. Padding and separators have no action.
    public func actionRegions(in frame: TerminalFrame) -> [TerminalActionRegion] {
        runs(in: frame).compactMap { run in
            guard let action = run.action, !run.frame.isEmpty else { return nil }
            return TerminalActionRegion(action: action, frame: run.frame)
        }
    }

    public func draw(on canvas: inout TerminalCanvas, frame: TerminalFrame) {
        _ = drawWithActionRegions(on: &canvas, frame: frame)
    }

    /// Draw the bar and return the shortcut and label cells that fit on this canvas.
    public func drawWithActionRegions(on canvas: inout TerminalCanvas, frame: TerminalFrame) -> [TerminalActionRegion] {
        guard !frame.isEmpty else { return [] }
        canvas.draw(String(repeating: " ", count: frame.width), column: frame.column,
                    line: frame.line, maxWidth: frame.width, style: backgroundStyle)
        return runs(in: frame).compactMap { run in
            let painted = canvas.draw(run.text, in: run.frame, style: run.style)
            guard let action = run.action, let painted else { return nil }
            return TerminalActionRegion(action: action, frame: painted)
        }
    }

    private func resolvedLayout(width: Int) -> ResolvedLayout {
        guard width > 0 else { return ResolvedLayout(items: []) }

        let candidates = items.filter { $0.isVisible && ($0.isEnabled || $0.showsWhenDisabled) }
        guard !candidates.isEmpty else { return ResolvedLayout(items: []) }

        var labels = candidates.map(\.label)
        var retained = Array(repeating: true, count: candidates.count)
        let overflowOrder = candidates.indices.sorted { lhs, rhs in
            if candidates[lhs].retentionPriority == candidates[rhs].retentionPriority {
                return lhs > rhs
            }
            return candidates[lhs].retentionPriority < candidates[rhs].retentionPriority
        }

        func measuredWidth() -> Int {
            let indices = candidates.indices.filter { retained[$0] }
            guard !indices.isEmpty else { return 0 }
            let itemWidth = indices.reduce(0) { partial, index in
                partial
                    + TerminalDisplayWidth.width(of: candidates[index].shortcut)
                    + 1
                    + TerminalDisplayWidth.width(of: labels[index])
            }
            return 2 + itemWidth + max(0, indices.count - 1) * 2
        }

        if measuredWidth() > width {
            for index in overflowOrder {
                guard let compactLabel = candidates[index].compactLabel else { continue }
                guard TerminalDisplayWidth.width(of: compactLabel) < TerminalDisplayWidth.width(of: labels[index]) else {
                    continue
                }
                labels[index] = compactLabel
                if measuredWidth() <= width {
                    break
                }
            }
        }

        if measuredWidth() > width {
            for index in overflowOrder {
                retained[index] = false
                if measuredWidth() <= width {
                    break
                }
            }
        }

        guard measuredWidth() <= width else { return ResolvedLayout(items: []) }
        return ResolvedLayout(
            items: candidates.indices.compactMap { index in
                guard retained[index] else { return nil }
                return ResolvedItem(item: candidates[index], label: labels[index])
            }
        )
    }
}
