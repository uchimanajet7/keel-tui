import Foundation
import XCTest
@testable import KeelTUI

final class TerminalMouseTests: XCTestCase {
    private let esc = "\u{1b}"
    private let point = TerminalPoint(column: 2, line: 1)

    func testEveryByteSplitOfMixedInputAndBracketedPaste() {
        let body = "日\n\u{1b}[<0;3;2M\u{1b}[A!"
        let input = Data("日\u{1b}[<0;3;2M\u{1b}[A\u{1b}[<0;3;2m\u{1b}[200~\(body)\u{1b}[201~本".utf8)
        let expected: [TerminalInputEvent] = [.key(.character("日")), .pointer(.init(.press(.primary), at: point)),
            .key(.arrowUp), .pointer(.init(.release(.primary), at: point)), .paste(body), .key(.character("本"))]
        for split in 0...input.count {
            var decoder = TerminalInputDecoder()
            let first = decoder.parse(data: input.prefix(split))
            XCTAssertEqual(first + decoder.parse(data: input.dropFirst(split)) + decoder.flush(), expected, "split \(split)")
        }
        var decoder = TerminalInputDecoder()
        XCTAssertEqual(input.flatMap { decoder.parse(data: Data([$0])) }, expected)
    }

    func testMixedGraphemeScalarsAndCRLFAreIndependentOfReadBoundaries() {
        let text = "A👩‍💻e\u{301}🇯🇵"
        let data = Data((text + "\r\n").utf8)
        let expected = text.unicodeScalars.map { TerminalInputEvent.key(.character(Character($0))) } + [.key(.enter)]
        for split in 0...data.count {
            var decoder = TerminalInputDecoder()
            let first = decoder.parse(data: data.prefix(split))
            XCTAssertEqual(first + decoder.parse(data: data.dropFirst(split)), expected)
        }
        var legacy = TerminalKeyDecoder()
        XCTAssertEqual(legacy.parse(text), text.map(TerminalKey.character))
    }

    func testLongPasteStreamsBoundedTextAcrossReadsAndUTF8Boundaries() {
        let body = String(repeating: "a", count: 65535) + "海" + String(repeating: "b", count: 65533) + "\r\n" + esc + "[<0;3;2M"
        let bytes = Data((esc + "[200~" + body + esc + "[201~").utf8)
        var whole = TerminalInputDecoder()
        let expected = whole.parse(data: bytes)
        var fragmented = TerminalInputDecoder()
        var events: [TerminalInputEvent] = []
        for offset in stride(from: 0, to: bytes.count, by: 777) {
            events += fragmented.parse(data: bytes[offset..<min(bytes.count, offset + 777)])
        }
        let parts = events.compactMap { if case .paste(let text) = $0 { text } else { nil } }
        XCTAssertEqual(events, expected)
        XCTAssertEqual(events.count, parts.count)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertTrue(parts.allSatisfy { $0.utf8.count <= 65536 })
        XCTAssertEqual(parts.joined(), body)
    }

    func testButtonModifiersMotionAndWheelsAreDistinct() {
        let examples: [(Int, String, TerminalPointerEvent.Kind, TerminalMouseModifiers)] = [
            (1,"M",.press(.middle),[]), (2,"m",.release(.secondary),[]),
            (28,"M",.press(.primary),[.shift,.meta,.control]), (36,"M",.move(.primary),.shift),
            (33,"M",.move(.middle),[]), (34,"M",.move(.secondary),[]), (35,"M",.move(nil),[]),
            (64,"M",.wheel(.up),[]), (65,"M",.wheel(.down),[]), (66,"M",.wheel(.left),[]), (67,"M",.wheel(.right),[])
        ]
        for (code, final, kind, modifiers) in examples {
            var decoder = TerminalInputDecoder()
            XCTAssertEqual(decoder.parse(data: Data("\(esc)[<\(code);3;2\(final)".utf8)),
                           [.pointer(.init(kind, at: point, modifiers: modifiers))])
        }
    }

    func testMalformedAndOversizedControlsRecoverWithoutDispatch() {
        let inputs = ["<0;0;2M", "<0;2;0m", "<128;2;2M", "<3;1;1M", "<64;1;1m", "<1;;1M", "<-1;1;1M",
                      "<0;18446744073709551616;2M", "<0;1;2;3M", "<" + String(repeating: "1", count: 4000) + ";1;1M",
                      "<12;2", "0;2;2M", "M !!"]
        for broken in inputs {
            var decoder = TerminalInputDecoder()
            let stream = "\(esc)[\(broken)\(esc)[<0;3;2MZ"
            XCTAssertEqual(decoder.parse(data: Data(stream.utf8)), [.pointer(.init(.press(.primary), at: point)), .key(.character("Z"))])
        }
        var decoder = TerminalInputDecoder()
        for partial in ["\(esc)[<0;3", "\(esc)[200~abc\(esc)["] {
            XCTAssertTrue(decoder.parse(data: Data(partial.utf8)).isEmpty)
            XCTAssertTrue(decoder.flush().isEmpty)
        }
        var keys = TerminalKeyDecoder()
        XCTAssertTrue(keys.parse(esc).isEmpty)
        XCTAssertEqual(keys.flush(), [.escape])
        XCTAssertTrue(keys.parse("\(esc)[").isEmpty)
        XCTAssertTrue(keys.flush().isEmpty)
        XCTAssertEqual(keys.parse(" \(esc)[<0;3;2M\(esc)[6~"), [.character(" "), .pageDown])
    }

    func testKeysResumeImmediatelyAfterTheCSIFinalByte() {
        // A letter in a parameter position is itself a CSI final byte (ECMA-48 §5.4).
        let cases = [
            ("<1;;2X", ""), ("<b", "ad;1;2M"), ("<0;x", ";2M"), ("<0;2;x", "M"),
            ("<0;0;2M", ""), ("<0;0;2m", ""),
            ("<" + String(repeating: "1", count: 93) + "X", ""),
            ("<" + String(repeating: "1", count: 100) + "M", "")
        ]
        for (control, followingText) in cases {
            let data = Data((esc + "[" + control + followingText + "q\r" + esc + "[<0;3;2M").utf8)
            let keys = (followingText + "q").map { TerminalInputEvent.key(.character($0)) }
            let expected = keys + [.key(.enter), .pointer(.init(.press(.primary), at: point))]
            for split in 0...data.count {
                var decoder = TerminalInputDecoder()
                let first = decoder.parse(data: data.prefix(split))
                let events = first + decoder.parse(data: data.dropFirst(split))
                guard events == expected else { return XCTFail("Control \(control), split \(split): \(events)") }
            }
        }
    }

    func testRawDecoderPreservesUnknownAndOversizedControlsAcrossReads() {
        let pointer = Data((esc + "[<0;3;2M").utf8)
        for count in [0, 92, 93, 120] {
            let digits = String(repeating: "1", count: count)
            let controls = esc + "[<" + digits + "Xq\r" + esc + "[<" + digits + ";0;0M"
            let before = Data([0xff]) + Data(controls.utf8)
            let after = Data((esc + "[<" + digits).utf8) // Incomplete at EOF.
            let stream = before + pointer + after
            for split in 0...stream.count {
                var decoder = TerminalPointerDecoder()
                let first = decoder.parse(data: stream.prefix(split))
                let events = first + decoder.parse(data: stream.dropFirst(split)) + decoder.flush()
                var bytes = [Data()]
                var pointers: [TerminalPointerEvent] = []
                for event in events {
                    switch event {
                    case .bytes(let chunk): bytes[bytes.count - 1].append(chunk)
                    case .pointer(let report): pointers.append(report); bytes.append(Data())
                    }
                }
                guard bytes == [before, after], pointers == [.init(.press(.primary), at: point)] else {
                    return XCTFail("Raw bytes or pointer changed with \(count) digits, split \(split)")
                }
            }
        }
    }

    func testCancelledAndInterruptedControlsResumeAtTheNextByteForEverySplit() {
        let report = esc + "[<0;3;2M"
        let pointer = TerminalPointerEvent(.press(.primary), at: point)
        let endings: [(String, [TerminalInputEvent])] = [("\u{18}", []), ("\u{1a}", []),
                                                        ("\u{3}", [.key(.ctrlC)]), ("\u{4}", [.key(.ctrlD)])]
        for prefix in [esc + "[", esc + "[<1;", esc + "[M!", esc + "[<" + String(repeating: "9", count: 110)] {
            for (ending, keys) in endings {
                let forwarded = Data((prefix + ending + "q").utf8)
                let stream = forwarded + Data(report.utf8)
                for split in 0...stream.count {
                    let chunks = [stream.prefix(split), stream.dropFirst(split)]
                    var typed = TerminalInputDecoder(), raw = TerminalPointerDecoder()
                    let expected = keys + [.key(.character("q")), .pointer(pointer)]
                    XCTAssertEqual(chunks.flatMap { typed.parse(data: $0) } + typed.flush(), expected)
                    var bytes = Data(), pointers: [TerminalPointerEvent] = []
                    for event in chunks.flatMap({ raw.parse(data: $0) }) + raw.flush() {
                        switch event {
                        case .bytes(let data):
                            XCTAssertTrue(pointers.isEmpty)
                            bytes.append(data)
                        case .pointer(let value): pointers.append(value)
                        }
                    }
                    XCTAssertEqual(bytes, forwarded)
                    XCTAssertEqual(pointers, [pointer])
                }
            }
        }
        for cancel in ["\u{18}", "\u{1a}"] {
            var typed = TerminalInputDecoder()
            XCTAssertEqual(typed.parse(data: Data((esc + cancel + "q").utf8)), [.key(.character("q"))])
        }
    }

    func testBackspaceEncodingsPreserveLegacyKeysAndStayLiteralInPaste() {
        let body = "\u{8}\u{7f}\u{3}\u{4}\u{18}\u{1a}"
        let stream = Data(("\u{8}\u{7f}" + esc + "[200~" + body + esc + "[201~").utf8)
        for split in 0...stream.count {
            let chunks = [stream.prefix(split), stream.dropFirst(split)]
            var typed = TerminalInputDecoder(), legacy = TerminalKeyDecoder(), raw = TerminalPointerDecoder()
            XCTAssertEqual(chunks.flatMap { typed.parse(data: $0) } + typed.flush(),
                           [.key(.backspace), .key(.backspace), .paste(body)])
            XCTAssertEqual(chunks.flatMap { legacy.parse(data: $0) } + legacy.flush(),
                           [.character("\u{8}"), .backspace])
            var bytes = Data()
            for case .bytes(let chunk) in chunks.flatMap({ raw.parse(data: $0) }) + raw.flush() { bytes.append(chunk) }
            XCTAssertEqual(bytes, stream)
        }
        var strings = TerminalKeyDecoder()
        XCTAssertEqual(strings.parse("\u{8}\u{7f}"), [.character("\u{8}"), .backspace])
    }

    func testRawRoutePreservesOrderBytesAndPasteBoundaries() {
        let before = Data([0xff, 0x04]) + Data("\(esc)[200~\(esc)[<0;3;2M\n\(esc)[201~\(esc)[?77h日".utf8)
        let after = Data("\(esc)[A\(esc)".utf8) + Data([0xfe])
        let stream = before + Data("\(esc)[<0;3;2M".utf8) + after
        for split in 0...stream.count {
            var decoder = TerminalPointerDecoder()
            let a = decoder.parse(data: stream.prefix(split))
            let events = a + decoder.parse(data: stream.dropFirst(split)) + decoder.flush()
            var chunks = [Data()]
            for event in events {
                switch event {
                case .bytes(let bytes): chunks[chunks.count - 1].append(bytes)
                case .pointer(let event):
                    XCTAssertEqual(event, .init(.press(.primary), at: point))
                    chunks.append(Data())
                }
            }
            XCTAssertEqual(chunks, [before, after])
        }
    }

    func testLifecycleSwitchesModesAndUnwindsPartialSetup() {
        var output: [String] = []
        let session = TerminalLifecycle(isInteractive: true) { output.append($0) }
        session.enter()
        XCTAssertEqual(output.count, 3)
        XCTAssertTrue(session.enter(mouseMode: .buttonMotion))
        XCTAssertTrue(session.setMouseMode(.buttonMotion))
        XCTAssertTrue(session.setMouseMode(.allMotion))
        XCTAssertTrue(session.setMouseMode(.disabled))
        session.restore()
        session.restore()
        XCTAssertEqual(Array(output.dropFirst(3).dropLast(2)),
                       ["?2004h","?1006h","?1002h","?1002l","?1003h","?1003l","?1006l","?2004l"].map { esc + "[" + $0 })
        enum Failure: Error { case write }
        for step in 1...6 {
            output = []
            let failing = TerminalLifecycle(isInteractive: true) { string in
                output.append(string)
                if output.count == step { throw Failure.write }
            }
            XCTAssertFalse(failing.enter(mouseMode: .buttonMotion))
            XCTAssertFalse(failing.isActive)
            for mode in [1002,1006,2004] where output.contains("\(esc)[?\(mode)h") {
                XCTAssertTrue(output.contains("\(esc)[?\(mode)l"))
            }
            XCTAssertTrue(output.contains(EscapeSequence.showCursor))
            XCTAssertEqual(output.filter { $0 == EscapeSequence.disableAlternateBuffer }.count, 1)
        }
        output = []
        let redirected = TerminalLifecycle(isInteractive: false) { output.append($0) }
        _ = redirected.enter(mouseMode: .allMotion)
        redirected.restore()
        XCTAssertFalse(output.joined().contains("?100"))
        XCTAssertFalse(output.joined().contains("?2004"))
    }

    func testExitLeavesAlternateScreenBeforeWheelsCanBeTranslatedToArrows() throws {
        let modes: [(TerminalMouseMode, Int)] = [(.buttonMotion, 1002), (.allMotion, 1003)]
        for (mode, number) in modes {
            var output = ""
            let session = TerminalLifecycle(isInteractive: true) { output += $0 }
            XCTAssertTrue(session.enter(mouseMode: mode))
            output = ""
            session.restore()
            let mainScreen = try XCTUnwrap(output.range(of: EscapeSequence.disableAlternateBuffer))
            let mouseOff = try XCTUnwrap(output.range(of: "\(esc)[?\(number)l"))
            XCTAssertLessThanOrEqual(mainScreen.upperBound, mouseOff.lowerBound,
                                     "A wheel step in the alternate screen with tracking off can send a cursor key.")
        }
    }

    func testRestoreRetriesATransientWriteBeforeReturning() {
        enum Failure: Error { case write }
        for (mode, number) in [(TerminalMouseMode.buttonMotion, 1002), (.allMotion, 1003)] {
            let resets = [EscapeSequence.showCursor, EscapeSequence.disableAlternateBuffer,
                          "\(esc)[?\(number)l", "\(esc)[?1006l", "\(esc)[?2004l"]
            for failedReset in resets {
                var failed = false
                var delivered: [String] = []
                let session = TerminalLifecycle(isInteractive: true) { sequence in
                    if sequence == failedReset && !failed {
                        failed = true
                        throw Failure.write
                    }
                    delivered.append(sequence)
                }
                XCTAssertTrue(session.enter(mouseMode: mode))
                delivered.removeAll()
                session.restore()
                XCTAssertTrue(failed)
                XCTAssertEqual(delivered, resets)
                XCTAssertEqual(session.mouseMode, .disabled)
                session.restore()
                XCTAssertEqual(delivered, resets, "Successful resets must not be repeated.")
            }
        }
    }

    func testFailedResetSurvivesUntilTheWriterRecovers() {
        enum Failure: Error { case write }
        let trackingOff = "\(esc)[?1002l"
        var rejectsReset = true
        var delivered: [String] = []
        let session = TerminalLifecycle(isInteractive: true) { sequence in
            if sequence == trackingOff && rejectsReset { throw Failure.write }
            delivered.append(sequence)
        }
        XCTAssertTrue(session.enter(mouseMode: .buttonMotion))
        session.restore()
        XCTAssertEqual(session.mouseMode, .buttonMotion)
        XCTAssertFalse(session.isActive)
        delivered.removeAll()
        XCTAssertFalse(session.enter(mouseMode: .disabled), "A new session must not inherit an unconfirmed reset.")
        XCTAssertTrue(delivered.isEmpty)
        rejectsReset = false
        session.restore()
        session.restore()
        XCTAssertEqual(delivered, [trackingOff])
        XCTAssertEqual(session.mouseMode, .disabled)
        XCTAssertTrue(session.enter(mouseMode: .disabled))
    }

    func testHitOrderClippingExclusiveScopeAndCaptureLifetime() {
        let frame = TerminalFrame(column: 1, line: 1, width: 5, height: 2)
        var map = TerminalHitMap<String>()
        map.add("background", in: frame, input: .both)
        map.add("front", in: frame, clippedTo: TerminalFrame(column: 2, line: 1, width: 1, height: 1))
        var input = TerminalPointerInteraction<String>()
        input.update(map)
        let press = TerminalPointerEvent(.press(.primary), at: point)
        let release = TerminalPointerEvent(.release(.primary), at: point)
        XCTAssertEqual(input.handle(press), .press("front"))
        input.update(map)
        XCTAssertEqual(input.handle(release), .release("front", inside: true))
        XCTAssertNil(input.handle(release))
        _ = input.handle(press)
        let outside = TerminalPoint(column: 12, line: 1)
        XCTAssertEqual(input.handle(.init(.move(.primary), at: outside)), .drag("front"))
        XCTAssertEqual(input.handle(.init(.release(.primary), at: outside)), .release("front", inside: false))
        _ = input.handle(press)
        var disabled = TerminalHitMap<String>()
        disabled.add("background", in: frame)
        disabled.add("front", in: frame, isEnabled: false)
        input.update(disabled)
        XCTAssertNil(input.handle(release))
        XCTAssertNil(input.handle(press))
        input.update(map)
        _ = input.handle(press)
        var modal = TerminalHitMap<String>(exclusiveScope: "dialog")
        modal.add("background", in: frame, input: .both)
        modal.add("front", in: frame, scope: "dialog")
        input.update(modal)
        XCTAssertNil(input.handle(release))
        XCTAssertNil(input.handle(.init(.wheel(.down), at: point)))
        XCTAssertNil(input.handle(.init(.press(.primary), at: outside)))
        XCTAssertEqual(input.handle(press), .press("front"))
        input.cancel()
        XCTAssertNil(input.handle(release))
    }

    func testMappedWrappedContentRetainsSourceOffsetsAndWholeVisibleCharacters() throws {
        let lines = [TerminalModalLine(text: "go go\n\n日本 go", continuationIndent: ">")]
        let wrapped = TerminalTextLayout.wrapWithSource(lines, width: 4)
        XCTAssertEqual(wrapped.map(\.line.text), ["go", ">go", "", "日本", ">go"])
        XCTAssertEqual(wrapped.map(\.characterRange), [0..<2, 3..<5, 6..<6, 7..<9, 10..<12])
        var viewport = TerminalTextViewport(lines: ["same", "same", "A日本B"], scrollOffset: 2,
                                            scrollbar: .init(visibility: .hidden))
        let body = TerminalFrame(column: 5, line: 7, width: 6, height: 1)
        let layout = viewport.layout(in: body)
        let hit = try XCTUnwrap(layout.textHit(at: .init(column: 7, line: 7)))
        XCTAssertEqual(hit.sourceLine, 2)
        XCTAssertEqual(hit.characterRange, 1..<2)
        XCTAssertEqual(hit.frame, TerminalFrame(column: 6, line: 7, width: 2, height: 1))
        XCTAssertNil(wrapped[1].hit(at: .init(column: 5, line: 7), in: body))
        let narrow = TerminalFrame(column: 0, line: 0, width: 1, height: 1)
        XCTAssertNil(wrapped[3].hit(at: .init(column: 0, line: 0), in: narrow))
        let cells = TerminalTextCells("A日e\u{301}👩‍💻")
        XCTAssertEqual((0...6).map(cells.insertionOffset(atColumn:)), [0,1,2,2,3,4,4])
    }

    func testActualTerminalSizeCancelsPressEvenWhenPaintedMapIsIdentical() {
        var map = TerminalHitMap<String>()
        map.add("run", in: .init(column: 0, line: 0, width: 16, height: 3))
        var input = TerminalPointerInteraction<String>()
        let press = TerminalPointerEvent(.press(.primary), at: point)
        let release = TerminalPointerEvent(.release(.primary), at: point)
        input.update(map, terminalSize: .init(width: 60, height: 6))
        for size in [TerminalSize(width: 50, height: 6), .init(width: 50, height: 5)] {
            XCTAssertEqual(input.handle(press), .press("run"))
            input.update(map, terminalSize: size)
            XCTAssertNil(input.handle(release))
            XCTAssertEqual(input.handle(press), .press("run"))
            input.update(map, terminalSize: size)
            XCTAssertEqual(input.handle(release), .release("run", inside: true))
            XCTAssertNil(input.handle(release))
        }
    }

    func testCaptureSurvivesPartialCoverageButCannotResumeAfterAllCellsAreCovered() {
        let frame = TerminalFrame(column: 0, line: 0, width: 5, height: 4)
        var clear = TerminalHitMap<String>()
        clear.add("button", in: frame)
        let press = TerminalPointerEvent(.press(.primary), at: point)
        let release = TerminalPointerEvent(.release(.primary), at: point)
        // Cover individual cells with blockers, disabled targets and other primary targets in paint order.
        for hole in [nil, point, .init(column: 0, line: 0), .init(column: 4, line: 3)] as [TerminalPoint?] {
            var covered = clear
            for y in 0..<frame.height {
                for x in 0..<frame.width where hole != TerminalPoint(column: x, line: y) {
                    let cell = TerminalFrame(column: x, line: y, width: 1, height: 1)
                    if y == 1 { covered.block(cell) }
                    else { covered.add("other", in: cell, isEnabled: x.isMultiple(of: 2)) }
                }
            }
            covered.block(frame, input: .wheel)
            var input = TerminalPointerInteraction<String>()
            input.update(clear)
            XCTAssertEqual(input.handle(press), .press("button"))
            input.update(covered)
            XCTAssertEqual(input.captured, hole == nil ? nil : "button")
            input.update(clear)
            XCTAssertEqual(input.handle(release), hole == nil ? nil : .release("button", inside: true))
        }
    }

    func testFooterAndScrolledHelpReturnOnlyPaintedActionCells() throws {
        func binding(_ id: String, enabled: Bool = true, actionable: Bool = true) -> TerminalKeyBindingPresentation {
            .init(id: id, shortcut: "x", description: "Same name", compactDescription: "S", groupID: "g",
                  groupTitle: "Group", isEnabled: enabled, isActionable: actionable)
        }
        let bindings = [binding("one"), binding("two", enabled: false), binding("legend", actionable: false)]
        let bar = TerminalStatusBar(items: bindings.statusBarItems(disabledVisibility: .include))
        for width in 0...50 {
            let frame = TerminalFrame(column: 2, line: 1, width: width, height: 1)
            let regions = bar.actionRegions(in: frame)
            let line = Array(bar.text(width: width))
            for region in regions {
                let x = region.frame.column - frame.column
                XCTAssertTrue(["x", "S", "Same name"].contains(String(line[x..<x + region.frame.width])))
                XCTAssertEqual(region.action.isEnabled, region.action.id == "one")
                XCTAssertNotEqual(region.action.id, "legend")
            }
            XCTAssertFalse(regions.contains { $0.frame.contains(column: 2, line: 1) })
        }
        let wide = bar.actionRegions(in: .init(column: 0, line: 0, width: 50, height: 1))
        XCTAssertEqual(wide.map(\.action.id), ["one","one","two","two"])
        let help = TerminalBindingHelp.lines(from: bindings, width: 7, disabledVisibility: .include)
        var modal = TerminalModal(title: "Help", styledLines: help, minimumWidth: 2, maximumHeight: 4,
                                  scrollbar: .init(visibility: .hidden))
        let frame = TerminalFrame(column: 2, line: 1, width: 11, height: 4)
        var canvas = TerminalCanvas(size: .init(width: 20, height: 8))
        var observed = Set<String>()
        for offset in 0..<help.count {
            modal.scrollOffset = offset
            let layout = modal.drawWithLayout(on: &canvas, in: frame)
            for region in layout.actionRegions {
                XCTAssertEqual(region.action.isEnabled, region.action.id == "one")
                let row = Array(canvas.snapshot().lines[region.frame.line])
                let text = String(row[region.frame.column..<region.frame.column + region.frame.width])
                XCTAssertTrue(["x","Same","name"].contains(text), text)
                observed.insert(region.action.id)
            }
        }
        XCTAssertEqual(observed, ["one","two"])
    }

    func testScrollbarTargetsMatchDrawingAndKeepGrabOffset() throws {
        for spacing in 0...1 {
            for height in 0...15 {
                for visibility: TerminalScrollbarVisibility in [.hidden,.whenNeeded] {
                    let bar = TerminalScrollbar(visibility: visibility, gutter: .stable, contentSpacing: spacing)
                    for count in [0,2,80] {
                        let layout = bar.layout(in: .init(column: 1, line: 2, width: 8, height: height), contentLength: count, offset: 30)
                        var map = TerminalHitMap<TerminalScrollTarget>()
                        map.addScrollLayout(layout) { $0 }
                        var canvas = TerminalCanvas(size: .init(width: 11, height: 20))
                        bar.draw(on: &canvas, layout: layout)
                        for row in 0..<height {
                            let point = TerminalPoint(column: layout.scrollbarFrame.column, line: row + 2)
                            let glyph = Array(canvas.snapshot().lines[point.line])[point.column]
                            let target = map.target(at: point)
                            if glyph == " " || glyph == "↕" { XCTAssertNil(target) }
                            else { XCTAssertEqual(bar.glyph(for: try XCTUnwrap(target)), glyph) }
                            if spacing == 1 {
                                XCTAssertNil(map.target(at: .init(column: point.column - 1, line: point.line), for: .wheel))
                            }
                        }
                    }
                }
            }
        }
        let bar = TerminalScrollbar()
        let layout = bar.layout(in: .init(column: 4, line: 10, width: 12, height: 14), contentLength: 41, offset: 13)
        let geometry = TerminalScrollbarGeometry(state: layout.state, length: 14)
        let line = layout.scrollbarFrame.line + geometry.thumbRange.upperBound - 1
        let drag = try XCTUnwrap(TerminalScrollbarDrag(at: .init(column: layout.scrollbarFrame.column, line: line), layout: layout))
        XCTAssertEqual(drag.offset(at: line), 13)
        XCTAssertGreaterThan(drag.offset(at: line + 1), 13)
        XCTAssertEqual(drag.offset(at: Int.min), 0)
        XCTAssertEqual(drag.offset(at: Int.max), layout.state.maximumOffset)
        for distance in -2...3 {
            let offset = drag.offset(at: line + distance)
            let next = bar.layout(in: .init(column: 4, line: 10, width: 12, height: 14), contentLength: 41, offset: offset)
            let thumb = TerminalScrollbarGeometry(state: next.state, length: 14).thumbRange
            XCTAssertEqual(thumb.lowerBound, geometry.thumbRange.lowerBound + distance)
        }
        let hidden = TerminalScrollbar(visibility: .hidden, gutter: .stable).layout(
            in: .init(column: 4, line: 10, width: 12, height: 14), contentLength: 41, offset: 13)
        XCTAssertNil(TerminalScrollbarDrag(at: .init(column: hidden.scrollbarFrame.column, line: line), layout: hidden))
        XCTAssertNil(TerminalScrollbarDrag(at: .init(column: layout.contentFrame.column, line: line), layout: layout))
    }

    func testTableHitUsesPaintedColumnsAndScrolledBodyOnly() {
        let table = TerminalTable(columns: [.init(header: "A", width: 2), .init(header: "B", width: 2)],
                                  rows: (0..<20).map { .init(cells: [.init(String($0)), .init("b")]) },
                                  scrollbar: .init(gutter: .stable, contentSpacing: 1))
        let layout = table.layout(in: .init(column: 2, line: 4, width: 14, height: 4), rowOffset: 8)
        XCTAssertEqual(table.cell(at: .init(column: 4, line: 5), in: layout)?.row, 8)
        XCTAssertEqual(table.cell(at: .init(column: 8, line: 6), in: layout)?.column, 1)
        for point in [TerminalPoint(column: 4, line: 4), .init(column: 2, line: 5), .init(column: 6, line: 5),
                      .init(column: 14, line: 5), .init(column: 15, line: 5), .init(column: 4, line: 8)] {
            XCTAssertNil(table.cell(at: point, in: layout))
        }
    }

    func testDrawnViewportHitsOnlyCompleteCharactersOnTheCanvas() {
        let cases: [(origin: Int, width: Int, drawn: String, offsets: [Int?])] = [
            (0, 3, "ab ", [0, 1, nil]),
            (0, 4, "ab日", [0, 1, 2, 2]),
            (-3, 3, " Z ", [nil, 3, nil]),
            (-2, 3, "日Z", [2, 2, 3]),
            (0, 0, "", [])
        ]
        for sample in cases {
            var canvas = TerminalCanvas(size: .init(width: sample.width, height: 1))
            var viewport = TerminalTextViewport(lines: ["first", "ab日Z", "last"], scrollbar: .init(visibility: .hidden))
            let frame = TerminalFrame(column: sample.origin, line: -1, width: 8, height: 3)
            let layout = viewport.draw(on: &canvas, frame: frame)
            XCTAssertEqual(canvas.snapshot().lines, [sample.drawn])
            XCTAssertEqual(layout.visibleLines, sample.width > 0 ? ["ab日Z"] : [])
            XCTAssertEqual(layout.wrappedLines, ["first", "ab日Z", "last"])
            for (column, offset) in sample.offsets.enumerated() {
                let hit = layout.textHit(at: .init(column: column, line: 0))
                XCTAssertEqual(hit?.characterRange, offset.map { $0..<($0 + 1) })
                XCTAssertEqual(hit?.sourceLine, offset.map { _ in 1 })
                let row = TerminalFrame(column: frame.column, line: 0, width: frame.width, height: 1)
                XCTAssertEqual(layout.sourceRows[1].hit(at: .init(column: column, line: 0), in: row,
                                                       clippedTo: canvas.bounds), hit)
            }
            for point in [TerminalPoint(column: -1, line: 0), .init(column: sample.width, line: 0),
                          .init(column: 0, line: -1), .init(column: 0, line: 1)] {
                XCTAssertNil(layout.textHit(at: point))
            }
        }
    }

    func testDrawnModalActionsAndTextHitsMatchPaintedGraphemes() {
        let accent = "e\u{301}"
        let line = TerminalModalLine(segments: [.init("ab"), .init("日", action: .init(id: "open")),
                                                 .init(accent + "🌊z", action: .init(id: "next"))])
        let modal = TerminalModal(title: "", styledLines: [line], preferredWidth: 11, minimumWidth: 2,
                                  preferredHeight: 3, horizontalPadding: 0)
        let glyphs: [(text: String, start: Int, width: Int, id: String?)] = [
            ("a", 1, 1, nil), ("b", 2, 1, nil), ("日", 3, 2, "open"),
            (accent, 5, 1, "next"), ("🌊", 6, 2, "next"), ("z", 8, 1, "next")
        ]
        for (origin, width, height) in [(0, 11, 3), (0, 4, 3), (0, 7, 3), (-4, 6, 3), (-7, 3, 3), (0, 11, 1)] {
            var canvas = TerminalCanvas(size: .init(width: width, height: height))
            let layout = modal.drawWithLayout(on: &canvas, in: .init(column: origin, line: 0, width: 11, height: 3))
            let snapshot = canvas.snapshot()
            var map = TerminalHitMap<String>()
            for region in layout.actionRegions {
                map.add(region.action.id, in: region.frame)
            }
            var pointer = TerminalPointerInteraction<String>()
            pointer.update(map)
            for (index, glyph) in glyphs.enumerated() {
                let start = origin + glyph.start
                let fits = start >= 0 && start + glyph.width <= width && height > 1
                if fits { XCTAssertEqual(snapshot.cells[1][start].text, glyph.text) }
                for column in start..<(start + glyph.width) {
                    let point = TerminalPoint(column: column, line: 1)
                    if !fits && height > 1 && (0..<width).contains(column) {
                        XCTAssertEqual(snapshot.cells[1][column].text, " ")
                    }
                    XCTAssertEqual(layout.textHit(at: point)?.characterRange, fits ? index..<(index + 1) : nil)
                    let action = fits ? glyph.id : nil
                    XCTAssertEqual(pointer.handle(.init(.press(.primary), at: point)), action.map { .press($0) })
                    XCTAssertEqual(pointer.handle(.init(.release(.primary), at: point)), action.map { .release($0, inside: true) })
                }
            }
        }
    }

    func testDrawnTableClipsCellsAndPreservesOriginalIndices() {
        let table = TerminalTable(columns: [.init(header: "A", width: 2), .init(header: "B", width: 3)],
                                  rows: (0..<6).map { .init(cells: [.init("a"), .init("B\($0)")]) },
                                  columnSpacing: 1, selectionGutterWidth: 0, scrollbar: .init(visibility: .hidden))
        let frame = TerminalFrame(column: -3, line: -2, width: 8, height: 4)
        var canvas = TerminalCanvas(size: .init(width: 2, height: 1))
        let drawn = table.draw(on: &canvas, frame: frame, rowOffset: 1)
        XCTAssertEqual(canvas.snapshot().lines, ["B2"])
        let cells = table.cellFrames(forRow: 2, in: drawn)
        XCTAssertEqual(cells.filter { !$0.isEmpty }, [.init(column: 0, line: 0, width: 2, height: 1)])
        for column in 0..<2 {
            let hit = table.cell(at: .init(column: column, line: 0), in: drawn)
            XCTAssertEqual(hit?.row, 2)
            XCTAssertEqual(hit?.column, 1)
        }
        for index in [1, 3] { XCTAssertTrue(table.cellFrames(forRow: index, in: drawn).isEmpty) }
        for point in [TerminalPoint(column: -2, line: 0), .init(column: 2, line: 0),
                      .init(column: 0, line: -1), .init(column: 0, line: 1)] {
            XCTAssertNil(table.cell(at: point, in: drawn))
        }
    }

    func testCustomDrawReturnsExactlyTheGlyphsInsideParentAndCanvas() {
        var canvas = TerminalCanvas(size: .init(width: 6, height: 2))
        let row = TerminalFrame(column: -1, line: 0, width: 10, height: 2)
        let parent = TerminalFrame(column: 0, line: 0, width: 5, height: 2)
        // Inside the row: 日 at -1...0, A at 1, 🌊 at 2...3, and 本 at 4...5.
        let painted = canvas.draw("日A🌊本", in: row, clippedTo: parent)
        XCTAssertEqual(canvas.snapshot().lines, [" A🌊  ", "      "])
        XCTAssertEqual(painted, .init(column: 1, line: 0, width: 3, height: 1))
        var map = TerminalHitMap<String>()
        if let painted { map.add("open", in: painted) }
        for column in 0..<6 {
            XCTAssertEqual(map.target(at: .init(column: column, line: 0)), (1...3).contains(column) ? "open" : nil)
        }
        let snapshot = canvas.snapshot()
        XCTAssertNil(canvas.draw("日", in: .init(column: 5, line: 0, width: 2, height: 1)))
        XCTAssertNil(canvas.draw("hidden", in: row, clippedTo: .init(column: 0, line: 1, width: 6, height: 1)))
        XCTAssertNil(canvas.draw("hidden", in: .init(column: 0, line: -1, width: 6, height: 2)))
        XCTAssertNil(canvas.draw("\u{301}", in: row))
        XCTAssertEqual(canvas.snapshot(), snapshot)
    }

    func testStatusBarDrawReturnsOnlyPaintedShortcutAndLabelCells() {
        let accent = "e\u{301}"
        let bar = TerminalStatusBar(items: [.init(shortcut: "k", label: "a日" + accent, actionID: "edit")])
        let cases: [(origin: Int, width: Int, height: Int, visible: [Int])] = [
            (0, 8, 1, [1, 3, 4, 5, 6]), (0, 5, 1, [1, 3]), (-5, 3, 1, [1]),
            (0, 8, 0, []), (0, 0, 1, [])
        ]
        for sample in cases {
            var canvas = TerminalCanvas(size: .init(width: sample.width, height: sample.height))
            let frame = TerminalFrame(column: sample.origin, line: 0, width: 8, height: 1)
            let regions = bar.drawWithActionRegions(on: &canvas, frame: frame)
            let columns = regions.flatMap { Array($0.frame.column..<($0.frame.column + $0.frame.width)) }
            XCTAssertEqual(columns, sample.visible)
            XCTAssertTrue(regions.allSatisfy { $0.action.id == "edit" })
            if let row = canvas.snapshot().cells.first {
                let painted = row.indices.filter { row[$0].isContinuation || row[$0].text != " " }
                XCTAssertEqual(columns, painted)
            }
            if sample.origin == 0 && sample.width == 8 && sample.height == 1 {
                XCTAssertEqual(regions, bar.actionRegions(in: frame))
            }
        }
    }

    func testParentClipOnlyNarrowsDrawnScrollTargets() {
        var list = TerminalSelectableList(rows: (0..<10).map(String.init), scrollOffset: 2)
        var canvas = TerminalCanvas(size: .init(width: 4, height: 2))
        let frame = TerminalFrame(column: -3, line: -1, width: 8, height: 5)
        let drawn = list.draw(on: &canvas, frame: frame)
        let parent = TerminalFrame(column: 2, line: -1, width: 10, height: 2)
        let clipped = drawn.clipped(to: parent)
        XCTAssertEqual(clipped.visibleFrame, .init(column: 2, line: 0, width: 2, height: 1))
        XCTAssertEqual(clipped.visibleRowRange, 3..<4)
        XCTAssertEqual(clipped.state, drawn.state)
        var map = TerminalHitMap<TerminalScrollTarget>()
        map.addScrollLayout(drawn, clippedTo: parent) { $0 }
        for point in [TerminalPoint(column: 1, line: 0), .init(column: 2, line: -1),
                      .init(column: 2, line: 1), .init(column: 4, line: 0)] {
            XCTAssertNil(map.target(at: point, for: .wheel))
        }
        XCTAssertEqual(map.target(at: .init(column: 3, line: 0), for: .wheel), .content)
    }

    func testDrawnListClipsRowsWheelAndScrollbarCapture() {
        let frame = TerminalFrame(column: -3, line: -1, width: 8, height: 5)
        var list = TerminalSelectableList(rows: (0..<10).map { "row \($0)" }, scrollOffset: 2)
        for width in [5, 4, 0] {
            var canvas = TerminalCanvas(size: .init(width: width, height: 2))
            let layout = list.draw(on: &canvas, frame: frame)
            var map = TerminalHitMap<TerminalScrollTarget>()
            map.addScrollLayout(layout) { $0 }
            XCTAssertNil(layout.frame(forVisibleIndex: 2))
            XCTAssertNil(layout.frame(forVisibleIndex: 5))
            let row = TerminalFrame(column: 0, line: 0, width: 4, height: 1)
            XCTAssertEqual(layout.frame(forVisibleIndex: 3), width > 0 ? row : nil)
            XCTAssertEqual(layout.visibleIndex(at: .init(column: 0, line: 0)), width > 0 ? 3 : nil)
            XCTAssertEqual(map.target(at: .init(column: 0, line: 0), for: .wheel), width > 0 ? .content : nil)
            XCTAssertNil(map.target(at: .init(column: -1, line: 0), for: .wheel))
            XCTAssertNil(map.target(at: .init(column: 0, line: 2), for: .wheel))
            let thumb = TerminalPoint(column: 4, line: 0)
            XCTAssertEqual(map.target(at: thumb), width == 5 ? .thumb : nil)
            XCTAssertEqual(TerminalScrollbarDrag(at: thumb, layout: layout) != nil, width == 5)
            let moved = layout.translated(column: 10, line: 7)
            XCTAssertNil(moved.visibleIndex(at: .init(column: 9, line: 7)))
            XCTAssertEqual(moved.visibleIndex(at: .init(column: 10, line: 7)), width > 0 ? 3 : nil)
        }
    }

    func testLegacyCRLFMatchesVersion040ForBothParseEntryPoints() {
        let together: [TerminalKey] = [.character("x"), .character("\r\n"), .character("y")]
        let split: [TerminalKey] = [.character("x"), .enter, .enter, .character("y")]
        for (chunks, expected) in [(["x\r\ny"], together), (["x\r", "\ny"], split)] {
            var strings = TerminalKeyDecoder()
            var bytes = TerminalKeyDecoder()
            var typed = TerminalInputDecoder()
            XCTAssertEqual(chunks.flatMap { strings.parse($0) } + strings.flush(), expected)
            XCTAssertEqual(chunks.flatMap { bytes.parse(data: Data($0.utf8)) } + bytes.flush(), expected)
            XCTAssertEqual(chunks.flatMap { typed.parse(data: Data($0.utf8)) } + typed.flush(),
                           [.key(.character("x")), .key(.enter), .key(.character("y"))])
        }
    }

    func testTableHitsKeepTheDrawnColumnsUntilTheNextPaint() {
        var table = TerminalTable(columns: [.init(header: "A", width: 2), .init(header: "B", width: 4)],
                                  rows: [.init(cells: [.init("aa"), .init("bb")])],
                                  columnSpacing: 1, selectionGutterWidth: 0)
        var canvas = TerminalCanvas(size: .init(width: 14, height: 3))
        let frame = TerminalFrame(column: 0, line: 0, width: 14, height: 3)
        let firstB = TerminalPoint(column: 3, line: 1)
        let painted = table.draw(on: &canvas, frame: frame)
        let originalCells = [TerminalFrame(column: 0, line: 1, width: 2, height: 1),
                             TerminalFrame(column: 3, line: 1, width: 4, height: 1)]
        XCTAssertTrue(canvas.snapshot().lines[1].hasPrefix("aa bb"))
        XCTAssertEqual(table.cellFrames(forRow: 0, in: painted), originalCells)
        table.columns[0].width = 5
        XCTAssertEqual(table.cell(at: firstB, in: painted)?.column, 1)
        XCTAssertEqual(table.cellFrames(forRow: 0, in: painted), originalCells)
        let translated = painted.translated(column: 7, line: 2)
        XCTAssertEqual(table.cell(at: .init(column: 10, line: 3), in: translated)?.column, 1)

        let repainted = table.draw(on: &canvas, frame: frame)
        XCTAssertTrue(canvas.snapshot().lines[1].hasPrefix("aa    bb"))
        XCTAssertEqual(table.cell(at: firstB, in: repainted)?.column, 0)
        table.columnSpacing = 3
        table.selectionGutterWidth = 2
        table.columns.removeLast()
        XCTAssertEqual(table.cellFrames(forRow: 0, in: painted), originalCells)
        XCTAssertEqual(table.cell(at: .init(column: 6, line: 1), in: repainted)?.column, 1)
        let current = table.layout(in: frame)
        XCTAssertEqual(table.cellFrames(forRow: 0, in: current),
                       [TerminalFrame(column: 2, line: 1, width: 5, height: 1)])
    }

    func testClippedTableKeepsAnIndexedSlotForEveryColumnOfAVisibleRow() {
        var table = TerminalTable(columns: ["A", "B", "C"].map { .init(header: $0, width: 2) },
                                  rows: (0..<3).map { _ in .init(cells: [.init("aa"), .init("bb"), .init("cc")]) },
                                  columnSpacing: 1, selectionGutterWidth: 0, scrollbar: .init(visibility: .hidden))
        for (width, expected) in [(1, [1, 0, 0]), (2, [2, 0, 0]), (4, [2, 1, 0]), (8, [2, 2, 2])] {
            let frame = TerminalFrame(column: 0, line: 0, width: width, height: 2)
            var canvas = TerminalCanvas(size: .init(width: width, height: 2))
            let drawn = table.draw(on: &canvas, frame: frame, rowOffset: 1)
            for layout in [drawn, table.layout(in: frame, rowOffset: 1)] {
                XCTAssertEqual(table.cellFrames(forRow: 1, in: layout).map(\.width), expected)
                XCTAssertTrue(table.cellFrames(forRow: 0, in: layout).isEmpty)
                for x in 0..<width {
                    let hit = table.cell(at: .init(column: x, line: 1), in: layout)
                    XCTAssertEqual(hit?.column, x % 3 == 2 ? nil : x / 3)
                }
            }
        }
        let frame = TerminalFrame(column: 0, line: 0, width: 1, height: 2)
        let old = table.layout(in: frame)
        table.columns.removeLast()
        XCTAssertEqual(table.cellFrames(forRow: 0, in: old).map(\.width), [1, 0, 0])
        XCTAssertEqual(table.cellFrames(forRow: 0, in: table.layout(in: frame)).map(\.width), [1, 0])
    }
}
