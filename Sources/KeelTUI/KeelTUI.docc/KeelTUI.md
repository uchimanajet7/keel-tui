# ``KeelTUI``

A general-purpose terminal user interface toolkit for Swift applications on macOS 26 and later.

## Documentation

See <doc:MouseInput> for standard controls and custom input loops, and <doc:Scrolling> for scrolling and migration notes.
Run `swift run --package-path Examples/Scrolling` from the same checkout to browse walking notes, select a stop, compare spacing 0 and 1, and use **Copy text** to select letters with the terminal.

## Getting started

KeelTUI uses Swift tools version 6.3 and targets macOS 26 or later. Place a new `MyTerminalApp` directory beside a copy of the `keel-tui` repository at the same revision as this guide. Save the following as `MyTerminalApp/Package.swift`. The relative path builds the same KeelTUI source as the examples.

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

Create `MyTerminalApp/Sources/MyTerminalApp/main.swift` and put the following view in it.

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
```

Add the following to `main.swift` to start the terminal application using one of your views as the root view.

```swift
Application(
  rootView: MyTerminalView()
)
.start()
```

To run the app, open a terminal emulator such as macOS's Terminal app, change to your package's directory and run

```bash
swift run
```

The running starter displays `Hello, world!` and `Ctrl+D to quit`. For mouse examples using the local source, run `swift run --package-path Examples/Flags` from the repository root. The [mouse guide](<doc:MouseInput>) includes a complete editor you can use as `main.swift` in a package that depends on this checkout.

For a versioned SwiftPM dependency, choose a tag that provides the APIs your application uses. The Hello program built with release `0.4.0`, which predates mouse support, crashed on launch with Swift 6.4.2 on macOS 27.2.1. [KeelTUI releases](https://github.com/uchimanajet7/keel-tui/releases)

## Terminal presentation primitives

`TerminalStatusBar` measures complete shortcut-and-label items, including outer padding and separators. Full labels are preferred, then lower `retentionPriority` items use compact labels, then lower-priority items are omitted. Later items lose ties. The text and canvas paths use the same resolved item layout.

`TerminalTextLayout` preserves Swift `Character` boundaries, explicit and empty logical lines, styles, and continuation indents. Its `wordBoundary` policy prefers whitespace and hard-wraps unbroken tokens. It is not a complete Unicode line-breaking algorithm. At width zero, each logical input line becomes one empty output line. An over-wide continuation indent is truncated to reserve one content cell. A single `Character` wider than that cell remains atomic, and `TerminalCanvas` draws it only when its complete cell width fits.

`TerminalModal` wraps after allocating its content width and scrollbar gutter. `layout(in:)` exposes the natural height, wrapped and visible lines, and shared scroll state. Rendering does not handle input; the application supplies movement through `scroll(_:in:)` or the returned state.

See <doc:Scrolling> for shared range and movement calculations, immediate overflow indicators,
stable gutter allocation, and state ownership in text viewports, selectable lists,
modals, tables, and declarative scroll views. Height-only slicing saves the normalized
offset and requires mutable component values; `TerminalModalLayout` metadata is
read-only and constructed from a shared scroll layout.

``TerminalScrollbar/contentSpacing`` adds optional blank display cells between
content and the bar for all five components. It defaults to **0**, preserving
existing widths and wrapping; the examples explicitly choose **1** to show
separation. ``TerminalScrollLayout/spacingFrame`` exposes the reserved spacing,
and ``TerminalScrollbar/draw(on:layout:background:)`` clears it using the normal
surface background while drawing the bar. Measurement, clipping, and drawing use
the same final content frame. The scrolling guide explains reservation rules,
spacing reduction in narrow frames, and low-level and declarative examples.

`TerminalKeyBindingPresentation` carries presentation and optional action identity shared by status and grouped-help adapters. Both adapters require an explicit disabled-binding visibility policy.

```swift
import KeelTUI

let bindings = [
  TerminalKeyBindingPresentation(
    id: "help",
    shortcut: "?",
    description: "Show help",
    compactDescription: "Help",
    groupID: "general",
    groupTitle: "General",
    retentionPriority: 50,
    isActionable: true
  )
]

let status = TerminalStatusBar(
  items: bindings.statusBarItems(disabledVisibility: .exclude)
)
let help = TerminalModal(
  title: "Help",
  styledLines: TerminalBindingHelp.lines(
    from: bindings,
    width: 40,
    disabledVisibility: .include
  ),
  preferredWidth: 44,
  maximumHeight: 18
)

print(status.text(width: 40))
print(status.text(width: 9))
let frame = TerminalFrame(column: 0, line: 0, width: 40, height: 6)
var canvas = TerminalCanvas(size: TerminalSize(width: 40, height: 6))
let layout = help.drawWithLayout(on: &canvas, in: frame)
print(canvas.snapshot().text)
print(layout.actionRegions.map(\.action.id))
```

This layout example prints `? Show help` at 40 columns and `? Help` at 9, followed by the Help drawing and its visible action IDs. For live interaction, run `swift run --package-path Examples/Scrolling` from the checkout. Its Help shortcut and clickable footer open the same screen. `Esc` or Close help restores the previous pane and selection.

## Topics

### Application

- ``Application``

### View

- ``View``
- ``ViewBuilder``
- ``Group``
- ``ForEach``
- ``EmptyView``

### Layout

- ``VStack``
- ``HStack``
- ``ZStack``
- ``Spacer``
- ``Divider``
- ``View/frame(width:height:alignment:)``
- ``View/frame(minWidth:maxWidth:minHeight:maxHeight:alignment:)``
- ``View/padding(_:)``
- ``View/padding(_:_:)-43d9i``
- ``View/padding(_:_:)-8kowh``
- ``GeometryReader``
- ``Alignment``
- ``HorizontalAlignment``
- ``VerticalAlignment``
- ``Edges``
- ``Extended``
- ``Size``

### Style

- ``Color``
- ``View/foregroundColor(_:)``
- ``View/background(_:)``
- ``View/border(_:style:)``
- ``BorderStyle``
- ``DividerStyle``

### Text

- ``Text``
- ``View/bold(_:)``
- ``View/italic(_:)``
- ``View/strikethrough(_:)``
- ``View/underline(_:)``

### Controls

- ``ScrollView``
- ``Button``
- ``TextField``
- ``ButtonFocusStyle``
- ``EnvironmentValues/placeholderColor``

### View lifecycle

- ``View/onAppear(_:)``

### Property wrappers

- ``State``
- ``Binding``
- ``ObservedObject``
- ``Environment``
- ``View/environment(_:_:)``
- ``EnvironmentKey``
- ``EnvironmentValues``

### Debugging

- ``log(_:terminator:)``

### Mouse and keyboard input

- <doc:MouseInput>
- ``TerminalMouseMode``
- ``TerminalInputDecoder``
- ``TerminalInputEvent``
- ``TerminalPointerDecoder``
- ``TerminalPointerInput``
- ``TerminalPointerEvent``
- ``TerminalPoint``
- ``TerminalMouseButton``
- ``TerminalMouseModifiers``
- ``TerminalWheelDirection``
- ``TerminalHitMap``
- ``TerminalPointerInteraction``
- ``TerminalPointerGesture``
- ``TerminalScrollTarget``
- ``TerminalScrollbarDrag``
- ``TerminalTextCells``
- ``TerminalTextSelection``
- ``TerminalWrappedLine``
- ``TerminalTextHit``
- ``TerminalBindingAction``
- ``TerminalActionRegion``
- ``TerminalKey``
- ``TerminalKeyDecoder``
- ``TerminalLifecycle``

### Terminal primitives

- <doc:Scrolling>
- ``TerminalScrollState``
- ``TerminalScrollMovement``
- ``TerminalScrollLayout``
- ``TerminalScrollbar``
- ``TerminalScrollbarStyle``
- ``TerminalScrollbarGeometry``
- ``TerminalScrollbarVisibility``
- ``TerminalScrollbarGutter``
- ``TerminalTextViewport``
- ``TerminalTextViewportLayout``
- ``TerminalSelectableList``
- ``TerminalTable``
- ``TerminalCanvas``
- ``TerminalDisplayWidth``
- ``TerminalStatusBar``
- ``TerminalStatusBarItem``
- ``TerminalTextLayout``
- ``TerminalTextWrapPolicy``
- ``TerminalStyledTextSegment``
- ``TerminalModal``
- ``TerminalModalLine``
- ``TerminalModalLayout``
- ``TerminalKeyBindingPresentation``
- ``TerminalKeyBindingPresentationAdapter``
- ``TerminalBindingHelp``
- ``TerminalDisabledBindingVisibility``
- ``TerminalBindingHelpKeyColumnScope``
