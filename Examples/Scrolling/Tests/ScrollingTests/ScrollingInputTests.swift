import KeelTUI
import XCTest
@testable import Scrolling

@MainActor
final class ScrollingInputTests: XCTestCase {
    private let up = "\u{1b}[<64;105;27M"
    private let down = "\u{1b}[<65;105;27M"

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
        let repainted = expectation(description: "Scroll frame")
        let example = ScrollingExample { frame in
            frames.append(frame)
            if frames.count == 2 { repainted.fulfill() }
        }
        example.display(size: .init(width: 185, height: 43))
        example.receive(Data(String(repeating: down, count: 64).utf8))
        example.receive(Data(String(repeating: up, count: 9).utf8))
        wait(for: [repainted], timeout: 2)
        XCTAssertEqual(frames.count, 2)
        let firstRow = frames.last?.components(separatedBy: "\r\n").dropFirst().first
        // With 39 visible stops, nine rows up from the last viewport starts at stop 13.
        XCTAssertTrue(firstRow?.contains("Lock keeper's cottage") == true)
        XCTAssertTrue(firstRow?.contains("Harbor walk") == true)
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

    func testCompactCopyButtonWorksFromTableAndHelp() throws {
        for view in ["2", "?"] {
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
