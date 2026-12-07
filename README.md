# KeelTUI

KeelTUI is a general-purpose terminal user interface toolkit for Swift applications on macOS 26 and later. It provides a declarative, SwiftUI-inspired API together with reusable lower-level terminal primitives.

## Requirements

- macOS 26 or later
- Swift 6.3 or later, using Swift 6 language mode

## Features

- Declarative view composition with `View`, `@ViewBuilder`, stacks, groups, conditionals, and collections
- State management with `@State`, `@Binding`, `@Environment`, and `@ObservedObject`
- Layout with frames, padding, alignment, spacers, dividers, and geometry readers
- Interactive controls including buttons, text fields, focus movement, and scrolling
- ANSI, xterm, and TrueColor output, plus text and border styling
- Terminal canvas and plain-text or ANSI snapshots
- Unicode-aware display-width handling
- Keyboard decoding, focus coordination, selectable lists, and text viewports
- Shared scroll ranges, viewport-sized movement, and configurable scrollbars with stable gutters and content spacing
- Tables, panes, modals, status bars, and terminal lifecycle management

## Getting started

Place a new `MyTerminalApp` directory beside a copy of the `keel-tui` repository at the same revision as this guide. Save the following as `MyTerminalApp/Package.swift`. The relative path builds the same KeelTUI source as the examples.

```swift
// swift-tools-version: 6.3

import PackageDescription

let package = Package(
    name: "MyTerminalApp",
    platforms: [
        .macOS(.v26)
    ],
    dependencies: [
        .package(path: "../keel-tui")
    ],
    targets: [
        .executableTarget(
            name: "MyTerminalApp",
            dependencies: [
                .product(name: "KeelTUI", package: "keel-tui")
            ]
        )
    ]
)
```

Save the following as `MyTerminalApp/Sources/MyTerminalApp/main.swift`.

```swift
import KeelTUI

struct MyTerminalView: View {
    var body: some View {
        VStack {
            Text("Hello, world!")
            Text("Ctrl+D to quit")
        }
    }
}

Application(rootView: MyTerminalView()).start()
```

In your terminal, change to `MyTerminalApp` and run the executable. Press Ctrl+D to quit.

```bash
swift run
```

For a versioned SwiftPM dependency, choose a tag that provides the APIs your application uses. The Hello program built with release `0.4.0`, which predates mouse support, crashed on launch with Swift 6.4.2 on macOS 27.2.1. [KeelTUI releases](https://github.com/uchimanajet7/keel-tui/releases)

## Mouse input

For a ready-to-run local example, run `swift run --package-path Examples/Numbers` from the repository root. To run the following program in your own executable package with this checkout, use `.package(path: "/path/to/keel-tui")` as its dependency and put the program in `main.swift`.

Click **[Add 1]** once to change **Count 0** to **Count 1**. Pressing inside and releasing outside cancels. Enter activates the focused button.

```swift
import KeelTUI

struct Counter: View {
    @State var count = 0
    var body: some View {
        VStack {
            Text("Count \(count)")
            Button("[Add 1]") { count += 1 }
            Text("Ctrl+D to quit")
        }
    }
}

Application(rootView: Counter(), mouseMode: .buttonMotion).start()
```

For a field with selection and an Add button, see [Notes](Sources/KeelTUI/KeelTUI.docc/MouseInput.md#declarative-controls). To try the wheel, see the item picker below.

Mouse reporting defaults to off. For a custom input loop, `TerminalInputDecoder` delivers
ordered key, pointer and paste events. `TerminalPointerDecoder` can forward the original
non-pointer bytes to an existing parser. The mouse guide includes a compilable loop and the
layout APIs for custom actions. Use the returned drawing results for pointer targets when
a row, column, or action label extends beyond the canvas. [Mouse input](Sources/KeelTUI/KeelTUI.docc/MouseInput.md)

## Reusable terminal presentation primitives

`TerminalStatusBar` resolves complete items before it draws. It measures display cells for both outer padding and inter-item separators, shows full labels when they fit, then compacts lower-priority items, and finally omits lower-priority items. Larger `retentionPriority` values are retained longer; when priorities match, later items compact or disappear first. A shortcut, its separating space, and its selected label are always one indivisible item.

`TerminalTextLayout` wraps styled `Character` values without splitting extended grapheme clusters. It preserves explicit newlines and empty lines, carries segment styles across wraps, and supports a styled continuation indent. The `.wordBoundary` policy prefers whitespace boundaries and hard-wraps long tokens; it is deliberately a practical terminal policy rather than a complete Unicode line-breaking implementation. At width zero, each logical input line resolves to one empty output line. A continuation indent is truncated to reserve one content cell. If a single `Character` is wider than the available width, layout keeps it atomic and `TerminalCanvas` leaves it undrawn unless all of its cells fit.

`TerminalModal.layout(in:)` chooses the modal width, allocates the scrollbar gutter, wraps at the resulting content width, applies height bounds, and returns normalized viewport metadata. The renderer is stateless: the application owns key handling and uses `scroll(_:in:)` or moves the returned state to supply the next offset.

This standalone `main.swift` displays **Refreshes: 0**. Press `r` or click the highlighted Refresh label to increment it. At 40 columns the footer shows `r Refresh data` and `q Quit`. At 12 only `q Quit` fits. Press `q` or click Quit to return to the shell. Both input paths dispatch the descriptor's ID. The [Scrolling example](Examples/Scrolling) also redraws immediately on resize and includes grouped input help.

```swift
import Foundation
import KeelTUI

let bindings = [
    TerminalKeyBindingPresentation(id: "refresh", shortcut: "r", description: "Refresh data",
        compactDescription: "Refresh", groupID: "general", groupTitle: "General", isActionable: true),
    TerminalKeyBindingPresentation(id: "quit", shortcut: "q", description: "Quit",
        groupID: "general", groupTitle: "General", retentionPriority: 100, isActionable: true)
]
let status = TerminalStatusBar(items: bindings.statusBarItems(disabledVisibility: .exclude),
                               shortcutStyle: TerminalStyle(isReversed: true),
                               labelStyle: TerminalStyle(isReversed: true))

enum InputUpdate: Sendable {
    case bytes(Data)
    case resize
}

@MainActor func runStatus() async throws {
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
    let session = TerminalLifecycle()
    guard session.enter(mouseMode: .buttonMotion) else { return }
    defer { session.restore() }
    var updates = 0
    var decoder = TerminalInputDecoder()
    var pointer = TerminalPointerInteraction<String>()
    var paintedSize: TerminalSize?

    @discardableResult func draw(onlyIfResized: Bool = false) throws -> Bool {
        guard let terminalSize = TerminalSize.read() else { return false }
        if onlyIfResized && terminalSize == paintedSize { return false }
        let size = TerminalSize(width: min(40, terminalSize.width), height: min(2, terminalSize.height))
        var canvas = TerminalCanvas(size: size)
        let bar = TerminalFrame(column: 0, line: max(0, size.height - 1), width: size.width, height: 1)
        canvas.draw("Refreshes: \(updates)", column: 0, line: 0, maxWidth: size.width)
        var map = TerminalHitMap<String>()
        for region in status.drawWithActionRegions(on: &canvas, frame: bar) {
            map.add(region.action.id, in: region.frame, isEnabled: region.action.isEnabled)
        }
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
            let action: String?
            switch event {
            case .key(.character(let key)): action = bindings.first { $0.shortcut == String(key) }?.id
            case .key(.ctrlC), .key(.ctrlD): return
            case .pointer(let report):
                guard !resized, case .release(let id, inside: true) = pointer.handle(report) else { continue }
                action = id
            default: continue
            }
            if action == "quit" { return }
            if action == "refresh" {
                updates += 1
                try draw()
            }
        }
    }
}
try await runStatus()
```

## Shared scrolling

`TerminalScrollState` owns normalized content/viewport lengths, offset, visible
range, and before/after flags. It supports unit and viewport-sized page movement,
endpoints, and range revelation. `TerminalScrollbar` supplies geometry and drawing
without choosing keys, focus, selection, or follow-the-end behavior.

Text viewports, selectable lists, modals, tables, and declarative `ScrollView` use
the shared calculations. Indicators appear on initial overflow, including in
unfocused panes. `visibility: .whenNeeded` / `.hidden` controls drawing;
`gutter: .automatic` / `.stable` controls reservation; `contentSpacing` sets the
blank display cells between content and the one-column bar. It defaults to **0**,
preserving existing widths and wrapping. The example explicitly chooses **1** to
show separation; this is optional, not a universal terminal convention.

A stable gutter reserves both spacing and the bar even when content fits or
visibility is hidden. An automatic gutter with `.whenNeeded` measures without
reservation first and reserves both only on overflow, then remeasures at the final
content width. Hidden automatic gutters reserve neither. Negative spacing acts as
zero; oversized spacing shrinks before content, without integer overflow. With a
reserved bar, widths 2 and 1 yield content widths 1 and 0, with no spacing. Zero
width or height draws nothing, and zero content width has an empty visible range.

```swift
import KeelTUI

var text = TerminalTextViewport(
    lines: ["Ferries leave at dawn.", "Follow the blue rail.", "Cafe\u{301} (accented e)."],
    scrollbar: TerminalScrollbar(visibility: .whenNeeded, gutter: .stable, contentSpacing: 1)
)
let frame = TerminalFrame(column: 0, line: 0, width: 24, height: 2)
var canvas = TerminalCanvas(size: TerminalSize(width: 24, height: 2))
text.draw(on: &canvas, frame: frame)
print(canvas.snapshot().text)
text.handle(.pageDown, in: frame)
text.draw(on: &canvas, frame: frame)
print(canvas.snapshot().text)
```

The first snapshot shows `Ferries leave at dawn.` and `Follow the blue rail.`. Page Down reveals `Café (accented e).`. The final letter of Café combines an e and an acute accent.

Low-level callers use `TerminalScrollbar.layout(in:offset:measure:)` for the final
measurement width, then clip drawing to `layout.contentFrame` and call
`scrollbar.draw(on: &canvas, layout: layout)`. Its read-only `spacingFrame` and
`scrollbarFrame` share that calculation. Spacing is cleared with the normal surface
background, independently of selection. Pass `background:` for a custom canvas
surface. The existing `draw(on:frame:state:)` still draws only in the supplied bar
frame. See the guide below for a complete low-level example.

This runnable item picker shows up to eight rows. Click anywhere on Item 5 to move `(*)` and change the fixed readout to `Selected: Item 5`. Wheel to browse other rows while retaining that selection.

```swift
import KeelTUI

struct ItemPicker: View {
    @State private var selected = 1

    var body: some View {
        GeometryReader { size in picker(narrow: size.width < 32) }
    }

    private func picker(narrow: Bool) -> some View {
        VStack {
            Text("Select an item").bold()
            Text("Selected: Item \(selected)")
            ScrollView(scrollbar: TerminalScrollbar(gutter: .stable, contentSpacing: 1)) {
                ForEach(1 ... 40, id: \.self) { index in
                    Button(action: { selected = index }) {
                        Text("\(index == selected ? "(*)" : "( )") Item \(index)")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxHeight: 8)
            if narrow {
                Text("Wheel to browse")
                Text("Ctrl+D to quit")
            } else {
                Text("Wheel to browse · Ctrl+D to quit")
            }
        }
    }
}

Application(rootView: ItemPicker(), mouseMode: .buttonMotion).start()
```

See the [scrolling guide](Sources/KeelTUI/KeelTUI.docc/Scrolling.md) for units,
state ownership, layout order, low-level drawing and movement examples, zero-size
behavior, and [migration notes](Sources/KeelTUI/KeelTUI.docc/Scrolling.md#migrating-from-020-to-030).

## API documentation

The [DocC catalog](Sources/KeelTUI/KeelTUI.docc) is the source for the generated
reference in [`docs/`](docs). Generate the reference for static hosting with:

```sh
swift package --allow-writing-to-directory ./docs \
    generate-documentation --target KeelTUI --output-path ./docs \
    --disable-indexing --transform-for-static-hosting --hosting-base-path keel-tui \
    --warnings-as-errors
```

If the selected Command Line Tools do not provide `docc`, prefix the command with
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` to use an installed
Xcode toolchain.

This prepares static files; publishing them requires a separately configured web
host. For a local preview, run `swift package preview-documentation --target KeelTUI`
and open the URL printed by the command.

## Examples

The repository includes five executable example packages. All five can be operated at 40 columns by 14 rows or 80 columns by 24 rows. At 80 columns by 8 rows the editors use compact layouts and the color table pages through its rows.

- [Colors](Examples/Colors) shows 16 named ANSI colors and their foreground/background codes. Narrow terminals use a table. Short terminals offer keyboard paging.
- [Flags](Examples/Flags) lets you click a stripe to choose which one the palette edits. Adding a stripe or changing pages keeps the selection. Removing the selected stripe selects the next one, or the previous one at the end. An empty flag has no selection.
- [Numbers](Examples/Numbers) reveals the last number after adding or removing one. Wheel over the list to browse earlier entries.
- [ToDoList](Examples/ToDoList) starts in the New task field. Enter or Add task saves it, Delete removes one row, and Undo restores its place.
- [Scrolling](Examples/Scrolling) lets you browse 12 walks and 60 distinct stops. A `›` marks the selected stop. To copy part of a name or note, choose **Copy text** (`c`), drag over the letters, press **Cmd+C**, then **Esc** to return.

From the repository root, run the command for the example you want to try.
If you are already in the example's directory, run `swift run`.

| Example | Command from the repository root |
| --- | --- |
| Colors | `swift run --package-path Examples/Colors` |
| Flags | `swift run --package-path Examples/Flags` |
| Numbers | `swift run --package-path Examples/Numbers` |
| ToDoList | `swift run --package-path Examples/ToDoList` |
| Scrolling | `swift run --package-path Examples/Scrolling` |

On macOS, if `swift run` reports `ld: warning: search path '…' not found` for a
path under `/Library/Developer/CommandLineTools`, set `DEVELOPER_DIR` to Xcode's
`Contents/Developer` directory for that command. For example, this starts
ToDoList with Xcode installed at `/Applications/Xcode.app`.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift run --package-path Examples/ToDoList
```

From the repository root, run the library tests with `swift test`, the Flags tests with
`swift test --package-path Examples/Flags`, and the Scrolling tests with
`swift test --package-path Examples/Scrolling`. If the selected Command Line Tools lack
XCTest, use an installed Xcode toolchain, for example
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`.

To build the published README and DocC starter programs and exercise their resize behavior in a pseudo-terminal, run `python3 Tests/Integration/documented_examples.py` from the repository root with the same Xcode toolchain.

### Colors

![ANSI color cards showing swatches, names and foreground and background codes](Examples/Colors/screenshot.png)

### Flags

![Three flag stripes after Add stripe, with the second stripe still marked and the palette labeled Color for stripe 2](Examples/Flags/screenshot.png)

### ToDoList

![Task editor with a bordered input, Add task, and separate Delete buttons](Examples/ToDoList/screenshot.png)

Berth uses KeelTUI.

## Provenance

KeelTUI is derived from [rensbreur/SwiftTUI](https://github.com/rensbreur/SwiftTUI), licensed under the MIT License. The original SwiftTUI copyright and license notice are preserved.

[TUIkit](https://github.com/phranck/TUIkit) was consulted only as a feature, user-experience, and behavior reference. No TUIkit source code is included in KeelTUI.

See [LICENSE](LICENSE) and [NOTICE](NOTICE) for attribution and license details.

## Contributing

Contributions that improve KeelTUI as a reusable, general-purpose terminal UI toolkit are welcome.
