import Darwin
import XCTest
@testable import KeelTUI

@MainActor
final class ApplicationMouseTests: XCTestCase {
    private func report(_ column: Int, _ line: Int, _ code: Int = 0, release: Bool = false) -> String {
        "\u{1b}[<\(code);\(column + 1);\(line + 1)\(release ? "m" : "M")"
    }

    private func click(_ column: Int, _ line: Int) -> String {
        report(column, line) + report(column, line, release: true)
    }

    // A full field repaint emits one glyph per Character, skipping wide-glyph continuation cells.
    private func highlightedOffsets(in writes: [String]) -> [Int] {
        var inverted = false, offset = 0, selected: [Int] = []
        for write in writes {
            switch write {
            case "\u{1b}[7m": inverted = true
            case "\u{1b}[27m": inverted = false
            default:
                guard !write.hasPrefix("\u{1b}") else { continue }
                if inverted { selected.append(offset) }
                offset += write.count
            }
        }
        return selected
    }

    func testDoubleClickSelectsThenOpensTheRedrawnStopOnce() {
        struct Stops: View {
            @State var selected = ""
            @State var stop = "Pier"
            @State var route = "Harbor"
            @State var visible = true
            let select: (String) -> Void
            let open: (String) -> Void

            var body: some View {
                let selectionAtDraw = selected
                return VStack {
                    if visible {
                        Button(stop) { selected = stop; select(stop) }
                            .onDoubleClick(id: stop, in: route) { open(selectionAtDraw) }
                    }
                }
            }
        }
        var selected: [String] = [], opened: [String] = []
        let stops = Stops(select: { selected.append($0) }, open: { opened.append($0) })
        let app = Application(rootView: stops, runLoopType: .dispatch, mouseMode: .buttonMotion,
                              interaction: .init(clickInterval: .milliseconds(400)), write: { _ in })
        app.display(size: Size(width: 12, height: 2))
        let start = ContinuousClock.now
        func send(_ bytes: String, _ ms: Int) {
            app.receive(Data(bytes.utf8), receivedAt: start + .milliseconds(ms))
        }
        send(click(0, 0), 0)
        XCTAssertEqual(selected, ["Pier"])
        XCTAssertTrue(opened.isEmpty)
        send(click(1, 0) + click(1, 0), 400)
        XCTAssertEqual(selected, ["Pier"])
        XCTAssertEqual(opened, ["Pier"])
        send(click(1, 0), 801)
        stops.stop = "Ferry"
        send(click(1, 0), 810)
        stops.route = "Another route"
        send(click(1, 0), 820)
        XCTAssertEqual(selected, ["Pier", "Pier", "Ferry", "Ferry"])
        XCTAssertEqual(opened, ["Pier"])
        send(click(1, 0) + " \r", 830)
        XCTAssertEqual(opened, ["Pier", "Ferry"])
        XCTAssertEqual(selected.suffix(2), ["Ferry", "Ferry"])
        send(click(1, 0), 850)
        stops.visible = false
        send("", 860)
        stops.visible = true
        send(click(1, 0), 870)
        app.display(size: Size(width: 13, height: 2))
        send(click(1, 0), 880)
        XCTAssertEqual(opened, ["Pier", "Ferry"])
        XCTAssertEqual(selected.count, 9)
    }

    func testDeclarativeClickInterruptionsCannotOpenARow() {
        let press = report(1, 0), release = report(1, 0, release: true)
        let interruptions = [
            report(1, 0, 65), "\t", "\u{1b}[200~x\u{1b}[201~",
            click(15, 0), press + report(15, 0, release: true),
            press + report(2, 0, 32) + release,
            report(1, 0, 1) + report(1, 0, 1, release: true),
            report(1, 0, 2) + report(1, 0, 2, release: true),
            report(1, 0, 4) + report(1, 0, 4, release: true),
            click(9, 0), click(1, 1),
        ]
        for interruption in interruptions {
            var opened = 0
            let rows = VStack {
                Button("Harbor walk") {}.onDoubleClick(id: 1, in: "stops") { opened += 1 }
                Button("Tide clock") {}.onDoubleClick(id: 2, in: "stops") { opened += 1 }
            }
            let app = Application(rootView: rows, runLoopType: .dispatch, mouseMode: .buttonMotion,
                                  interaction: .init(clickInterval: .seconds(1)), write: { _ in })
            app.display(size: Size(width: 20, height: 2))
            app.receive(Data((press + release + interruption + press + release).utf8))
            XCTAssertEqual(opened, 0, interruption.debugDescription)
        }
    }

    func testRedrawnButtonUsesLatestActionAndRejectsReplacementsAndOutsideRelease() {
        struct Buttons: View {
            @State var revision = 0
            let action: (Int) -> Void
            let hover: () -> Void

            var body: some View {
                let current = revision
                return VStack {
                    Button("Change") { revision += 1 }
                    if current < 2 {
                        Button("Run", hover: hover) { action(current) }
                    } else {
                        Button("New", hover: hover) { action(current) }
                    }
                }
            }
        }
        for loop in [Application.RunLoopType.dispatch, .cocoa] {
            var calls: [Int] = [], focuses = 0
            let app = Application(rootView: Buttons(action: { calls.append($0) }, hover: { focuses += 1 }),
                                  runLoopType: loop, mouseMode: .allMotion, write: { _ in })
            app.display(size: Size(width: 15, height: 6))
            func send(_ string: String) { app.receive(Data(string.utf8)) }
            send(report(1, 1, 35))
            XCTAssertEqual(focuses, 0)
            send(report(1, 1) + "\r" + report(1, 1, release: true))
            XCTAssertEqual(calls, [1])
            XCTAssertEqual(focuses, 1)
            send(" " + report(1, 1) + report(12, 5, 32) + report(12, 5, release: true))
            XCTAssertEqual(calls, [1,1])
            send("\u{1b}[A" + report(1, 1) + "\r" + report(1, 1, release: true))
            XCTAssertEqual(calls, [1,1])
            send(click(1, 1) + "\r")
            XCTAssertEqual(calls, [1,1,2,2])
            send(report(1, 1))
            app.display(size: Size(width: 16, height: 5))
            send(report(1, 1, release: true))
            XCTAssertEqual(calls, [1,1,2,2])
        }
    }

    func testFocusCallbackCanUpdateOrRemoveTheButtonBeforeActivation() {
        struct Actions: View {
            @State var focused = false
            let remove: Bool
            let moves: Bool
            let action: (Bool) -> Void
            var body: some View {
                let value = focused
                return VStack {
                    Button("Other") {}
                    if !remove || !focused {
                        Button("Target", hover: { focused = true }) { action(value) }
                            .padding(.left, focused && moves ? 12 : 0)
                    }
                }
            }
        }
        for (remove, moves) in [(false, false), (false, true), (true, true)] {
            var calls: [Bool] = []
            let app = Application(rootView: Actions(remove: remove, moves: moves, action: { calls.append($0) }),
                                  runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
            app.display(size: Size(width: 24, height: 2))
            app.receive(Data(click(1, 1).utf8))
            XCTAssertEqual(calls, remove ? [] : [true])
        }
    }

    func testKeyedRowsKeepTheirControlsAndFocusAcrossMoves() {
        struct Rows: View {
            @State var ids = [1, 2, 3]
            let record: (Int) -> Void
            var body: some View {
                VStack {
                    ForEach(ids, id: \.self) { id in
                        Text("Header \(id)")
                        Button("Row \(id)") { record(id) }.padding(.left, 1)
                    }
                }
            }
        }
        var calls: [Int] = []
        let rows = Rows { calls.append($0) }
        let app = Application(rootView: rows, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
        app.display(size: Size(width: 16, height: 8))
        app.receive(Data(report(2, 1).utf8))
        rows.ids = [2, 3, 1]
        app.receive(Data((" " + report(2, 5, release: true)).utf8))
        XCTAssertEqual(calls, [1, 1])
        app.receive(Data(report(2, 5).utf8))
        rows.ids = [2, 3]
        app.receive(Data())
        rows.ids = [2, 3, 1]
        app.receive(Data(report(2, 5, release: true).utf8))
        XCTAssertEqual(calls, [1, 1])
    }

    func testMutatingAReferenceRowsIDCancelsThePressOnItsPreviousIdentity() {
        final class Row {
            var id = 1
        }
        struct Scene: View {
            let row: Row
            let record: (Int) -> Void
            @State var revision = 0
            var body: some View {
                VStack {
                    Text("Revision \(revision)")
                    ForEach([row], id: \.id) { row in
                        let id = row.id
                        Button("Row \(id)") { record(id) }
                    }
                }
            }
        }
        var calls: [Int] = []
        let row = Row()
        let scene = Scene(row: row, record: { calls.append($0) })
        let app = Application(rootView: scene, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
        app.display(size: Size(width: 16, height: 3))
        app.receive(Data(report(1, 1).utf8))
        row.id = 8
        scene.revision += 1
        app.receive(Data(report(1, 1, release: true).utf8))
        XCTAssertTrue(calls.isEmpty)
        app.receive(Data(click(1, 1).utf8))
        XCTAssertEqual(calls, [8])
    }

    func testStreamedInsertionPreservesTheSuffixAcrossGraphemeAndPasteBoundaries() {
        for suffix in ["🇺🇸B", "👨‍💻Z"] {
            for insertion in ["🇯🇵", "👩‍💻", String(repeating: "a", count: 65_532) + "🇯🇵"] {
                var draft = suffix
                var saved = ""
                let field = TextField(text: Binding(get: { draft }, set: { draft = $0 })) { saved = draft }
                let app = Application(rootView: field, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
                app.display(size: Size(width: 24, height: 1))
                app.receive(Data(click(0, 0).utf8))
                if insertion.utf8.count > 65_536 {
                    app.receive(Data(("\u{1b}[200~" + insertion + "\u{1b}[201~").utf8))
                } else {
                    for byte in insertion.utf8 { app.receive(Data([byte])) }
                }
                app.receive(Data([13]))
                XCTAssertTrue(saved.utf8.elementsEqual((insertion + suffix).utf8),
                              "Saved bytes differ after inserting \(insertion.utf8.count) bytes before \(suffix)")
            }
        }
    }

    func testEmojiPresentationOccupiesTheSameTwoCellsInDrawingAndHitTesting() {
        for glyph in ["🇯🇵", "❤️", "✈️", "1️⃣", "1\u{20e3}"] {
            var calls: [String] = []
            let app = Application(rootView: HStack(spacing: 0) {
                Text(glyph)
                Button("A") { calls.append("A") }
                Button("B") { calls.append("B") }
            }, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
            app.display(size: Size(width: 8, height: 1))
            XCTAssertEqual(TerminalDisplayWidth.width(of: glyph), 2, glyph)
            app.receive(Data(click(1, 0).utf8))
            XCTAssertTrue(calls.isEmpty, glyph)
            app.receive(Data(click(2, 0).utf8))
            XCTAssertEqual(calls, ["A"], glyph)
            app.receive(Data(click(3, 0).utf8))
            XCTAssertEqual(calls, ["A", "B"], glyph)
        }
        for narrow in ["A", "7", "❤", "✈︎", "e\u{301}"] {
            XCTAssertEqual(TerminalDisplayWidth.width(of: narrow), 1, narrow)
        }
    }

    func testCapturedThumbUsesTheCurrentContentLength() {
        struct Feed: View {
            @State var count = 16
            let record: (Int) -> Void
            var body: some View {
                ScrollView(scrollbar: .init(gutter: .stable)) {
                    ForEach(1...count, id: \.self) { row in Button("Row \(row)") { record(row) } }
                }
            }
        }
        var calls: [Int] = []
        let feed = Feed { calls.append($0) }
        let app = Application(rootView: feed, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
        app.display(size: Size(width: 24, height: 8))
        app.receive(Data(report(23, 2).utf8))
        feed.count = 40
        app.receive(Data((report(25, 10, 32) + report(25, 10, release: true) + click(2, 7)).utf8))
        XCTAssertEqual(calls, [40])
    }

    func testKeyboardFocusRevealsTheInnerButtonThroughBothScrollViews() throws {
        let node = Node(view: ScrollView {
            Button("First") {}
            ForEach(1...10, id: \.self) { _ in Text("Filler") }
            ScrollView {
                ForEach(1...7, id: \.self) { id in Button("Inner \(id)") {} }
            }.frame(height: 3)
        }.view)
        node.build()
        let root = try XCTUnwrap(node.control)
        let window = Window()
        window.addControl(root)
        root.layout(size: Size(width: 28, height: 6))
        let first = try XCTUnwrap(root.firstSelectableElement)
        window.focus(first)
        let next = try XCTUnwrap(first.selectableElement(below: 0))
        window.focus(next)
        var painted = ControlPointerLayout()
        painted.collect(root, parent: .init(column: 0, line: 0), clip: .init(column: 0, line: 0, width: 28, height: 6))
        XCTAssertNotNil(painted.origins[ObjectIdentifier(next)])
    }

    func testFirstPaintAndFirstClickUseTheMeasuredGeometryOnStartAndResize() {
        var output = "", calls: [String] = []
        let app = Application(rootView: GeometryReader { size in
            if size.width < 20 {
                Button("Narrow") { calls.append("narrow") }
            } else {
                Button("Wide") { calls.append("wide") }.padding(.left, 8)
            }
        }, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { output += $0 })
        for (width, expected, other, column) in [(40, "Wide", "Narrow", 8), (12, "Narrow", "Wide", 0)] {
            output = ""
            app.display(size: Size(width: Extended(width), height: 3))
            XCTAssertTrue(output.contains(expected), output)
            XCTAssertFalse(output.contains(other), output)
            app.receive(Data(click(column, 0).utf8))
            XCTAssertEqual(calls.last, expected.lowercased())
        }
    }

    func testReadBeforeResizeNotificationCancelsStalePointerAndPreservesKeys() {
        var calls = 0
        let app = Application(rootView: Button("Run") { calls += 1 }, runLoopType: .dispatch,
                              mouseMode: .buttonMotion, write: { _ in })
        app.display(size: Size(width: 10, height: 2))
        app.receive(Data(report(0, 0).utf8))
        let stale = report(0, 0, release: true) + click(1, 0)
        app.receive(Data((stale + " ").utf8), terminalSize: Size(width: 20, height: 3))
        XCTAssertEqual(calls, 1)
        app.receive(Data(click(1, 0).utf8), terminalSize: Size(width: 20, height: 3))
        XCTAssertEqual(calls, 2)
    }

    func testOnlyTheFrontPaintedTargetReceivesTheClick() {
        var calls: [String] = []
        let app = Application(rootView: ZStack {
            Button("Behind") { calls.append("behind") }
            Button("Top") { calls.append("top") }
            Text("X")
        }, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
        app.display(size: Size(width: 12, height: 3))
        app.receive(Data((click(0, 0) + click(1, 0) + click(4, 0)).utf8))
        XCTAssertEqual(calls, ["top", "behind"])
    }

    func testDefaultPathAndWideLabelBesideButton() {
        for mode in [TerminalMouseMode.disabled, .buttonMotion] {
            var count = 0
            var output = ""
            let app = Application(rootView: HStack(spacing: 0) {
                Text("日")
                Button("OK") { count += 1 }
            }, runLoopType: .dispatch, mouseMode: mode, write: { output += $0 })
            XCTAssertTrue(output.isEmpty)
            app.display(size: Size(width: 8, height: 2))
            XCTAssertTrue(output.contains("日"))
            XCTAssertFalse(output.contains("\u{1b}[?100"))
            app.receive(Data((click(1, 0) + click(2, 0) + " ").utf8))
            XCTAssertEqual(count, mode == .disabled ? 1 : 2)
        }
    }

    func testFieldSelectsWholeCharactersReplacesPastesAndSubmitsExactlyOnce() {
        var values: [String] = []
        var output = ""
        let app = Application(rootView: TextField(placeholder: "名前") { values.append($0) },
                              runLoopType: .dispatch, mouseMode: .buttonMotion, write: { output += $0 })
        app.display(size: Size(width: 22, height: 2))
        func send(_ text: String) { app.receive(Data(text.utf8)) }
        send(click(1, 0) + "A日本B")
        send(report(1, 0) + report(4, 0, 32) + report(4, 0, release: true))
        XCTAssertTrue(output.contains("\u{1b}[7m"))
        XCTAssertTrue(output.contains("\u{1b}[4m"))
        send("海\r")
        XCTAssertEqual(values, ["A海B"])
        send("Ae\u{301}👩‍💻B")
        send(report(3, 0) + report(1, 0, 32) + report(1, 0, release: true))
        send("\u{7f}\r")
        XCTAssertEqual(values.last, "AB")
        send("A日本B" + report(4, 0) + report(1, 0, 32) + report(1, 0, release: true))
        let paste = "\u{1b}[200~海\n\u{1b}[<0;3;2M\u{1b}[201~"
        for byte in paste.utf8 { app.receive(Data([byte])) }
        XCTAssertEqual(values.count, 2)
        send("\r\r")
        XCTAssertEqual(values, ["A海B", "AB", "A海 [<0;3;2MB", ""])
    }

    func testDoubleClickedFieldAndCustomEditorSelectAndEditTheSameCharacters() {
        let words = "Cafe\u{301} 日本 👩‍💻!  Z"
        let paste = "\u{1b}[200~海\n\u{1b}[<0;1;1M\u{1b}[201~"
        let cases: [(String, Int, Range<Int>, String)] = [
            (words, 0, 0..<4, "X"), (words, 3, 0..<4, "é"),
            (words, 8, 5..<7, "\u{7f}"), (words, 11, 8..<9, paste),
            (words, 12, 9..<10, "X"), (words, 14, 11..<12, "X"),
            (words, 16, 13..<13, "X"), ("", 0, 0..<0, "X"),
        ]
        for (text, column, expected, edit) in cases {
            var draft = text, submissions: [String] = [], writes: [String] = []
            let field = TextField(text: Binding(get: { draft }, set: { draft = $0 })) { submissions.append(draft) }
            let app = Application(rootView: field, runLoopType: .dispatch, mouseMode: .buttonMotion,
                                  interaction: .init(clickInterval: .milliseconds(300)), write: { writes.append($0) })
            let size = Size(width: 24, height: 1)
            app.display(size: size)

            var custom = TerminalTextSelection(text)
            var decoder = TerminalInputDecoder()
            var pointer = TerminalPointerInteraction<Int>(clickInterval: .milliseconds(300))
            var map = TerminalHitMap<Int>()
            map.add(1, in: .init(column: 0, line: 0, width: 24, height: 1))
            pointer.update(map)
            let start = ContinuousClock.now
            for ms in [0, 300] {
                let time = start + .milliseconds(ms)
                for byte in click(column, 0).utf8 {
                    let data = Data([byte])
                    app.receive(data, receivedAt: time)
                    for case .pointer(let report) in decoder.parse(data: data) {
                        guard let result = pointer.handle(report, receivedAt: time) else { continue }
                        let cells = TerminalTextCells(custom.text)
                        let x = report.position.column
                        if case .press = result.gesture { custom.placeCaret(at: cells.insertionOffset(atColumn: x)) }
                        if result.clickCount == 2, let hit = cells.characterOffset(atColumn: x) { custom.selectWord(at: hit) }
                    }
                }
            }
            XCTAssertEqual(custom.range, expected)
            writes.removeAll()
            app.display(size: size)
            XCTAssertEqual(highlightedOffsets(in: writes), Array(custom.range), "Painted selection at column \(column)")
            for byte in edit.utf8 { app.receive(Data([byte])) }
            switch edit {
            case "\u{7f}": custom.deleteBackward()
            case paste: custom.replaceSelection(with: "海 [<0;1;1M")
            default: custom.replaceSelection(with: edit)
            }
            XCTAssertTrue(draft.utf8.elementsEqual(custom.text.utf8))
            XCTAssertTrue(submissions.isEmpty)
            app.receive(Data([13]))
            XCTAssertEqual(submissions, [custom.text])
        }
    }

    func testDragReversalAndFinalReleaseMatchCustomEditor() {
        var draft = "A日本e\u{301}👩‍💻Z", writes: [String] = []
        var custom = TerminalTextSelection(draft)
        let cells = TerminalTextCells(draft)
        let field = TextField(text: Binding(get: { draft }, set: { draft = $0 }), onSubmit: {})
        let app = Application(rootView: field, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { writes.append($0) })
        let size = Size(width: 16, height: 1)
        app.display(size: size)
        let events = report(5, 0) + report(8, 0, 32) + report(4, 0, 32) + report(2, 0, release: true)
        app.receive(Data(events.utf8))
        custom.placeCaret(at: cells.insertionOffset(atColumn: 5))
        for x in [8, 4, 2] { custom.extend(to: cells.insertionOffset(atColumn: x)) }
        XCTAssertEqual(custom.range, 2..<3)
        XCTAssertGreaterThan(custom.anchor, custom.caret)
        writes.removeAll()
        app.display(size: size)
        XCTAssertEqual(highlightedOffsets(in: writes), Array(custom.range))
        app.receive(Data([0x7f]))
        custom.deleteBackward()
        XCTAssertEqual(draft, custom.text)
        XCTAssertEqual(draft, "A日e\u{301}👩‍💻Z")
    }

    func testReplacingABoundDraftInvalidatesTheSelectionAndPendingClick() {
        struct Editor: View {
            @State var draft = "Ferry pier"
            var body: some View { TextField(text: $draft, onSubmit: {}) }
        }
        let editor = Editor()
        let app = Application(rootView: editor, runLoopType: .dispatch, mouseMode: .buttonMotion,
                              interaction: .init(clickInterval: .seconds(1)), write: { _ in })
        app.display(size: Size(width: 18, height: 1))
        let time = ContinuousClock.now
        func send(_ bytes: String) { app.receive(Data(bytes.utf8), receivedAt: time) }
        send(click(1, 0) + click(1, 0))
        editor.draft = "港"
        send("!")
        XCTAssertEqual(editor.draft, "港!")
        send(click(0, 0))
        editor.draft = "NEW"
        send(click(0, 0) + "x")
        XCTAssertEqual(editor.draft, "xNEW")
        send(report(0, 0))
        editor.draft = "桜橋"
        send(report(0, 0, release: true) + "!")
        XCTAssertEqual(editor.draft, "桜橋!")
    }

    func testFocusedStripeLabelKeepsItsSwatchAndMarksTheText() throws {
        let view = Button(focusStyle: .underline, action: {}) {
            VStack {
                Text("Stripe")
                Color.red.frame(width: 8, height: 2)
            }
        }
        let node = Node(view: view.view)
        node.build()
        let button = try XCTUnwrap(node.control)
        let window = Window()
        window.addControl(button)
        button.layout(size: Size(width: 8, height: 3))
        window.focus(button)
        let label = try XCTUnwrap(button.layer.cell(at: .zero))
        let swatch = try XCTUnwrap(button.layer.cell(at: Position(column: 5, line: 2)))
        XCTAssertTrue(label.attributes.underline)
        XCTAssertEqual(swatch.backgroundColor, .red)
        XCTAssertFalse(swatch.attributes.inverted)
        XCTAssertFalse(swatch.attributes.underline)
    }

    func testBoundFieldUsesItsWholeWidthAndSharesTheDisplayedDraft() {
        struct Composer: View {
            @State var draft = ""
            let record: (String) -> Void

            func add() {
                guard !draft.isEmpty else { return }
                record(draft)
                draft = ""
            }

            var body: some View {
                VStack {
                    Button("Other") {}
                    TextField(text: $draft, onSubmit: add)
                    Button("[Add]", action: add)
                }
            }
        }
        var values: [String] = []
        let app = Application(rootView: Composer { values.append($0) }, runLoopType: .dispatch,
                              mouseMode: .buttonMotion, write: { _ in })
        app.display(size: Size(width: 20, height: 3))
        func send(_ text: String) { app.receive(Data(text.utf8)) }
        send(click(19, 1) + "A日本B")
        send(report(1, 1) + report(4, 1, 32) + report(4, 1, release: true) + "海")
        send(click(1, 2) + click(19, 1) + "Next\r\r")
        XCTAssertEqual(values, ["A海B", "Next"])
    }

    func testScrollRequestUsesNewContentOnceAndLeavesLaterBrowsingAlone() {
        struct Rows: View {
            @State var count = 6
            @State var request: TerminalScrollMovement?
            let record: (Int) -> Void

            var body: some View {
                VStack {
                    Button("Append") { count += 1; request = .end }
                    ScrollView(scrollRequest: $request) {
                        ForEach(1...count, id: \.self) { i in Button("Row \(i)") { record(i) } }
                    }
                }
            }
        }
        var selected: [Int] = []
        let app = Application(rootView: Rows { selected.append($0) }, runLoopType: .dispatch,
                              mouseMode: .buttonMotion, write: { _ in })
        app.display(size: Size(width: 10, height: 4))
        func send(_ text: String) { app.receive(Data(text.utf8)) }
        send(click(0, 0) + click(0, 3))
        send(report(0, 2, 64) + click(0, 1))
        send(click(0, 0) + click(0, 3))
        XCTAssertEqual(selected, [7, 4, 8])
    }

    func testNarrowFieldScrollsCaretAndDragCanReachOutside() {
        var submitted = ""
        let app = Application(rootView: TextField { submitted = $0 }.frame(width: 4),
                              runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
        app.display(size: Size(width: 12, height: 1))
        app.receive(Data(("A日本B" + click(3, 0) + "\u{7f}\r").utf8))
        XCTAssertEqual(submitted, "A日本")
        app.receive(Data(("海" + report(0, 0) + report(10, 0, 32) + report(10, 0, release: true) + "a\r").utf8))
        XCTAssertEqual(submitted, "a")
    }

    func testClickRetainsItsInsertionPointAfterRevealingAWideCaret() {
        for (edit, expected) in [("X", "日本X語A"), ("\u{1b}[200~X\u{1b}[201~", "日本X語A"),
                                 ("\u{7f}", "日語A"), ("\u{8}", "日語A")] {
            var draft = ""
            let field = TextField(text: Binding(get: { draft }, set: { draft = $0 }), onSubmit: {})
            let app = Application(rootView: field, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
            app.display(size: Size(width: 16, height: 1))
            app.receive(Data(("日本語A" + click(0, 0)).utf8))
            app.display(size: Size(width: 4, height: 1))
            app.receive(Data((report(3, 0) + report(3, 0, 32) + report(3, 0, release: true) + edit).utf8))
            XCTAssertEqual(draft, expected)
        }
    }

    func testDoubleClickKeepsASelectedWideGlyphVisibleInATwoCellField() {
        for column in [0, 1] {
            var draft = "海", inverted = false, highlighted: [String] = []
            let field = TextField(text: Binding(get: { draft }, set: { draft = $0 }), onSubmit: {})
            let app = Application(rootView: field, runLoopType: .dispatch, mouseMode: .buttonMotion,
                                  interaction: .init(clickInterval: .seconds(1))) { write in
                switch write {
                case "\u{1b}[7m": inverted = true
                case "\u{1b}[27m": inverted = false
                default: if inverted && !write.hasPrefix("\u{1b}") { highlighted.append(write) }
                }
            }
            app.display(size: Size(width: 8, height: 1))
            app.receive(Data(click(0, 0).utf8))
            let size = Size(width: 2, height: 1)
            app.display(size: size)
            app.receive(Data((click(column, 0) + click(column, 0)).utf8), receivedAt: .now)
            highlighted.removeAll()
            app.display(size: size)
            XCTAssertEqual(highlighted, ["海"])
            app.receive(Data("港".utf8))
            XCTAssertEqual(draft, "港")
        }
    }

    func testDoubleClickSelectsTheWideCharacterAtTheRightEdgeAfterScrolling() {
        // 海 spans columns 3 and 4. The first click scrolls on release from column 3, or on press in column 4.
        for pressColumn in [3, 4] {
            var draft = "...海 dog", writes: [String] = []
            let field = TextField(text: Binding(get: { draft }, set: { draft = $0 }), onSubmit: {})
            let app = Application(rootView: field, runLoopType: .dispatch, mouseMode: .buttonMotion,
                                  interaction: .init(clickInterval: .milliseconds(400)), write: { writes.append($0) })
            let fullSize = Size(width: 12, height: 1)
            app.display(size: fullSize)
            app.receive(Data(click(0, 0).utf8))
            app.display(size: Size(width: 5, height: 1))

            let start = ContinuousClock.now
            let firstClick = report(pressColumn, 0) + report(4, 0, release: true)
            app.receive(Data(firstClick.utf8), receivedAt: start)
            app.receive(Data(click(4, 0).utf8), receivedAt: start + .milliseconds(100))

            writes.removeAll()
            app.display(size: fullSize)
            XCTAssertEqual(highlightedOffsets(in: writes), [3], "First press at column \(pressColumn)")
            app.receive(Data("X".utf8))
            XCTAssertEqual(draft, "...X dog", "First press at column \(pressColumn)")
        }
    }

    func testClippedWideGlyphCannotSelectAnInvisibleWord() {
        var draft = "A日本"
        let field = TextField(text: Binding(get: { draft }, set: { draft = $0 }), onSubmit: {})
        let app = Application(rootView: field, runLoopType: .dispatch, mouseMode: .buttonMotion,
                              interaction: .init(clickInterval: .seconds(1)), write: { _ in })
        app.display(size: Size(width: 8, height: 1))
        app.receive(Data(click(0, 0).utf8))
        app.display(size: Size(width: 2, height: 1))
        app.receive(Data((click(1, 0) + click(1, 0) + "X").utf8))
        XCTAssertEqual(draft, "AX日本")
    }

    func testStationaryReleaseKeepsThePressWhenTheFieldMoves() {
        struct Editor: View {
            @State var inset = 1
            let draft: Binding<String>
            var body: some View { TextField(text: draft, onSubmit: {}).padding(.left, inset) }
        }
        var draft = "ABCD"
        let editor = Editor(draft: Binding(get: { draft }, set: { draft = $0 }))
        let app = Application(rootView: editor, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
        app.display(size: Size(width: 12, height: 1))
        app.receive(Data(report(3, 0).utf8))
        editor.inset = 3
        app.receive(Data((report(3, 0, release: true) + "X").utf8))
        XCTAssertEqual(draft, "ABXCD")
    }

    func testDragOutsideANarrowFieldReachesBothEndsAcrossWideCharacters() {
        for text in ["日本語A", "👩‍💻e\u{301}🌊A"] {
            for leftward in [false, true] {
                var draft = ""
                let field = TextField(text: Binding(get: { draft }, set: { draft = $0 }), onSubmit: {}).padding(.left, 2)
                let app = Application(rootView: field, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
                app.display(size: Size(width: 16, height: 1))
                app.receive(Data((text + (leftward ? "" : click(2, 0))).utf8))
                app.display(size: Size(width: 6, height: 1))
                let start = leftward ? 5 : 2
                let outside = leftward ? 0 : 7
                let drag = String(repeating: report(outside, 0, 32), count: text.count + 1)
                app.receive(Data((report(start, 0) + drag + report(outside, 0, release: true) + "X").utf8))
                XCTAssertEqual(draft, "X")
            }
        }
    }

    func testClippedWideLabelsCannotJoinOrActivateAcrossButtons() {
        var hits: [String] = [], output: [String] = []
        let app = Application(rootView: VStack {
            Button("Other") {}
            HStack(spacing: 0) {
                Button("日") { hits.append("left") }.frame(width: 1)
                Button("日") { hits.append("right") }.frame(width: 1, alignment: .trailing)
                Button("日") { hits.append("whole") }
            }
            Button("a日") { hits.append("partial") }.frame(width: 2)
        }, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { output.append($0) })
        app.display(size: Size(width: 12, height: 4))
        XCTAssertEqual(output.filter { $0 == "日" }.count, 1)
        for x in 0..<4 { app.receive(Data(click(x, 1).utf8)) }
        app.receive(Data((click(1, 2) + click(0, 2)).utf8))
        XCTAssertEqual(hits, ["whole", "whole", "partial"])
    }

    func testCoveringHalfOfAWideButtonRemovesTheOtherHalfUntilRepaint() {
        struct Surface: View {
            @State var covered = false
            let action: () -> Void
            var body: some View {
                ZStack {
                    Button("日", action: action)
                    if covered { Text("x") }
                }
            }
        }
        var count = 0, output: [String] = []
        let surface = Surface { count += 1 }
        let app = Application(rootView: surface, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { output.append($0) })
        app.display(size: Size(width: 8, height: 1))
        XCTAssertTrue(output.contains("日"))
        app.receive(Data(report(1, 0).utf8))
        surface.covered = true
        output.removeAll()
        app.receive(Data())
        XCTAssertTrue(output.contains("x"))
        XCTAssertFalse(output.contains("日"))
        surface.covered = false
        app.receive(Data(report(1, 0, release: true).utf8))
        XCTAssertEqual(count, 0)
        surface.covered = true
        app.receive(Data((click(0, 0) + click(1, 0)).utf8))
        XCTAssertEqual(count, 0)
        surface.covered = false
        output.removeAll()
        app.receive(Data((click(0, 0) + click(1, 0)).utf8))
        XCTAssertTrue(output.contains("日"))
        XCTAssertEqual(count, 2)
    }

    func testWideGlyphRepaintClippingAndRendererCursor() throws {
        let node = Node(view: Text("日B").view)
        node.build()
        let window = Window()
        let control = try XCTUnwrap(node.control)
        window.addControl(control)
        window.layer.frame.size = Size(width: 4, height: 1)
        control.layout(size: window.layer.frame.size)
        var output: [String] = []
        let renderer = Renderer(layer: window.layer) { output.append($0) }
        renderer.draw()
        XCTAssertTrue(output.joined().contains("日B"), "The adjacent glyph follows the two-cell advance")
        output = []
        node.update(using: Text("x").view)
        renderer.update()
        XCTAssertTrue(output.joined().contains("x  "), "Repaint the old continuation and trailing glyph")
        output = []
        node.update(using: Text("A日").view)
        control.layout(size: Size(width: 2, height: 1))
        renderer.update()
        XCTAssertFalse(output.contains("日"), "The viewport clips half a wide glyph")
    }

    func testScrollViewRoutesWheelAndDragWithoutChangingKeyboardSelection() {
        var choices: [Int] = []
        let app = Application(rootView: ScrollView(scrollbar: .init(gutter: .stable, contentSpacing: 1)) {
            ForEach(0..<20, id: \.self) { index in Button("Row \(index)") { choices.append(index) } }
        }, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
        app.display(size: Size(width: 10, height: 6))
        func send(_ text: String) { app.receive(Data(text.utf8)) }
        send(click(9, 3) + click(2, 0))
        XCTAssertEqual(choices, [6], "The track below the thumb browses one viewport")
        send(click(9, 1) + click(2, 0))
        XCTAssertEqual(choices.last, 0, "The track above the thumb browses one viewport back")
        choices.removeAll()
        send(report(2, 2, 65) + " ")
        XCTAssertEqual(choices, [0])
        send(click(2, 0))
        XCTAssertEqual(choices.last, 1)
        send(click(8, 0) + click(9, 5) + click(2, 0))
        XCTAssertEqual(choices.last, 2)
        send(report(9, 1) + report(14, 12, 32) + report(14, 12, release: true) + click(2, 0))
        XCTAssertEqual(choices.last, 14)
        send("\u{1b}[B ")
        XCTAssertEqual(choices.last, 15)
    }

    func testThumbFinalReleaseOverRowsScrollsWithoutActivatingBehindIt() {
        var selected: [Int] = [], opened: [Int] = []
        let rows = ScrollView(scrollbar: .init(gutter: .stable)) {
            ForEach(0..<20, id: \.self) { index in
                Button("Row \(index)") { selected.append(index) }
                    .onDoubleClick(id: index, in: "list") { opened.append(index) }
            }
        }
        let app = Application(rootView: rows, runLoopType: .dispatch, mouseMode: .buttonMotion,
                              interaction: .init(clickInterval: .seconds(1)), write: { _ in })
        app.display(size: Size(width: 10, height: 6))
        let drag = report(9, 1) + report(9, 2, 32) + report(2, 5, release: true)
        let time = ContinuousClock.now
        app.receive(Data(drag.utf8), receivedAt: time)
        XCTAssertTrue(selected.isEmpty)
        XCTAssertTrue(opened.isEmpty)
        app.receive(Data(click(2, 0).utf8), receivedAt: time)
        XCTAssertEqual(selected, [14])
        XCTAssertTrue(opened.isEmpty)
    }

    func testNestedScrollWithNonSelectableContentConsumesOneWheelReport() throws {
        let node = Node(view: ScrollView {
            ScrollView {
                ForEach(0..<15, id: \.self) { Text("Inner \($0)") }
            }.frame(height: 3)
            ForEach(0..<15, id: \.self) { Text("Outer \($0)") }
        }.view)
        node.build()
        let control = try XCTUnwrap(node.control)
        control.layout(size: Size(width: 14, height: 5))
        var layout = ControlPointerLayout()
        layout.collect(control, parent: .init(column: 0, line: 0), clip: .init(column: 0, line: 0, width: 14, height: 5))
        let point = TerminalPoint(column: 0, line: 1)
        var input = TerminalPointerInteraction<ControlPointerTarget>()
        input.update(layout.map)
        let wheel = try XCTUnwrap(input.handle(.init(.wheel(.down), at: point)))
        XCTAssertFalse(wheel.target.control === control)
        let origin = try XCTUnwrap(layout.origins[ObjectIdentifier(wheel.target.control)])
        wheel.target.control.handlePointer(wheel, clickCount: nil, at: point, origin: origin)
        control.layout(size: Size(width: 14, height: 5))
        XCTAssertEqual(control.layer.cell(at: Position(column: 6, line: 0))?.char, "1")
        XCTAssertEqual(control.layer.cell(at: Position(column: 6, line: 3))?.char, "0")
    }

    func testOwnedTTYRestoresOriginalInputAttributesAndRejectsPipes() throws {
        var master: Int32 = -1, slave: Int32 = -1
        XCTAssertEqual(openpty(&master, &slave, nil, nil, nil), 0)
        guard master >= 0, slave >= 0 else { return }
        defer { close(master); close(slave) }
        let tty = FileHandle(fileDescriptor: slave, closeOnDealloc: false)
        var dimensions = winsize(ws_row: 13, ws_col: 42, ws_xpixel: 0, ws_ypixel: 0)
        XCTAssertEqual(ioctl(slave, UInt(TIOCSWINSZ), &dimensions), 0)
        XCTAssertEqual(TerminalSize.read(from: tty), TerminalSize(width: 42, height: 13))
        var original = termios(), observed = termios()
        XCTAssertEqual(tcgetattr(slave, &original), 0)
        original.c_iflag |= tcflag_t(IGNCR | INLCR | ICRNL)
        XCTAssertEqual(tcsetattr(slave, TCSANOW, &original), 0)
        XCTAssertEqual(tcgetattr(slave, &original), 0)
        let session = TerminalLifecycle(input: tty, output: tty)
        XCTAssertTrue(session.enter(mouseMode: .disabled))
        var keyboardMode = termios()
        XCTAssertEqual(tcgetattr(slave, &keyboardMode), 0)
        XCTAssertEqual(keyboardMode.c_lflag & tcflag_t(ISIG), original.c_lflag & tcflag_t(ISIG))
        keyboardMode.c_oflag ^= tcflag_t(ONLCR)
        XCTAssertEqual(tcsetattr(slave, TCSANOW, &keyboardMode), 0)
        XCTAssertTrue(session.setMouseMode(.buttonMotion))
        XCTAssertEqual(tcgetattr(slave, &observed), 0)
        XCTAssertEqual(observed.c_lflag & tcflag_t(ECHO | ICANON | ISIG), 0)
        XCTAssertEqual(observed.c_iflag & tcflag_t(IGNCR | INLCR | ICRNL), 0)
        XCTAssertEqual(observed.c_oflag, keyboardMode.c_oflag)
        XCTAssertEqual(observed.c_cflag, original.c_cflag)
        session.restore()
        XCTAssertEqual(tcgetattr(slave, &observed), 0)
        XCTAssertEqual(observed.c_lflag, original.c_lflag)
        XCTAssertEqual(observed.c_iflag, original.c_iflag)
        XCTAssertEqual(observed.c_oflag, original.c_oflag)
        let pipe = Pipe()
        XCTAssertNil(TerminalSize.read(from: pipe.fileHandleForWriting))
        let redirected = TerminalLifecycle(input: tty, output: pipe.fileHandleForWriting)
        XCTAssertFalse(redirected.enter(mouseMode: .buttonMotion))
        try pipe.fileHandleForWriting.close()
        XCTAssertTrue(pipe.fileHandleForReading.readDataToEndOfFile().isEmpty)
    }

    func testOwnedTTYDiscardsMouseReportInFlightWhenTrackingStops() throws {
        try assertCleanTTYAfterWheel("\u{1b}[<64;105;27M", in: .buttonMotion, after: "\u{1b}[?1002l")
    }

    func testNarrowEditorSubmitsTheExpectedTextFromFragmentedTTYInput() throws {
        var master: Int32 = -1, slave: Int32 = -1
        guard openpty(&master, &slave, nil, nil, nil) == 0 else { return XCTFail("openpty failed") }
        let emulator = FileHandle(fileDescriptor: master, closeOnDealloc: true)
        let tty = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        let session = TerminalLifecycle(input: tty, output: tty)
        XCTAssertTrue(session.enter(mouseMode: .buttonMotion))
        defer { session.restore() }

        var submissions: [String] = []
        let app = Application(rootView: TextField { submissions.append($0) }.padding(.left, 2),
                              runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
        func send(_ input: String) throws {
            for byte in input.utf8 {
                try emulator.write(contentsOf: Data([byte]))
                app.receive(try XCTUnwrap(Self.readChunk(from: slave, timeout: 500)))
            }
        }
        app.display(size: Size(width: 20, height: 1))
        try send("日本語A" + click(2, 0))
        app.display(size: Size(width: 6, height: 1))
        try send(click(5, 0) + "X\u{8}\u{1b}[200~海\u{3}\u{4}\u{1b}[201~\r\n")
        XCTAssertEqual(submissions, ["日本海語A"])
        try send("日本語A" + report(5, 0) + String(repeating: report(0, 0, 32), count: 5))
        try send(report(0, 0, release: true) + "\u{7f}X\r")
        XCTAssertEqual(submissions, ["日本海語A", "X"])
    }

    func testOwnedTTYDeliversNewlinesAndInterruptsAcrossPasteAndModeBoundaries() throws {
        var master: Int32 = -1, slave: Int32 = -1
        guard openpty(&master, &slave, nil, nil, nil) == 0 else { return XCTFail("openpty failed") }
        let emulator = FileHandle(fileDescriptor: master, closeOnDealloc: true)
        let tty = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        let session = TerminalLifecycle(input: tty, output: tty)
        defer { session.restore() }

        var decoder = TerminalInputDecoder()
        var raw = TerminalPointerDecoder()
        var sent = Data(), forwarded = Data()
        func send(_ fragment: String, expecting events: [TerminalInputEvent], line: UInt = #line) throws {
            let bytes = Data(fragment.utf8)
            try emulator.write(contentsOf: bytes)
            var received = Data()
            while received.count < bytes.count, let part = Self.readChunk(from: slave, timeout: 500) {
                received.append(part)
            }
            XCTAssertEqual(received, bytes, line: line)
            XCTAssertEqual(decoder.parse(data: received), events, line: line)
            for case .bytes(let chunk) in raw.parse(data: received) { forwarded.append(chunk) }
            sent.append(bytes)
        }

        XCTAssertTrue(session.enter(mouseMode: .disabled))
        try send("\r", expecting: [.key(.enter)])
        try send("\n", expecting: [])
        try send("\n\n", expecting: [.key(.enter), .key(.enter)])

        XCTAssertTrue(session.setMouseMode(.buttonMotion))
        try send("\r\n", expecting: [.key(.enter)])
        try send("\u{1b}[20", expecting: [])
        try send("0~A\r", expecting: [])
        try send("\n\u{3}B\u{1b}[201~", expecting: [.paste("A\r\n\u{3}B")])
        try send("\u{3}x", expecting: [.key(.ctrlC), .key(.character("x"))])
        for unfinishedReport in ["\u{1b}[<64;2", "\u{1b}[M!", "\u{1b}[<" + String(repeating: "9", count: 100)] {
            try send(unfinishedReport, expecting: [])
            try send("\u{3}", expecting: [.key(.ctrlC)])
            try send(unfinishedReport, expecting: [])
            try send("\u{4}", expecting: [.key(.ctrlD)])
            for cancel in ["\u{18}", "\u{1a}"] {
                try send(unfinishedReport, expecting: [])
                try send(cancel, expecting: [])
                try send("q", expecting: [.key(.character("q"))])
            }
        }
        try send("\u{8}\u{7f}", expecting: [.key(.backspace), .key(.backspace)])
        let pastedControls = "\u{8}\u{3}\u{4}\u{18}\u{1a}"
        try send("\u{1b}[200~" + pastedControls + "\u{1b}[201~", expecting: [.paste(pastedControls)])

        XCTAssertTrue(session.setMouseMode(.allMotion))
        try send("\u{1b}[200~C", expecting: [])
        // The terminal can still deliver the tail of a paste after tracking is switched off.
        XCTAssertTrue(session.setMouseMode(.disabled))
        try send("\u{3}D\u{1b}[201~", expecting: [.paste("C\u{3}D")])
        try send("\u{3}x", expecting: [.key(.ctrlC), .key(.character("x"))])
        XCTAssertEqual(forwarded, sent)
    }

    func testOwnedTTYDiscardsWheelArrowInFlightWhenLeavingTextCopyMode() throws {
        try assertCleanTTYAfterWheel("\u{1b}[B", in: .disabled, after: EscapeSequence.disableAlternateBuffer)
    }

    private func assertCleanTTYAfterWheel(_ wheel: String, in mode: TerminalMouseMode, after control: String) throws {
        var master: Int32 = -1, slave: Int32 = -1
        XCTAssertEqual(openpty(&master, &slave, nil, nil, nil), 0)
        guard master >= 0, slave >= 0 else { return }
        defer { close(master); close(slave) }
        let emulator = FileHandle(fileDescriptor: master, closeOnDealloc: false)
        let tty = FileHandle(fileDescriptor: slave, closeOnDealloc: false)
        let session = TerminalLifecycle(input: tty, output: tty)
        XCTAssertTrue(session.enter(mouseMode: .buttonMotion))
        XCTAssertTrue(session.setMouseMode(mode))

        let reset = Data(control.utf8)
        let report = Data(wheel.utf8)
        let listening = DispatchSemaphore(value: 0)
        let sent = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            var stream = Data()
            listening.signal()
            while stream.range(of: reset) == nil {
                guard let bytes = Self.readChunk(from: emulator.fileDescriptor, timeout: 1000) else { return }
                stream.append(bytes)
            }
            // Two packets were encoded before the transition. The second can arrive after
            // a quiet interval even though the emulator has processed the reset.
            try? emulator.write(contentsOf: report)
            usleep(60_000)
            try? emulator.write(contentsOf: report)
            sent.signal()
        }
        XCTAssertEqual(listening.wait(timeout: .now() + 2), .success)
        session.restore()
        XCTAssertEqual(sent.wait(timeout: .now() + 2), .success)

        let freshCommand = Data("next\n".utf8)
        try emulator.write(contentsOf: freshCommand)
        XCTAssertEqual(Self.readChunk(from: slave, timeout: 1000), freshCommand)
        var echoed = Data()
        while let bytes = Self.readChunk(from: master, timeout: 0) {
            echoed.append(bytes)
        }
        XCTAssertNil(echoed.range(of: Data(wheel.utf8.dropFirst())))
    }

    private nonisolated static func readChunk(from fd: Int32, timeout: Int32) -> Data? {
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, timeout) > 0, descriptor.revents & Int16(POLLIN) != 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: 1024)
        let count = read(fd, &bytes, bytes.count)
        return count > 0 ? Data(bytes.prefix(count)) : nil
    }
}
