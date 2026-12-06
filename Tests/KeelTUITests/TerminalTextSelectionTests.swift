import KeelTUI
import XCTest

final class TerminalTextSelectionTests: XCTestCase {
    func testWrappedRowHitsEditOneLogicalDraftInEitherDirection() throws {
        let draft = "Ferry\n日本海 e\u{301}👩‍💻"
        let rows = TerminalTextLayout.wrapWithSource([TerminalModalLine(text: draft)], width: 4)
        var selection = TerminalTextSelection(draft)
        func hit(_ logical: Int, trailing: Bool = false) throws -> TerminalTextHit {
            let line = try XCTUnwrap(rows.firstIndex { $0.characterRange.contains(logical) })
            let row = rows[line]
            let column = TerminalTextCells(row.line.text).column(atCharacterOffset: logical - row.characterRange.lowerBound)
            let frame = TerminalFrame(column: 2, line: 3 + line, width: 4, height: 1)
            return try XCTUnwrap(row.hit(at: .init(column: 2 + column + (trailing ? 1 : 0), line: frame.line), in: frame))
        }
        let first = try hit(6).characterRange.lowerBound
        let last = try hit(11, trailing: true).characterRange.upperBound
        XCTAssertEqual(first, 6)
        XCTAssertEqual(last, draft.count)
        for (start, end) in [(first, last), (last, first)] {
            selection.placeCaret(at: start)
            selection.extend(to: end)
            XCTAssertEqual(selection.anchor, start)
            XCTAssertEqual(selection.caret, end)
            XCTAssertEqual(selection.range, first..<last)
        }
        selection.replaceSelection(with: "桜橋\nPier")
        XCTAssertEqual(selection.text, "Ferry\n桜橋\nPier")
        XCTAssertEqual(selection.range, selection.text.count..<selection.text.count)
    }

    func testExternalDraftAndCaretBoundaries() {
        var selection = TerminalTextSelection("Cafe\u{301}!")
        selection.placeCaret(at: 2)
        selection.extend(to: 4)
        selection.extend(to: -10)
        XCTAssertEqual(selection.anchor, 2)
        XCTAssertEqual(selection.range, 0..<2)
        selection.selectWord(at: 3)
        XCTAssertFalse(selection.synchronize("Cafe\u{301}!"))
        XCTAssertEqual(selection.range, 0..<4)
        XCTAssertTrue(selection.synchronize("Café!"), "Canonically equivalent text has different draft bytes")
        XCTAssertEqual(selection.range, 5..<5)
        selection.deleteBackward()
        XCTAssertEqual(selection.text, "Café")
        selection.selectWord(at: .max)
        XCTAssertEqual(selection.range, 4..<4)
        selection.selectWord(at: -1)
        selection.deleteBackward()
        XCTAssertEqual(selection.range, 0..<0)
        XCTAssertEqual(selection.text, "Café")
        selection.synchronize("")
        selection.deleteBackward()
        XCTAssertEqual(selection.range, 0..<0)
        XCTAssertEqual(selection.text, "")
    }
}
