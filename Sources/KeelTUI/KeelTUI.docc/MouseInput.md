# Mouse input

An application opts into mouse reporting at its entry point. The default is keyboard-only.
The button-motion mode requests button presses, releases, wheel reports and motion while a
button is down. All-motion mode also reports movement without a pressed button. Both use
zero-based display cells in the public API. The terminal session requests SGR cell encoding
and bracketed paste while tracking is active. [XTerm control sequences](https://invisible-island.net/xterm/ctlseqs/ctlseqs.html#h2-Mouse-Tracking)

A primary press captures a target. Releasing over the same enabled button activates it once.
Releasing outside cancels activation. Scrolling beneath the pointer leaves keyboard focus and
selection in place. A field uses an underline for its insertion point and reverse video for its
selection. The first cell of a wide character places the caret before it, the second after it.
A click keeps that insertion point if the field scrolls to reveal it. Dragging past either
edge extends the selection by whole Swift characters. Buttons keep their label padding
and swatches active. A clipped fragment of a two-cell glyph has no button target.
[Pointer cancellation](https://www.w3.org/WAI/WCAG22/Understanding/pointer-cancellation.html)

## Declarative controls

The examples in this checkout use the local package. Add one argument to your application.
Buttons, fields and scroll views discover their displayed regions during layout.

```swift
import Foundation
import KeelTUI

struct Notes: View {
    @State private var notes: [String] = []
    @State private var draft = ""
    @State private var deleted: [String] = []
    @State private var needsText = false
    @State private var movement: TerminalScrollMovement?

    var body: some View {
        GeometryReader { size in editor(short: size.height < 10, width: size.width.intValue) }
    }

    private func editor(short: Bool, width: Int) -> some View {
        VStack {
            Text(short && needsText ? "Enter a note" : "New note").bold()
            HStack(alignment: .center) {
                TextField(text: $draft, onSubmit: add).border()
                Button("[Add note]", action: add)
            }
            if !short {
                let prompt = width >= 30 ? "Enter a note before adding it." : "Enter a note"
                Text(needsText ? prompt : "Enter to add")
            }
            Text("Saved notes (\(notes.count))").bold()
            if short && width >= 48 {
                HStack { historyActions(width: width) }
            } else {
                historyActions(width: width)
            }
            ScrollView(scrollRequest: $movement) {
                if notes.isEmpty { Text("No saved notes.") }
                ForEach(notes.indices, id: \.self) { Text(notes[$0]) }
            }
            Text("Ctrl+D to quit")
        }
    }

    @ViewBuilder private func historyActions(width: Int) -> some View {
        if !notes.isEmpty {
            let noun = notes.count == 1 ? "note" : "notes"
            let label = "[Delete \(notes.count) saved \(noun)]"
            Button(label.count <= width ? label : "[Delete \(notes.count) \(noun)]") {
                deleted = notes
                notes = []
            }
        }
        if !deleted.isEmpty {
            HStack {
                Button("[Undo]") {
                    notes = deleted + notes
                    deleted = []
                    movement = .start
                }
                Text("Deleted \(deleted.count) saved").frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func add() {
        needsText = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !needsText else { return }
        notes.append(draft)
        draft = ""
        movement = .end
    }
}

Application(rootView: Notes(), mouseMode: .buttonMotion).start()
```

The cursor starts inside the bordered New note field. Enter or Add note saves one nonblank draft and reveals it. Delete names the number of saved notes it removes. The draft stays editable. Undo restores those notes in their original order, ahead of any notes added since deletion.

The same setting works with the Cocoa run loop. `Application(rootView:)` and
`Application(rootView:runLoopType:)` retain their keyboard-only behavior.
Arrow keys move focus, Enter or Space activates the focused button, and its
`hover` callback runs on focus acquisition. Moving the pointer over a button leaves focus in place.

For a colored button label, pass `.underline` for `focusStyle` to mark the focused text while preserving the swatch color. The Flags example uses a separate `(*)` mark for the stripe being edited.

KeelTUI uses two cells for wide characters, flags, keycaps and emoji presentation sequences. The text renderer and pointer share this measurement. A terminal configured with different character widths can place the pointer differently. See [Unicode emoji presentation](https://www.unicode.org/reports/tr51/#Presentation_Style) and [Ghostty’s grapheme-width policy](https://lib.ghostty.org/vt/group__unicode.html).

Click a field to focus it and position the caret. Drag to select, then type, paste or press
Backspace. Backspace at an unselected caret removes the preceding Character. The original `TextField(placeholder:action:)` submits once on Enter and clears its text. The full-width `TextField(text:placeholder:onSubmit:)` shares a draft with the caller, which clears it after a successful submission. Typing into a narrow field reveals the caret. An empty field's
placeholder remains a hint. In a bracketed paste, a single-line field turns newlines and tabs
into spaces and drops other control characters. Pasted text can contain a sequence that looks
like a mouse report. It still enters as text. Unframed bytes have the same interpretation as
keyboard input.

A wheel report moves the viewport under the pointer by one row. A visible direction arrow
moves one row, the track before or after the thumb moves one viewport, and dragging the thumb
retains its grab position until release, including outside the bar. In a custom loop, pass the latest layout to `TerminalScrollbarDrag.offset(at:in:)` if the content or viewport changes. A one-row two-way indicator
supports the wheel. Blank spacing and a hidden or reserved-only bar offer no button actions.
Keyboard focus movement still reveals the newly focused control.

## Consecutive clicks

A row can select on the first release and open on the second. Give the row a stable ID
and identify the screen that owns it. This example uses stops from the Scrolling example.

```swift
import KeelTUI

struct StopRow: View {
    let stop: String
    let route: String
    let select: () -> Void
    let open: () -> Void

    var body: some View {
        Button(stop, action: select)
            .onDoubleClick(id: stop, in: route, perform: open)
    }
}
```

The first click calls `select` immediately. The second calls `open` once. Further clicks
in that series have no action. Enter and Space call the button's ordinary action.
Provide a visible button or a keyboard action for opening the selection as well.

In a custom loop, use the same interaction for all reports, including misses. Install the
new map after each draw. Scope each row to its screen, using a stable record ID across
selection redraws. Call `cancel()` when leaving the screen or disabling mouse reporting.

```swift
import KeelTUI

struct StopListInput {
    var pointer = TerminalPointerInteraction<String>()

    mutating func update(rows: [(stop: String, frame: TerminalFrame)], route: String, size: TerminalSize) {
        var map = TerminalHitMap<String>(exclusiveScope: route)
        for row in rows { map.add(row.stop, in: row.frame, scope: route) }
        pointer.update(map, terminalSize: size)
    }

    mutating func handle(_ event: TerminalInputEvent, receivedAt time: ContinuousClock.Instant,
                         select: (String) -> Void, open: (String) -> Void) {
        guard case .pointer(let report) = event else {
            pointer.interruptClicks()
            return
        }
        guard let result = pointer.handle(report, receivedAt: time),
              case .release(let stop, inside: true) = result.gesture else { return }
        switch result.clickCount {
        case 1: select(stop)
        case 2: open(stop)
        default: break
        }
    }
}
```

Sample the monotonic clock when a read arrives. SGR reports carry coordinates and button
state. They omit physical event times, so reports delivered in one read may share a time.
The interval from one qualifying release to the next includes both endpoints. The default
uses the macOS double-click setting, with a 500 ms fallback when AppKit supplies no
positive interval. Supply `init(clickInterval:)` and explicit instants
to replay input. Press and release may differ by one cell on each axis, as may successive
release positions. A reported drag always ends the series, even if it returns to its origin.
The button and modifiers must match through each click and across releases. A wheel, a
different button, a missed press or an outside release interrupts the series. Keys and
pastes interrupt it via `interruptClicks()`. Removing, disabling or fully covering the
target, changing its scope or resizing also ends the series. Counts continue with 3, 4
and so on until an interruption. [XTerm mouse tracking](https://invisible-island.net/xterm/ctlseqs/ctlseqs.html#h2-Mouse-Tracking) · [macOS double-click interval](https://developer.apple.com/documentation/appkit/nsevent/doubleclickinterval)

## Editing a selection

Double-click a word in a `TextField` to select it. Either cell of a fully displayed
wide character selects its word. A clipped glyph has no word hit. If the first click scrolls the field to reveal the caret, a second
click in the same cell still selects the word you pointed at. The field shows the
selection in reverse video. Typing, pasting or pressing Backspace replaces it once.
A third press places the caret again.

Custom editors can retain a ``TerminalTextSelection`` for a draft. Its anchor and caret
are offsets in Swift Characters in the entire logical string. `range` orders the two
ends even when dragging backwards. Drawing, line wrapping, paste policy and submission
belong to the editor.

```swift
import KeelTUI

struct RouteNote {
    var selection = TerminalTextSelection("桜橋 Bridge")

    // Route the note field's gesture here, using the column in its displayed text.
    mutating func handle(_ gesture: TerminalPointerGesture<String>, clickCount: Int?, column: Int) {
        let cells = TerminalTextCells(selection.text)
        let insertion = cells.insertionOffset(atColumn: column)
        switch gesture {
        case .press: selection.placeCaret(at: insertion)
        case .drag: selection.extend(to: insertion)
        case .release:
            if clickCount == 2, let character = cells.characterOffset(atColumn: column) {
                selection.selectWord(at: character)
            } else if clickCount == nil {
                selection.extend(to: insertion)
            } else {
                selection.placeCaret(at: insertion)
            }
        case .wheel: break
        }
    }
}
```

Route typing and paste text to `selection.replaceSelection(with:)` and Backspace to
`selection.deleteBackward()`. Write `selection.text` back to the draft. For a wrapped row, use the drawn `TerminalTextHit`'s
`characterRange.lowerBound` for the pointed character. Use the upper bound for a
trailing-cell insertion. Add the logical line's starting offset if your viewport uses
separate input lines. Highlight each visible character contained in `range`.
At or beyond the end of a line there is no glyph. Place the caret at that line's end.
An empty draft has one insertion position, zero.

Word selection uses Foundation's localized word enumeration. Japanese boundaries may vary
with the system's linguistic data and locale. Each word includes whole Swift Characters.
Whitespace, punctuation outside a word, and other unsegmented symbols select the single
pointed Character. `placeCaret(at:)` clears the selection. `deleteBackward()` removes the
selection or the previous Character at an empty selection. Call `synchronize(_:)` when
the caller's draft changes. An equal byte sequence preserves the selection. A different
sequence discards it and places the caret at the end of the incoming text.
[Foundation localized enumeration](https://developer.apple.com/documentation/foundation/nsstring/enumerationoptions/localized) · [Unicode word boundaries](https://www.unicode.org/reports/tr29/#Word_Boundaries)

## An application-owned loop

This function receives bytes and resize notifications in one stream. Its owner finishes the stream on EOF or a handled interruption. Each resize redraws the screen and replaces its hit regions before the next click. The function draws a
single action and shows the count returned by its callback. Click inside `[Run demo]` or press Enter to change `Runs 0` to `Runs 1`. Releasing outside cancels. Ctrl+D restores the terminal. The final lines supply a single reader for running this example as `main.swift`.

```swift
import Foundation
import KeelTUI

enum InputUpdate: Sendable {
    case bytes(Data)
    case resize
}

@MainActor func runButton(input: AsyncStream<InputUpdate>, onRun: () -> Int) async throws {
    let session = TerminalLifecycle()
    guard session.enter(mouseMode: .buttonMotion) else { return }
    defer { session.restore() }

    var decoder = TerminalInputDecoder()
    var pointer = TerminalPointerInteraction<String>()
    var runs = 0
    var paintedSize: TerminalSize?

    @discardableResult func draw(onlyIfResized: Bool = false) throws -> Bool {
        guard let terminalSize = TerminalSize.read() else { return false }
        if onlyIfResized && terminalSize == paintedSize { return false }
        let size = TerminalSize(width: min(16, terminalSize.width), height: min(3, terminalSize.height))
        let label = "[Run demo]"
        let button = TerminalFrame(column: 0, line: 0, width: TerminalDisplayWidth.width(of: label), height: 1)
        var canvas = TerminalCanvas(size: size)
        var map = TerminalHitMap<String>()
        if let painted = canvas.draw(label, in: button) {
            map.add("run", in: painted)
        }
        canvas.draw("Runs \(runs)", column: 0, line: 1, maxWidth: size.width)
        canvas.draw("Ctrl+D to quit", column: 0, line: 2, maxWidth: size.width)
        let screen = canvas.snapshot().ansiText.replacingOccurrences(of: "\n", with: "\r\n")
        try FileHandle.standardOutput.write(contentsOf: Data(("\u{1b}[H\u{1b}[J" + screen).utf8))
        pointer.update(map, terminalSize: terminalSize)
        paintedSize = terminalSize
        return true
    }

    try draw()
    for await update in input {
        guard case .bytes(let bytes) = update else {
            pointer.cancel()
            try draw()
            continue
        }
        // Input can reach the loop before the resize notification.
        let resized = try draw(onlyIfResized: true)
        for event in decoder.parse(data: bytes) {
            switch event {
            case .pointer(let report):
                guard !resized, case .release("run", inside: true) = pointer.handle(report) else { continue }
            case .key(.enter): break
            case .key(.ctrlC), .key(.ctrlD): return
            default: continue
            }
            runs = onRun()
            try draw()
        }
    }
}

let (input, continuation) = AsyncStream<InputUpdate>.makeStream()
let reader = FileHandle.standardInput
let signalNumbers = [SIGINT, SIGTERM, SIGHUP, SIGWINCH]
let interruptions = signalNumbers.map { number in
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        if number == SIGWINCH { continuation.yield(.resize) }
        else { continuation.finish() }
    }
    source.resume()
    return source
}
let previousHandlers = signalNumbers.map { signal($0, SIG_IGN) }
defer {
    reader.readabilityHandler = nil
    continuation.finish()
    for source in interruptions { source.cancel() }
    for (number, handler) in zip(signalNumbers, previousHandlers) { signal(number, handler) }
}
reader.readabilityHandler = { handle in
    let bytes = handle.availableData
    if bytes.isEmpty {
        handle.readabilityHandler = nil
        continuation.finish()
    } else {
        continuation.yield(.bytes(bytes))
    }
}
var completedRuns = 0
try await runButton(input: input) {
    completedRuns += 1
    return completedRuns
}
```

Run `swift run --package-path Examples/Scrolling` from the same checkout for a complete reader, signal handlers, resize handling and redraws for two simultaneously
interactive panes. Its **Copy text** action (`c`) calls `setMouseMode(.disabled)` and pauses input-driven
redraws while the user drags across text and presses **Cmd+C**. The row marker stays beside the
selected item and the row band disappears. **Esc** restores `.buttonMotion` and the previous
view, focus, and selected row. The terminal owns the text range and clipboard.

Supply the data from one reader to one decoder. Use the following entry
points according to the input and rendering your application already owns.

| API | Contract |
| --- | --- |
| `TerminalInputDecoder` | Returns ordered `.key`, `.paste` and `.pointer` events. A pointer carries a zero-based column and line, button or wheel direction, and reported Shift, Meta or Control modifiers. Use it directly for typed events without adopting a hit map. |
| `TerminalPointerDecoder` | Returns ordered `.pointer` and `.bytes(Data)` chunks. Forward each byte chunk to your own parser, including original UTF-8, key sequences, paste delimiters and paste body. Adjacent byte chunks may straddle reads. |
| `TerminalKeyDecoder` | The existing `parse(_:)`, `parse(data:)`, `flush()` and exhaustive `TerminalKey` switches remain available. Mouse and bracketed-paste events produce no keys. |
| `TerminalLifecycle` | `enter(mouseMode:)` on a pair of terminal handles saves input attributes and enters the alternate screen. `setMouseMode(_:)` switches tracking, including `.disabled`. `restore()` retries a failed output reset once before returning. If writing still fails, a later `restore()` retries outstanding resets. `mouseMode` reflects any tracking mode whose reset is still pending. For caller-owned termios and an injected writer, use `init(isInteractive:write:)` with the actual TTY status of both endpoints. |
| `TerminalHitMap` and `TerminalPointerInteraction` | Register stable IDs in drawing order using the final frames and parent clips. Replace the map after painting. Dispatch the resulting gesture to the application's handler for that ID. |
| `TerminalTextCells` | Convert a Character offset to a column and a clicked column to an insertion offset using the same width rules as the standard field. |

For ordinary key input, `TerminalKeyDecoder` preserves the earlier Character-based behavior.
CR and LF in one call to `parse(_:)` or `parse(data:)` produce one `.character("\r\n")`.
In separate calls each produces `.enter`. The typed `TerminalInputDecoder` delivers one
`.key(.enter)` for CRLF with either read pattern.
The typed decoder accepts both DEL and BS (Control-H) as Backspace. The legacy
`TerminalKeyDecoder` retains its original Control-H character event.
[Terminal keyboard settings](https://iterm2.com/documentation-preferences-profiles-keys.html)

When `TerminalLifecycle` owns the TTY, it preserves incoming CR and LF. Enabling mouse
tracking also passes control bytes through to the reader until `restore()`, so a paste
already in flight can finish after tracking is switched off. Inside bracketed paste,
Ctrl+C is part of the paste text. Outside a paste, `Application` exits on Ctrl+C, and
custom loops receive `.key(.ctrlC)` from the typed decoder. A session that uses only
the default keyboard mode retains the terminal’s interrupt-key settings.

Feed every read, including fragmented UTF-8 and SGR reports, to the same decoder.
Typed character keys deliver each complete Unicode scalar immediately. This keeps the event
sequence identical across read boundaries, including combining accents and emoji sequences.
A text editor joins the scalars into a String and edits its Character boundaries. Ordinary bracketed pastes deliver one String. Large pastes stream in chunks of up to 64 KiB,
without splitting UTF-8 scalars or CRLF. Each chunk is paste text. At a
caller-chosen Escape timeout, check `hasPendingEscape` before calling `flush()`.
At end of input, typed flush commits a lone Escape and discards incomplete controls, UTF-8
and the buffered tail of an unfinished paste. Raw flush returns any pending bytes.
CAN and SUB cancel an unfinished control. Ctrl+C and Ctrl+D reach the application
even during a partial report. Inside bracketed paste all four bytes remain paste data.
Both decoders bound incomplete CSI storage. The CSI final byte ends even an unrecognized
control, so the next ordinary key is available immediately. The raw decoder forwards the
original bytes of unrecognized and oversized controls in order. Unknown buttons, invalid
coordinates and oversized SGR reports produce no pointer action. A wheel report produces
a single direction. See [ECMA-48 §5.4](https://ecma-international.org/wp-content/uploads/ECMA-48_5th_edition_june_1991.pdf#page=24).

For a confirmation dialog, create `TerminalHitMap<String>(exclusiveScope: "confirm")` and
register dialog targets with `scope: "confirm"`. Background targets stay out of that map,
including at points outside the dialog frame. Drawing a `TerminalModal` leaves other panes
interactive unless the app chooses an exclusive scope. Pass the full terminal size to
`pointer.update(_:terminalSize:)`, even for a small canvas. Read the output dimensions with `TerminalSize.read()` before handling each input batch. If the size changed before the resize notification arrived, redraw and discard that batch's pointer coordinates. Its keyboard events are still valid. Call `pointer.cancel()` on a
resize notification so a resize and return between reads also cancels the press. Cancel on
screen replacement or reporting shutdown. Removing or disabling the captured ID, covering
all its primary-input cells, or switching exclusive scope in `update(_:)` also cancels it.
A stable ID keeps capture while any of its cells can receive a primary press.
For a primary-button action, commit only on `.release(id, inside: true)`. Drag motion
and outside release go to the original captured ID.

## Reading drawing results

- Keep the layout returned by the draw. Wrapping, column offsets and scroll movement use the
  requested frame. The scroll layout's `visibleFrame` and `visibleRowRange` account for the canvas
  edges. A row keeps its original index even when earlier rows fall above the canvas.
  For a separately measured scroll layout, `clipped(to:)` takes a canvas or parent rectangle.
- For a custom text action, `canvas.draw(_:in:clippedTo:style:)` returns the frame of the
  characters it actually drew. Register that frame as the action's target. Supply a parent
  clip when only part of the row belongs to the surface.
- Register scrolling surfaces with `map.addScrollLayout(_:clippedTo:scope:id:)`.
  Draw and register nested controls in the same order. Apply `verticalMovement` for a wheel
  or the scrollbar part's `movement` for a click. On a thumb press keep a `TerminalScrollbarDrag`
  and pass each pointer line and the current layout to `offset(at:in:)` through release. Selection, keyboard focus and
  following newly appended content belong to the application.
- For a list, `visibleIndex(at:)` on its drawn layout returns the original item index.
  Pass the layout from the last table draw to `cell(at:in:)` or `cellFrames(forRow:in:)`.
  It retains the column positions on screen even if you change the table before repainting.
  Column frames retain their original indices. A fully clipped column has an empty frame.
  The fixed header, selection gutter, inter-column spacing and unused rows have no cell hit.
  A custom input and a button on the same row each get their own ID and clipped frame.
- Text viewport and modal layouts expose `sourceRows` and `textHit(at:)`. A hit returns the
  input-line index, the original Character range and its screen frame. Embedded newlines
  count in source offsets. Skipped word-break whitespace, synthetic indents and partially
  clipped glyphs have no source hit. For a custom surface, use
  `TerminalTextLayout.wrapWithSource(_:width:policy:)` and pass the original row frame and
  the drawing bounds to `hit(at:in:clippedTo:)`.
- Mark a callable `TerminalKeyBindingPresentation` with `isActionable: true`, or set the
  `actionID` of a direct status-bar item. The status bar's `drawWithActionRegions(on:frame:)`
  and the drawn Help modal's `actionRegions` return the ID, enabled state and cells occupied
  by complete visible characters. Use `actionRegions(in:)` to measure a bar before drawing. Register
  `region.action.id` with `isEnabled: region.action.isEnabled`. Call the action by ID after
  release. Descriptive legends and group headings have no targets.

Mouse reporting requires an interactive terminal that implements SGR 1006. Mode 1002 reports
motion with a button held and mode 1003 also reports passive motion. Applications continue
to accept keys when their terminal suppresses reporting. Native text-selection overrides
depend on the emulator and its settings. [XTerm mouse tracking](https://invisible-island.net/xterm/ctlseqs/ctlseqs.html#h2-Mouse-Tracking) · [iTerm2 terminal profile settings](https://iterm2.com/documentation-preferences-profiles-terminal.html)
