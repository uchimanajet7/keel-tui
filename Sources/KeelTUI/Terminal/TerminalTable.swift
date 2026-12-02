import Foundation

public enum TerminalTableAlignment: Equatable, Sendable {
    case leading
    case trailing
}

public enum TerminalTableOverflow: Equatable, Sendable {
    case truncateEnd
    case truncateMiddle
}

public struct TerminalTableColumn: Equatable, Sendable {
    public var header: String
    public var width: Int
    public var alignment: TerminalTableAlignment
    public var overflow: TerminalTableOverflow

    public init(
        header: String,
        width: Int,
        alignment: TerminalTableAlignment = .leading,
        overflow: TerminalTableOverflow = .truncateEnd
    ) {
        self.header = header
        self.width = width
        self.alignment = alignment
        self.overflow = overflow
    }
}

public struct TerminalTableCell: Equatable, Sendable {
    public var text: String
    public var style: TerminalStyle?

    public init(_ text: String, style: TerminalStyle? = nil) {
        self.text = text
        self.style = style
    }
}

public struct TerminalTableRow: Equatable, Sendable {
    public var cells: [TerminalTableCell]
    public var style: TerminalStyle

    public init(cells: [TerminalTableCell], style: TerminalStyle = .plain) {
        self.cells = cells
        self.style = style
    }
}

public struct TerminalTable: Equatable, Sendable {
    public var columns: [TerminalTableColumn]
    public var rows: [TerminalTableRow]
    public var columnSpacing: Int
    public var headerStyle: TerminalStyle
    public var selectedRowIndex: Int?
    public var selectedRowStyle: TerminalStyle
    public var selectionMarker: String
    public var selectionGutterWidth: Int
    /// The body scrollbar; the fixed header is excluded from its viewport.
    public var scrollbar: TerminalScrollbar

    public init(
        columns: [TerminalTableColumn],
        rows: [TerminalTableRow],
        columnSpacing: Int = 2,
        headerStyle: TerminalStyle = .plain,
        selectedRowIndex: Int? = nil,
        selectedRowStyle: TerminalStyle = TerminalStyle(isReversed: true),
        selectionMarker: String = "›",
        selectionGutterWidth: Int = 2,
        scrollbar: TerminalScrollbar = TerminalScrollbar()
    ) {
        self.columns = columns
        self.rows = rows
        self.columnSpacing = columnSpacing
        self.headerStyle = headerStyle
        self.selectedRowIndex = selectedRowIndex
        self.selectedRowStyle = selectedRowStyle
        self.selectionMarker = selectionMarker
        self.selectionGutterWidth = selectionGutterWidth
        self.scrollbar = scrollbar
    }

    /// Resolves record-row units below the fixed header, independently of selection.
    public func layout(in frame: TerminalFrame, rowOffset: Int = 0, maxRows: Int? = nil) -> TerminalScrollLayout {
        let height = max(0, frame.height - 1)
        let body = TerminalFrame(column: frame.column, line: frame.line + min(1, frame.height),
                                 width: columns.isEmpty ? 0 : frame.width, height: min(height, max(0, maxRows ?? height)))
        var layout = scrollbar.layout(in: body, contentLength: rows.count, offset: rowOffset)
        layout.tableColumns = columnLayout(width: layout.contentFrame.width)
        return layout
    }

    /// Draws the fixed header and normalized body, returning the state for subsequent movement.
    /// Header and body share the final content width; `background` fills the normal surface.
    @discardableResult
    public func draw(
        on canvas: inout TerminalCanvas,
        frame: TerminalFrame,
        rowOffset: Int = 0,
        maxRows: Int? = nil,
        background: Color? = nil
    ) -> TerminalScrollLayout {
        let layout = layout(in: frame, rowOffset: rowOffset, maxRows: maxRows).clipped(to: canvas.bounds)
        guard !frame.isEmpty, !columns.isEmpty, let regions = layout.tableColumns else { return layout }

        canvas.clear(frame: frame, style: TerminalStyle(background: background))
        let content = TerminalFrame(column: frame.column, line: frame.line,
                                    width: layout.contentFrame.width, height: frame.height)
        drawHeader(on: &canvas, frame: content, regions: regions, background: background)

        for rowIndex in layout.visibleRowRange {
            drawRow(
                rows[rowIndex],
                rowIndex: rowIndex,
                on: &canvas,
                frame: content,
                regions: regions,
                line: layout.contentFrame.line + (rowIndex - layout.state.offset),
                background: background
            )
        }
        scrollbar.draw(on: &canvas, layout: layout, background: background)
        return layout
    }

    /// Column frames indexed by their original column. Fully clipped columns have empty frames.
    /// Hidden rows, the gutter, spacing and header have no cell targets.
    public func cellFrames(forRow index: Int, in layout: TerminalScrollLayout) -> [TerminalFrame] {
        guard let row = layout.frame(forVisibleIndex: index) else { return [] }
        let regions = layout.tableColumns ?? columnLayout(width: layout.contentFrame.width)
        return regions.map {
            TerminalFrame(column: layout.contentFrame.column + $0.cell.lowerBound, line: row.line,
                          width: $0.cell.count, height: 1).intersection(row)
        }
    }

    /// Original record and column indices for a painted data cell.
    public func cell(at point: TerminalPoint, in layout: TerminalScrollLayout) -> (row: Int, column: Int)? {
        guard let row = layout.visibleIndex(at: point),
              let column = cellFrames(forRow: row, in: layout).firstIndex(where: { $0.contains(point) }) else { return nil }
        return (row, column)
    }

    struct ColumnRegion: Equatable {
        let cell: Range<Int>
        let spacing: Range<Int>
    }

    private func columnLayout(width: Int) -> [ColumnRegion] {
        var offset = 0
        func take(_ requested: Int) -> Range<Int> {
            let start = offset
            offset += min(width - start, max(0, requested))
            return start..<offset
        }
        _ = take(selectionGutterWidth)
        var result: [ColumnRegion] = []
        for (i, column) in columns.enumerated() {
            let cell = take(column.width)
            result.append(ColumnRegion(cell: cell, spacing: take(i + 1 < columns.count ? columnSpacing : 0)))
        }
        return result
    }

    private func drawHeader(on canvas: inout TerminalCanvas, frame: TerminalFrame, regions: [ColumnRegion], background: Color?) {
        drawCells(
            columns.map { column in
                TerminalTableCell(column.header, style: headerStyle)
            },
            rowStyle: headerStyle,
            on: &canvas,
            frame: frame,
            regions: regions,
            line: frame.line,
            gutterText: "",
            background: background
        )
    }

    private func drawRow(
        _ row: TerminalTableRow,
        rowIndex: Int,
        on canvas: inout TerminalCanvas,
        frame: TerminalFrame,
        regions: [ColumnRegion],
        line: Int,
        background: Color?
    ) {
        let isSelected = selectedRowIndex == rowIndex
        let rowStyle = isSelected ? selectedRowStyle : row.style
        drawCells(
            row.cells,
            rowStyle: rowStyle,
            on: &canvas,
            frame: frame,
            regions: regions,
            line: line,
            gutterText: isSelected ? selectionMarker : "",
            background: background
        )
    }

    private func drawCells(
        _ cells: [TerminalTableCell],
        rowStyle: TerminalStyle,
        on canvas: inout TerminalCanvas,
        frame: TerminalFrame,
        regions: [ColumnRegion],
        line: Int,
        gutterText: String,
        background: Color?
    ) {
        guard line >= frame.line, line <= frame.maxLine else { return }

        let rowStyle = rowStyle.background(rowStyle.background ?? background)
        if selectionGutterWidth > 0 {
            let gutter = fit(
                gutterText,
                width: selectionGutterWidth,
                alignment: .leading,
                overflow: .truncateEnd
            )
            canvas.draw(gutter, column: frame.column, line: line, maxWidth: min(selectionGutterWidth, frame.width), style: rowStyle)
        }

        for (index, region) in regions.enumerated() where !region.cell.isEmpty || !region.spacing.isEmpty {
            let column = columns[index]
            let cell = index < cells.count ? cells[index] : TerminalTableCell("")
            let text = fit(cell.text, width: column.width, alignment: column.alignment, overflow: column.overflow)
            let cellStyle = cell.style ?? rowStyle
            canvas.draw(text, column: frame.column + region.cell.lowerBound, line: line, maxWidth: region.cell.count,
                        style: cellStyle.background(cellStyle.background ?? background))
            if !region.spacing.isEmpty {
                canvas.draw(String(repeating: " ", count: region.spacing.count), column: frame.column + region.spacing.lowerBound,
                            line: line, maxWidth: region.spacing.count, style: rowStyle)
            }
        }
    }

    private func fit(
        _ text: String,
        width: Int,
        alignment: TerminalTableAlignment,
        overflow: TerminalTableOverflow
    ) -> String {
        guard width > 0 else { return "" }
        let truncated: String
        switch overflow {
        case .truncateEnd:
            truncated = TerminalDisplayWidth.truncate(text, toWidth: width)
        case .truncateMiddle:
            truncated = truncateMiddle(text, toWidth: width)
        }

        let padding = max(0, width - TerminalDisplayWidth.width(of: truncated))
        switch alignment {
        case .leading:
            return truncated + String(repeating: " ", count: padding)
        case .trailing:
            return String(repeating: " ", count: padding) + truncated
        }
    }

    private func truncateMiddle(_ text: String, toWidth width: Int) -> String {
        guard width > 0 else { return "" }
        guard TerminalDisplayWidth.width(of: text) > width else { return text }
        guard width > 1 else { return TerminalDisplayWidth.truncate(text, toWidth: width) }

        let ellipsis = "…"
        let sideWidth = max(0, width - TerminalDisplayWidth.width(of: ellipsis))
        let leadingWidth = (sideWidth + 1) / 2
        let trailingWidth = sideWidth / 2
        let leading = TerminalDisplayWidth.truncate(text, toWidth: leadingWidth)
        let trailing = suffix(of: text, fittingWidth: trailingWidth)
        return leading + ellipsis + trailing
    }

    private func suffix(of text: String, fittingWidth width: Int) -> String {
        guard width > 0 else { return "" }

        var result = ""
        var currentWidth = 0
        for character in text.reversed() {
            let characterWidth = TerminalDisplayWidth.width(of: character)
            if currentWidth + characterWidth > width {
                break
            }
            result.insert(character, at: result.startIndex)
            currentWidth += characterWidth
        }
        return result
    }
}
