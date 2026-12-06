import Darwin
import Foundation
import KeelTUI

/// A caller-owned input loop comparing the same spacing across four components.
@MainActor
final class ScrollingExample {
    private var text = TerminalTextViewport(lines: Walk.guide.flatMap { walk in
        [walk.name, walk.note, walk.stops.joined(separator: " → "), ""]
    })
    private var list = TerminalSelectableList(rows: Walk.stopsByRow.map(\.name))
    private var table = TerminalTable(
        columns: [TerminalTableColumn(header: "Stop", width: 38), TerminalTableColumn(header: "Walk", width: 60)],
        rows: Walk.stopsByRow.map { stop in
            TerminalTableRow(cells: [TerminalTableCell(stop.name), TerminalTableCell(stop.walk.name)])
        },
        selectedRowIndex: 0
    )
    private var modal = TerminalModal(
        title: "Walking routes",
        lines: Walk.guide.flatMap { [$0.name, $0.note] + $0.stops + [""] },
        minimumWidth: 2
    )
    private var scrollbar = TerminalScrollbar(gutter: .stable, contentSpacing: 1)
    private var showsTableAndModal = false
    private var focusesRight = false
    private var tableOffset = 0
    private var overlay: (pane: Pane, modal: TerminalModal)?
    private var escapeTimeout: DispatchWorkItem?
    private static let help = TerminalModal(title: "Scrolling help", lines: [
        "Wheel over a pane to browse. Click text to focus it.",
        "Click a list row or table cell to select it. Double-click the row or press Enter to open its stop details. Press Esc to return.",
        "To copy text, click Copy text or press c. Drag across the letters, press Cmd+C, then press Esc to return.",
        "Click a scrollbar arrow for one row or the track for a page. Drag the thumb to browse.",
        "1  Text/List    2  Table/Modal    s  Toggle spacing 0/1",
        "Tab  Switch pane. Arrows or j/k move; Page Up/Down and Home/End also work.",
        "u/d  Browse one page. g/G  Browse to either end without changing the selected row.",
        "Esc or ?  Close help. q  Quit."
    ], minimumWidth: 2)
    private enum Pane: String { case text, list, table, modal, help, details }
    private enum Command: String { case text, table, spacing, copyText, help, close, quit }
    private enum Target: Hashable {
        case scroll(Pane, TerminalScrollTarget)
        case row(Pane, Int)
        case focus(Pane)
        case command(Command)
    }

    private var decoder = TerminalInputDecoder()
    private var interaction = TerminalPointerInteraction<Target>()
    private var layouts: [Pane: TerminalScrollLayout] = [:]
    private var pendingOffsets: [Pane: Int] = [:]
    private var scrollFrameScheduled = false
    private let scheduleScrollFrame: (@escaping @MainActor () -> Void) -> Void
    private var drag: TerminalScrollbarDrag?
    private var readSource: DispatchSourceRead?
    private var resizeSource: DispatchSourceSignal?
    private var interruptSources: [DispatchSourceSignal] = []
    private var textFrame = TerminalFrame(column: 0, line: 0, width: 0, height: 0)
    private var listFrame = TerminalFrame(column: 0, line: 0, width: 0, height: 0)
    private var tableFrame = TerminalFrame(column: 0, line: 0, width: 0, height: 0)
    private var modalArea = TerminalFrame(column: 0, line: 0, width: 0, height: 0)
    private var size = TerminalSize(width: 0, height: 0)
    private let lifecycle: TerminalLifecycle
    private var isCopyingText: Bool { lifecycle.isActive && lifecycle.mouseMode == .disabled }
    private var focusedPane: Pane {
        showsTableAndModal ? (focusesRight ? .modal : .table) : (focusesRight ? .list : .text)
    }
    private let output: (String) -> Void

    convenience init(lifecycle: TerminalLifecycle = TerminalLifecycle(),
                     output: @escaping (String) -> Void = { FileHandle.standardOutput.write(Data($0.utf8)) }) {
        self.init(lifecycle: lifecycle, scheduleScrollFrame: { paint in
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16), execute: paint)
        }, output: output)
    }

    init(lifecycle: TerminalLifecycle = TerminalLifecycle(),
         scheduleScrollFrame: @escaping (@escaping @MainActor () -> Void) -> Void, output: @escaping (String) -> Void) {
        self.lifecycle = lifecycle
        self.scheduleScrollFrame = scheduleScrollFrame
        self.output = output
    }

    func start() {
        for number in [SIGINT, SIGTERM, SIGHUP] {
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [self] in stop() }
            source.resume()
            signal(number, SIG_IGN)
            interruptSources.append(source)
        }
        guard lifecycle.enter(mouseMode: .buttonMotion) else {
            output("Run Scrolling in an interactive terminal.\n")
            return
        }
        resizeToTerminal()

        let input = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        input.setEventHandler { [self] in
            let data = FileHandle.standardInput.availableData
            if data.isEmpty { stop() }
            receive(data, terminalSize: TerminalSize.read())
        }
        readSource = input
        input.resume()

        signal(SIGWINCH, SIG_IGN)
        let resize = DispatchSource.makeSignalSource(signal: SIGWINCH, queue: .main)
        resize.setEventHandler { [self] in resizeToTerminal() }
        resizeSource = resize
        resize.resume()

        dispatchMain()
    }

    func receive(_ data: Data, terminalSize: TerminalSize? = nil, receivedAt time: ContinuousClock.Instant = .now) {
        let resized = terminalSize.map { $0 != size } ?? false
        if resized, let terminalSize { display(size: terminalSize) }
        escapeTimeout?.cancel()
        for event in decoder.parse(data: data) {
            switch event {
            case .key(let key): handle(key)
            case .pointer(let pointer): if !resized { handle(pointer, receivedAt: time) }
            case .paste: interaction.interruptClicks()
            }
        }
        if decoder.hasPendingEscape {
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, decoder.hasPendingEscape else { return }
                for case .key(let key) in decoder.flush() { handle(key) }
            }
            escapeTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(75), execute: timeout)
        }
    }

    private func handle(_ key: TerminalKey) {
        interaction.interruptClicks()
        switch key {
        case .character("q"), .ctrlC, .ctrlD: stop()
        default: break
        }
        if isCopyingText {
            // A repaint while the terminal is selecting text can erase its selection.
            if key == .escape {
                perform(.copyText)
                draw()
            }
            return
        }
        drawPendingScroll()
        defer { draw() }
        if key == .character("c") {
            perform(.copyText)
            return
        }
        if let pane = overlay?.pane {
            if key == .escape || (pane == .help && key == .character("?")) {
                perform(.close)
            } else if let movement = movement(for: key) {
                browse(movement, in: pane)
            }
            return
        }
        switch key {
        case .tab:
            focusesRight.toggle()
        case .enter where focusedPane == .list:
            openDetails(at: list.selectedIndex)
        case .enter where focusedPane == .table:
            if let index = table.selectedRowIndex { openDetails(at: index) }
        case .character("1"): perform(.text)
        case .character("2"): perform(.table)
        case .character("s"): perform(.spacing)
        case .character("?"): perform(.help)
        case .character("u"):
            browse(.pages(-1))
        case .character("d"):
            browse(.pages(1))
        case .character("g"):
            browse(.start)
        case .character("G"):
            browse(.end)
        default:
            if showsTableAndModal {
                guard let movement = movement(for: key) else { return }
                if focusesRight { modal.scroll(movement, in: modalArea) }
                else { moveTableSelection(movement) }
            } else if focusesRight {
                list.handle(key, in: listFrame)
            } else {
                text.handle(key, in: textFrame)
            }
        }
    }

    private func perform(_ command: Command) {
        cancelDrag()
        switch command {
        case .text: showsTableAndModal = false
        case .table: showsTableAndModal = true
        case .spacing: scrollbar.contentSpacing = scrollbar.contentSpacing == 0 ? 1 : 0
        case .copyText:
            let mode: TerminalMouseMode = isCopyingText ? .buttonMotion : .disabled
            guard lifecycle.setMouseMode(mode) else { stop(error: "Could not switch terminal mouse reporting.") }
        case .help: overlay = (.help, Self.help)
        case .close: overlay = nil
        case .quit: stop()
        }
    }

    private func openDetails(at row: Int) {
        let stop = Walk.stopsByRow[row]
        cancelDrag()
        overlay = (.details, TerminalModal(title: "Stop details", lines: [
            stop.name,
            "\(stop.walk.name) · Stop \(stop.index + 1) of \(stop.walk.stops.count)",
            "",
            stop.walk.note
        ], minimumWidth: 2))
    }

    private func cancelDrag() {
        interaction.cancel()
        drag = nil
    }

    private func handle(_ pointer: TerminalPointerEvent, receivedAt time: ContinuousClock.Instant) {
        guard !isCopyingText else { return }
        // A click following a wheel report in the same read needs the new row and thumb geometry.
        switch pointer.kind {
        case .press(.primary), .release(.primary): drawPendingScroll()
        default: break
        }
        guard let result = interaction.handle(pointer, receivedAt: time) else { return }
        switch result.gesture {
        case .press(.scroll(let pane, .thumb)):
            if let layout = layouts[pane] { drag = TerminalScrollbarDrag(at: pointer.position, layout: layout) }
        case .drag(.scroll(let pane, .thumb)), .release(.scroll(let pane, .thumb), _):
            if let drag, let layout = layouts[pane] {
                queueOffset(drag.offset(at: pointer.position.line, in: layout), for: pane)
            }
        case .release(.scroll(let pane, let part), inside: true):
            if let movement = part.movement { browse(movement, in: pane) }
        case .wheel(.scroll(let pane, _), let direction):
            if let movement = direction.verticalMovement { browse(movement, in: pane) }
        case .release(.command(let command), inside: true):
            perform(command)
            draw()
        case .release(.focus(let pane), inside: true):
            focusesRight = pane == .modal
            draw()
        case .release(.row(let pane, let index), inside: true) where result.clickCount == 1:
            focusesRight = pane == .list
            if pane == .list { list.selectedIndex = index } else { table.selectedRowIndex = index }
            draw()
        case .release(.row(_, let index), inside: true) where result.clickCount == 2:
            openDetails(at: index)
            draw()
        default: break
        }
        if interaction.captured == nil { drag = nil }
    }

    private func browse(_ movement: TerminalScrollMovement, in pane: Pane) {
        guard let measured = layouts[pane]?.state else { return }
        var state = TerminalScrollState(contentLength: measured.contentLength, viewportLength: measured.viewportLength,
                                        offset: pendingOffsets[pane] ?? measured.offset)
        state.move(movement)
        queueOffset(state.offset, for: pane)
    }

    private func queueOffset(_ offset: Int, for pane: Pane) {
        guard let displayed = layouts[pane]?.state.offset, offset != (pendingOffsets[pane] ?? displayed) else { return }
        pendingOffsets[pane] = offset == displayed ? nil : offset
        guard !scrollFrameScheduled else { return }
        scrollFrameScheduled = true
        scheduleScrollFrame { [weak self] in
            guard let self else { return }
            scrollFrameScheduled = false
            drawPendingScroll()
        }
    }

    private func drawPendingScroll() {
        if !pendingOffsets.isEmpty { draw() }
    }

    private func movement(for key: TerminalKey) -> TerminalScrollMovement? {
        switch key {
        case .arrowUp, .character("k"): return .units(-1)
        case .arrowDown, .character("j"): return .units(1)
        case .pageUp: return .pages(-1)
        case .pageDown: return .pages(1)
        case .home: return .start
        case .end: return .end
        default: return nil
        }
    }

    private func browse(_ movement: TerminalScrollMovement) {
        browse(movement, in: focusedPane)
    }

    private func moveTableSelection(_ movement: TerminalScrollMovement) {
        var state = table.layout(in: tableFrame, rowOffset: tableOffset).state
        var selection = TerminalScrollState(contentLength: table.rows.count, viewportLength: 1,
                                             offset: table.selectedRowIndex ?? 0)
        if case .pages(let count) = movement {
            selection.move(.units(count * state.viewportLength))
        } else {
            selection.move(movement)
        }
        table.selectedRowIndex = selection.offset
        state.move(.reveal(selection.offset ..< selection.offset + 1))
        tableOffset = state.offset
    }

    private func resizeToTerminal() {
        if let dimensions = TerminalSize.read() { display(size: dimensions) }
    }

    func display(size: TerminalSize) {
        cancelDrag()
        self.size = size
        draw()
    }

    private func draw() {
        for (pane, offset) in pendingOffsets {
            switch pane {
            case .text: text.scrollOffset = offset
            case .list: list.scrollOffset = offset
            case .table: tableOffset = offset
            case .modal: modal.scrollOffset = offset
            case .help, .details: overlay?.modal.scrollOffset = offset
            }
        }
        pendingOffsets.removeAll(keepingCapacity: true)
        let hasHint = size.height >= 4 && (overlay == nil || size.width < 34)
        let hintHeight = hasHint ? 1 : 0
        let bodyHeight = max(0, size.height - hintHeight - 1)
        let left = TerminalFrame(column: 0, line: 0, width: size.width / 2, height: bodyHeight)
        let right = TerminalFrame(column: left.width, line: 0, width: size.width - left.width, height: bodyHeight)
        textFrame = left.contentFrame()
        listFrame = right.contentFrame()
        tableFrame = left.contentFrame()
        modalArea = right
        updateScrollbars()
        var canvas = TerminalCanvas(size: size)
        let scope = overlay.map { Target.focus($0.pane) }
        var map = TerminalHitMap<Target>(exclusiveScope: scope)
        let selectedStyle = isCopyingText ? TerminalStyle.plain : TerminalStyle(isReversed: true)
        layouts.removeAll(keepingCapacity: true)
        func register(_ layout: TerminalScrollLayout, for pane: Pane) {
            layouts[pane] = layout
            map.addScrollLayout(layout, scope: scope) { .scroll(pane, $0) }
            if pane == .text || pane == .modal {
                map.add(.focus(pane), in: layout.contentFrame, clippedTo: layout.visibleFrame)
            }
        }
        if let overlay {
            let area = TerminalFrame(column: 0, line: 0, width: size.width, height: bodyHeight)
            register(overlay.modal.drawWithLayout(on: &canvas, in: area).scroll, for: overlay.pane)
        } else if showsTableAndModal {
            canvas.drawBox(frame: left, title: "Table", focused: !focusesRight)
            table.selectedRowStyle = selectedStyle
            let layout = table.draw(on: &canvas, frame: tableFrame, rowOffset: tableOffset)
            tableOffset = layout.state.offset
            modal.focused = focusesRight
            register(layout, for: .table)
            for index in layout.visibleRowRange {
                for cell in table.cellFrames(forRow: index, in: layout) {
                    map.add(.row(.table, index), in: cell)
                }
            }
            register(modal.drawWithLayout(on: &canvas, in: modalArea).scroll, for: .modal)
        } else {
            canvas.drawBox(frame: left, title: "Text", focused: !focusesRight)
            canvas.drawBox(frame: right, title: "List", focused: focusesRight)
            register(text.draw(on: &canvas, frame: textFrame).scroll, for: .text)
            let layout = list.draw(on: &canvas, frame: listFrame, selectedStyle: selectedStyle)
            register(layout, for: .list)
            for index in layout.visibleRowRange {
                if let row = layout.frame(forVisibleIndex: index) { map.add(.row(.list, index), in: row) }
            }
        }
        let footer = TerminalFrame(column: 0, line: bodyHeight + hintHeight, width: size.width, height: 1)
        if isCopyingText {
            drawCopyInstructions(on: &canvas, footer: footer, hasHint: hasHint)
        } else {
            drawFooter(on: &canvas, in: footer, hasHint: hasHint, map: &map, scope: scope)
        }
        output("\u{1B}[H" + canvas.snapshot().ansiText.replacingOccurrences(of: "\n", with: "\r\n"))
        interaction.update(map, terminalSize: size)
        if interaction.captured == nil { drag = nil }
    }

    private func drawCopyInstructions(on canvas: inout TerminalCanvas, footer: TerminalFrame, hasHint: Bool) {
        let keys: String
        if hasHint {
            let gesture: String
            if footer.width >= 21 {
                gesture = "Drag to select text"
                keys = "Cmd+C Copy   Esc Back"
            } else {
                gesture = footer.width >= 11 ? "Drag, Cmd+C" : "Drag ⌘C"
                keys = "Esc Back"
            }
            canvas.draw(gesture, column: footer.column, line: footer.line - 1, maxWidth: footer.width)
        } else {
            keys = footer.width >= 33 ? "Drag text · Cmd+C Copy · Esc Back" : "Drag ⌘C Esc"
        }
        canvas.draw(keys, column: footer.column, line: footer.line, maxWidth: footer.width)
    }

    private func drawFooter(on canvas: inout TerminalCanvas, in frame: TerminalFrame, hasHint: Bool,
                            map: inout TerminalHitMap<Target>, scope: Target?) {
        func item(_ command: Command, _ key: String, _ label: String, compact: String? = nil,
                  priority: Int = 10) -> TerminalStatusBarItem {
            TerminalStatusBarItem(shortcut: key, label: label, compactLabel: compact,
                                  retentionPriority: priority, actionID: command.rawValue)
        }
        let copy = item(.copyText, "c", "Copy text", compact: "Copy", priority: 24)
        let overlayName = overlay?.pane.rawValue
        var items: [TerminalStatusBarItem]
        if let overlayName {
            items = [item(.close, "Esc", "Close \(overlayName)", compact: "Close"), copy, item(.quit, "q", "Quit")]
        } else {
            items = [
                item(.text, "1", "Text/List", compact: "Text"),
                item(.table, "2", "Table/Modal", compact: "Table"),
                item(.spacing, "s", "Toggle spacing", compact: "Gap", priority: 0),
                copy,
                item(.help, "?", "Help", priority: 20), item(.quit, "q", "Quit", priority: 15)
            ]
        }
        if hasHint {
            // The compact view, copy, help and quit buttons together need 41 cells.
            let copyWidth = frame.width < 41 ? min(frame.width, copy.shortcut.count + copy.label.count + 3) : 0
            let hintWidth = frame.width - copyWidth
            let pane = focusedPane.rawValue.capitalized
            let short = "Focus: \(pane)   Spacing: \(scrollbar.contentSpacing)"
            let clicks = "Click to select · Double-click for details"
            let hints = overlayName.map { ["Wheel to scroll \($0)", $0.capitalized] } ?? [
                "\(short)   › selected row   Wheel to scroll · \(clicks)", "\(short)   \(clicks)", short, "Focus: \(pane)", pane
            ]
            if let hint = hints.first(where: { TerminalDisplayWidth.width(of: $0) <= hintWidth }) {
                canvas.draw(hint, column: frame.column, line: frame.line - 1, maxWidth: hintWidth)
            }
            if copyWidth > 0 {
                let button = TerminalFrame(column: frame.column + hintWidth, line: frame.line - 1, width: copyWidth, height: 1)
                drawButtons([copy], on: &canvas, in: button, map: &map, scope: scope)
                items.removeAll { $0.actionID == copy.actionID }
            }
        }
        drawButtons(items, on: &canvas, in: frame, map: &map, scope: scope)
    }

    private func drawButtons(_ items: [TerminalStatusBarItem], on canvas: inout TerminalCanvas, in frame: TerminalFrame,
                             map: inout TerminalHitMap<Target>, scope: Target?) {
        let style = TerminalStyle(background: .blue)
        let bar = TerminalStatusBar(items: items, shortcutStyle: style.bold(), labelStyle: style)
        let regions = bar.drawWithActionRegions(on: &canvas, frame: frame)
        // The shortcut and its label form one colored button. Bridge only their inner space.
        let groups = Dictionary(grouping: regions, by: { $0.action.id })
        for (id, parts) in groups {
            guard let command = Command(rawValue: id), let key = parts.first, let label = parts.last else { continue }
            if parts.count == 2 {
                canvas.draw(" ", column: key.frame.maxColumn + 1, line: frame.line, maxWidth: 1, style: style)
            }
            let button = TerminalFrame(column: key.frame.column, line: frame.line,
                                       width: label.frame.maxColumn - key.frame.column + 1, height: 1)
            map.add(.command(command), in: button, clippedTo: frame, isEnabled: key.action.isEnabled, scope: scope)
        }
    }

    private func updateScrollbars() {
        text.scrollbar = scrollbar
        list.scrollbar = scrollbar
        table.scrollbar = scrollbar
        modal.scrollbar = scrollbar
    }

    private func stop(error: String? = nil) -> Never {
        lifecycle.restore()
        cancelDrag()
        if let error {
            FileHandle.standardError.write(Data((error + "\n").utf8))
            exit(EXIT_FAILURE)
        }
        exit(EXIT_SUCCESS)
    }
}

ScrollingExample().start()
