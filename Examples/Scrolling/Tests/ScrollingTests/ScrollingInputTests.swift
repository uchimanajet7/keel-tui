import KeelTUI
import XCTest
@testable import Scrolling

@MainActor
final class ScrollingInputTests: XCTestCase {
    private let up = "\u{1b}[<64;105;27M"
    private let down = "\u{1b}[<65;105;27M"

    private func click(_ column: Int, _ row: Int) -> String {
        let point = "\u{1b}[<0;\(column);\(row)"
        return point + "M" + point + "m"
    }

    func testListDoubleClickOpensTheScrolledStopAndCloseRestoresTheSelection() {
        var frame = ""
        let example = ScrollingExample { frame = $0 }
        example.display(size: .init(width: 80, height: 24))
        let time = ContinuousClock.now
        let bakery = click(50, 2)
        let scroll = String(repeating: "\u{1b}[<65;50;2M", count: 5)
        example.receive(Data((scroll + bakery).utf8), receivedAt: time)
        XCTAssertTrue(frame.contains("\u{1b}[7m› Corner bakery"))
        XCTAssertFalse(frame.contains("Stop details"))
        let selected = frame

        example.receive(Data(bakery.utf8), receivedAt: time)
        XCTAssertTrue(frame.contains("Stop details") && frame.contains("Corner bakery"))
        XCTAssertTrue(frame.contains("Market morning · Stop 1 of 5"))
        XCTAssertTrue(frame.contains("Start where the bread comes out of the oven."))
        let details = frame
        example.receive(Data((bakery + click(50, 3) + "2").utf8), receivedAt: time)
        XCTAssertEqual(frame, details)

        XCTAssertTrue(frame.contains("Close details"))
        example.receive(Data(click(5, 24).utf8), receivedAt: time)
        XCTAssertEqual(frame, selected)
        let spiceHall = click(50, 3)
        example.receive(Data((spiceHall + spiceHall).utf8), receivedAt: time)
        XCTAssertTrue(frame.contains("Spice hall") && frame.contains("Market morning · Stop 2 of 5"))
    }

    func testDoubleClickInEitherTableColumnOpensTheMatchingStop() {
        let time = ContinuousClock.now
        let nextRead = time.advanced(by: .nanoseconds(1))
        for column in [5, 55] {
            var frame = ""
            let example = ScrollingExample { frame = $0 }
            example.display(size: .init(width: 185, height: 24))
            let bridge = click(column, 13)
            example.receive(Data(("2" + bridge).utf8), receivedAt: time)
            XCTAssertTrue(frame.contains("\u{1b}[7m› 桜橋 (Cherry Bridge)") && frame.contains("Focus: Table"))
            XCTAssertFalse(frame.contains("Stop details"))
            let selected = frame
            example.receive(Data(bridge.utf8), receivedAt: nextRead)
            XCTAssertTrue(frame.contains("Stop details") && frame.contains("桜橋 (Cherry Bridge)"))
            XCTAssertTrue(frame.contains("Along the canal · Stop 1 of 5"))
            XCTAssertTrue(frame.contains("for the towpath."))
            example.receive(Data(click(5, 24).utf8), receivedAt: nextRead)
            XCTAssertEqual(frame, selected)
        }
    }

    func testDifferentRowsSlowClicksAndInterruptedClicksOnlySelect() {
        var frame = ""
        let example = ScrollingExample { frame = $0 }
        example.display(size: .init(width: 80, height: 24))
        let pier = click(50, 5)
        let start = ContinuousClock.now
        let later = start.advanced(by: .seconds(60))
        example.receive(Data((click(50, 4) + pier).utf8), receivedAt: start)
        XCTAssertTrue(frame.contains("› Lantern pier"))
        XCTAssertFalse(frame.contains("Stop details"))
        example.receive(Data(pier.utf8), receivedAt: later)
        XCTAssertFalse(frame.contains("Stop details"))

        let paste = "\u{1b}[200~notes\u{1b}[201~"
        let drag = "\u{1b}[<0;50;5M\u{1b}[<32;51;5M\u{1b}[<0;51;5m"
        let wheel = "\u{1b}[<64;50;5M"
        for interruption in ["x", paste, drag, wheel, "??"] {
            example.receive(Data((interruption + pier).utf8), receivedAt: later)
            XCTAssertTrue(frame.contains("› Lantern pier"))
            XCTAssertFalse(frame.contains("Stop details"))
        }
        example.display(size: .init(width: 81, height: 24))
        example.receive(Data(pier.utf8), receivedAt: later)
        XCTAssertFalse(frame.contains("Stop details"))
        example.receive(Data(pier.utf8), receivedAt: later)
        XCTAssertTrue(frame.contains("Stop details") && frame.contains("Harbor walk · Stop 4 of 5"))
    }

    func testEnterOpensTheKeyboardSelectionAndEscapeRestoresEachPane() {
        for focus in ["\t", "2"] {
            var frame = ""
            var onClose: XCTestExpectation?
            let example = ScrollingExample {
                frame = $0
                onClose?.fulfill()
                onClose = nil
            }
            example.display(size: .init(width: 40, height: 8))
            example.receive(Data("\r".utf8))
            XCTAssertFalse(frame.contains("Stop details"))
            example.receive(Data((focus + "j").utf8))
            let selected = frame
            example.receive(Data("\r".utf8))
            XCTAssertTrue(frame.contains("Stop details") && frame.contains("Harbor walk · Stop 2 of 5"))

            let closed = expectation(description: "Escape closes stop details")
            onClose = closed
            example.receive(Data([0x1b]))
            wait(for: [closed], timeout: 2)
            XCTAssertEqual(frame, selected)
        }
    }

    func testWheelAtTheBoundaryDoesNotQueueScreensAheadOfHelp() {
        var frames: [String] = []
        let example = ScrollingExample { frames.append($0) }
        example.display(size: .init(width: 185, height: 43))
        example.receive(Data((String(repeating: up, count: 64) + "?").utf8))
        XCTAssertEqual(frames.count, 2)
        XCTAssertTrue(frames.last?.contains("Scrolling help") == true)
    }

    func testWheelReversalAcrossReadsClampsEveryMovementAndPaintsWithoutFurtherInput() {
        var frames: [String] = []
        var scheduled: [@MainActor () -> Void] = []
        let example = ScrollingExample(scheduleScrollFrame: { scheduled.append($0) }) { frames.append($0) }
        example.display(size: .init(width: 185, height: 43))
        example.receive(Data(String(repeating: down, count: 64).utf8))
        example.receive(Data(String(repeating: up, count: 9).utf8))
        XCTAssertEqual(scheduled.count, 1)
        scheduled.first?()
        XCTAssertEqual(frames.count, 2)
        let firstRow = frames.last?.components(separatedBy: "\r\n").dropFirst().first
        // With 39 visible stops, nine rows up from the last viewport starts at stop 13.
        XCTAssertTrue(firstRow?.contains("Lock keeper's cottage") == true)
        XCTAssertTrue(firstRow?.contains("Harbor walk") == true)
    }

    func testOutwardWheelAtEitherEndSchedulesNothingAndTheNextInputActsOnce() {
        let stops = Walk.guide.flatMap(\.stops)
        let click = "\u{1b}[<0;105;3M\u{1b}[<0;105;3m"
        for bottom in [false, true] {
            for split in [false, true] {
                for next in [click, "?"] {
                    var frames: [String] = [], scheduled: [@MainActor () -> Void] = []
                    let example = ScrollingExample(scheduleScrollFrame: { scheduled.append($0) }) { frames.append($0) }
                    example.display(size: .init(width: 185, height: 43))
                    if bottom {
                        example.receive(Data(String(repeating: down, count: 64).utf8))
                        XCTAssertEqual(scheduled.count, 1)
                        scheduled.first?()
                        scheduled.removeAll()
                    }
                    let topIndex = bottom ? stops.count - 39 : 0
                    XCTAssertTrue(frames.last?.components(separatedBy: "\r\n")[1].contains(stops[topIndex]) == true)
                    let count = frames.count
                    let burst = String(repeating: bottom ? down : up, count: 64)
                    if split {
                        example.receive(Data(burst.utf8))
                        XCTAssertEqual(frames.count, count)
                        example.receive(Data(next.utf8))
                    } else {
                        example.receive(Data((burst + next).utf8))
                    }
                    XCTAssertTrue(scheduled.isEmpty)
                    XCTAssertEqual(frames.count, count + 1)
                    let result = next == click ? "\u{1b}[7m› " + stops[topIndex + 1] : "Scrolling help"
                    XCTAssertTrue(frames.last?.contains(result) == true, result)
                }
            }
        }
    }

    func testThumbReleaseUsesFinalPositionBeforeNextClickWithoutSelectingThroughTheBar() {
        let stops = Walk.guide.flatMap(\.stops)
        let press = "\u{1b}[<0;184;3M", move = "\u{1b}[<32;184;6M"
        let click = "\u{1b}[<0;105;2M\u{1b}[<0;105;2m"
        for releaseRow in [40, 50] {
            var frames: [String] = [], scheduled: [@MainActor () -> Void] = []
            let example = ScrollingExample(scheduleScrollFrame: { scheduled.append($0) }) { frames.append($0) }
            example.display(size: .init(width: 185, height: 43))
            example.receive(Data((press + move).utf8))
            let release = "\u{1b}[<0;105;\(releaseRow)m"
            example.receive(Data((release + click).utf8))
            let topStop = stops[stops.count - 39]
            XCTAssertTrue(frames.last?.components(separatedBy: "\r\n")[1].contains("\u{1b}[7m› " + topStop) == true)
            // The thumb moves while focus stays on Text. Only the subsequent row click selects a stop.
            XCTAssertEqual(frames.filter { $0.contains("Focus: List") }.count, 1)
            XCTAssertTrue(frames.dropFirst().dropLast().allSatisfy { !$0.contains("\u{1b}[7m› ") })
            let count = frames.count
            for paint in scheduled { paint() }
            XCTAssertEqual(frames.count, count)
        }
    }

    func testClickAfterWheelInSameReadSelectsTheNewlyVisibleRow() {
        var frames: [String] = []
        let example = ScrollingExample { frames.append($0) }
        example.display(size: .init(width: 185, height: 43))
        let clickFirstRow = "\u{1b}[<0;105;2M\u{1b}[<0;105;2m"
        example.receive(Data((String(repeating: down, count: 5) + clickFirstRow).utf8))
        let firstRow = frames.last?.components(separatedBy: "\r\n").dropFirst().first
        XCTAssertTrue(firstRow?.contains("\u{1b}[7m› Corner bakery") == true)
        XCTAssertTrue(frames.last?.contains("Focus: List") == true)
    }

    func testWheelReversalBeforeClickSelectsTheSameStopAcrossReadBoundaries() {
        let forward = String(repeating: down, count: 8), reverse = String(repeating: up, count: 3)
        let press = "\u{1b}[<0;105;2M", release = "\u{1b}[<0;105;2m"
        for reads in [[forward + reverse + press + release], [forward, reverse, press, release]] {
            var frames: [String] = []
            let example = ScrollingExample { frames.append($0) }
            example.display(size: .init(width: 185, height: 43))
            for bytes in reads { example.receive(Data(bytes.utf8)) }
            let stop = "\u{1b}[7m› Corner bakery"
            XCTAssertTrue(frames.last?.components(separatedBy: "\r\n")[1].contains(stop) == true)
            XCTAssertEqual(frames.filter { $0.contains(stop) }.count, 1)
        }
    }

    func testInputBeforeResizeNotificationCancelsRowClickAndKeepsKeyboardInput() throws {
        var frames: [String] = []
        let example = ScrollingExample { frames.append($0) }
        example.display(size: .init(width: 185, height: 43))
        let down = "\u{1b}[<0;105;4M"
        let up = "\u{1b}[<0;105;4m"
        example.receive(Data(down.utf8))
        let size = TerminalSize(width: 186, height: 44)
        example.receive(Data((up + down + up + "s").utf8), terminalSize: size)
        let resized = try XCTUnwrap(frames.last)
        XCTAssertTrue(resized.contains("› Ferry landing"))
        XCTAssertTrue(resized.contains("Spacing: 0"))
        example.receive(Data((down + up).utf8), terminalSize: size)
        XCTAssertTrue(try XCTUnwrap(frames.last).contains("› Tide clock"))
    }

    func testCopyTextReleasesMouseReportingAndRestoresTheExactBrowseFrame() throws {
        var sequences: [String] = []
        let session = TerminalLifecycle(isInteractive: true) { sequences.append($0) }
        XCTAssertTrue(session.enter(mouseMode: .buttonMotion))
        var frames: [String] = []
        var onNextDraw: XCTestExpectation?
        let example = ScrollingExample(lifecycle: session) { frame in
            frames.append(frame)
            onNextDraw?.fulfill()
            onNextDraw = nil
        }
        example.display(size: .init(width: 185, height: 43))
        example.receive(Data((String(repeating: down, count: 12) + "\u{1b}[<0;105;2M\u{1b}[<0;105;2m").utf8))
        let before = try XCTUnwrap(frames.last)
        XCTAssertTrue(before.contains("\u{1b}[7m› Lock keeper's cottage"))
        example.receive(Data("c".utf8))
        let copying = try XCTUnwrap(frames.last)
        XCTAssertEqual(session.mouseMode, .disabled)
        XCTAssertTrue(sequences.contains("\u{1b}[?1002l"))
        XCTAssertTrue(copying.contains("› Lock keeper's cottage"))
        XCTAssertFalse(copying.contains("\u{1b}[7m"))
        XCTAssertTrue(copying.contains("Drag to select text") && copying.contains("Cmd+C Copy   Esc Back"))
        let drawCount = frames.count
        example.receive(Data((up + "\u{1b}[<0;105;3M\u{1b}[<0;105;3m" + "2s?j").utf8))
        XCTAssertEqual(frames.count, drawCount, "Keep terminal text selection intact while dragging or receiving late reports.")

        let resumed = expectation(description: "Escape returns to browsing")
        onNextDraw = resumed
        example.receive(Data([0x1B]))
        wait(for: [resumed], timeout: 2)
        XCTAssertEqual(session.mouseMode, .buttonMotion)
        XCTAssertEqual(sequences.last, "\u{1b}[?1002h")
        XCTAssertEqual(frames.last, before)
        session.restore()
    }

    func testCompactCopyButtonWorksFromTableHelpAndDetails() throws {
        for view in ["2", "?", "\t\r"] {
            let session = TerminalLifecycle(isInteractive: true) { _ in }
            XCTAssertTrue(session.enter(mouseMode: .buttonMotion))
            var frame = ""
            let example = ScrollingExample(lifecycle: session) { frame = $0 }
            example.display(size: .init(width: 40, height: 14))
            example.receive(Data(view.utf8))
            let lines = frame.replacingOccurrences(of: "\u{1b}\\[[0-9;]*m", with: "", options: .regularExpression)
                .components(separatedBy: "\r\n")
            if view == "2" {
                XCTAssertTrue(lines[13].contains("1 Text") && lines[13].contains("2 Table"))
            }
            let row = try XCTUnwrap(lines.indices.suffix(2).first { lines[$0].contains("Copy") })
            let label = try XCTUnwrap(lines[row].range(of: "Copy"))
            let column = lines[row].distance(from: lines[row].startIndex, to: label.lowerBound) + 1
            example.receive(Data("\u{1b}[<0;\(column);\(row + 1)M\u{1b}[<0;\(column);\(row + 1)m".utf8))
            XCTAssertEqual(session.mouseMode, .disabled)
            XCTAssertTrue(frame.contains("Drag") && frame.contains("Cmd+C") && frame.contains("Esc Back"))
            XCTAssertFalse(frame.contains("\u{1b}[7m"))
            example.display(size: .init(width: 12, height: 6))
            XCTAssertTrue(frame.contains("Drag, Cmd+C") && frame.contains("Esc Back"))
            session.restore()
        }
    }

    func testDisplayedStopsAreDistinctAndTheAccentIsExplained() {
        let stops = Walk.guide.flatMap(\.stops)
        XCTAssertEqual(stops.count, 60)
        XCTAssertEqual(Set(stops).count, stops.count)
        var frame = ""
        let example = ScrollingExample { frame = $0 }
        example.display(size: .init(width: 185, height: 43))
        XCTAssertTrue(frame.contains("Cafe\u{301} sign (accented e)"))
        XCTAssertTrue(frame.contains("ends in e\u{301} (e with an acute accent)"))
        XCTAssertTrue(frame.unicodeScalars.contains("\u{301}"))
        XCTAssertTrue(frame.contains("桜橋"))
        example.receive(Data("G".utf8))
        XCTAssertTrue(frame.contains("Evening shore"))
        XCTAssertFalse(frame.contains("On the quay sign"))
    }

    func testTableAndRouteNotesBrowseIndependently() {
        var frame = ""
        let example = ScrollingExample { frame = $0 }
        example.display(size: .init(width: 185, height: 43))
        example.receive(Data("2".utf8))
        XCTAssertTrue(frame.contains("Ferry landing") && frame.contains("On the quay sign"))
        example.receive(Data("G".utf8))
        XCTAssertTrue(frame.contains("Lighthouse steps") && frame.contains("On the quay sign"))
        example.receive(Data("\tG".utf8))
        XCTAssertTrue(frame.contains("Walk west along the beach"))
        XCTAssertFalse(frame.contains("On the quay sign"))
    }
}
