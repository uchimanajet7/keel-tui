import KeelTUI
import XCTest

final class TerminalClickTests: XCTestCase {
    // A custom list loop. Redrawing a selected stop installs a fresh hit map.
    private struct ListInput {
        let start = ContinuousClock.now
        var pointer = TerminalPointerInteraction<String>(clickInterval: .milliseconds(400))
        var selections: [String] = []
        var opened: [String] = []

        mutating func draw(_ stop: String = "Pier", owner: String = "stops", width: Int = 20,
                           enabled: Bool = true, covered: Bool = false) {
            let frame = TerminalFrame(column: 0, line: 0, width: 12, height: 3)
            var map = TerminalHitMap<String>(exclusiveScope: owner)
            map.add(stop, in: frame, input: .both, isEnabled: enabled, scope: owner)
            if covered { map.block(frame, scope: owner) }
            pointer.update(map, terminalSize: .init(width: width, height: 5))
        }

        @discardableResult
        mutating func report(_ kind: TerminalPointerEvent.Kind, _ x: Int = 4, _ y: Int = 1,
                             _ modifiers: TerminalMouseModifiers = [], ms: Int = 0) -> Int? {
            let event = TerminalPointerEvent(kind, at: .init(column: x, line: y), modifiers: modifiers)
            guard let result = pointer.handle(event, receivedAt: start + .milliseconds(ms)),
                  case .release(let stop, inside: true) = result.gesture else { return nil }
            switch result.clickCount {
            case 1: selections.append(stop)
            case 2: opened.append(stop)
            default: break
            }
            return result.clickCount
        }

        @discardableResult
        mutating func click(_ x: Int = 4, _ y: Int = 1, _ modifiers: TerminalMouseModifiers = [], ms: Int = 0) -> Int? {
            report(.press(.primary), x, y, modifiers, ms: ms)
            return report(.release(.primary), x, y, modifiers, ms: ms)
        }
    }

    func testReleaseTimingJitterRedrawAndTripleClick() {
        var list = ListInput()
        list.draw()
        list.report(.press(.primary), 3, 0, ms: 0)
        XCTAssertEqual(list.report(.release(.primary), 4, 1, ms: 200), 1)
        XCTAssertEqual(list.selections, ["Pier"])
        list.draw()
        XCTAssertEqual(list.click(5, 2, ms: 600), 2, "Inclusive release-to-release interval and one-cell jitter")
        XCTAssertEqual(list.click(5, 2, ms: 600), 3, "A batch may share a receipt time")
        XCTAssertEqual(list.opened, ["Pier"])
        XCTAssertEqual(list.selections, ["Pier"])
        XCTAssertEqual(list.click(5, 2, ms: 1001), 1)
        XCTAssertEqual(list.click(7, 2, ms: 1010), 1)
        XCTAssertEqual(list.click(7, 0, ms: 1020), 1)
        XCTAssertEqual(list.click(7, 0, ms: 1010), 1, "A backwards timestamp starts a fresh series")
        XCTAssertEqual(list.opened, ["Pier"])
    }

    func testInterruptedPressesAndInputNeverActivate() {
        let interruptions: [(String, (inout ListInput) -> Void)] = [
            ("miss", { $0.report(.press(.primary), 15) }),
            ("outside release", { $0.report(.press(.primary)); $0.report(.release(.primary), 15) }),
            ("travel without motion report", { $0.report(.press(.primary)); $0.report(.release(.primary), 9) }),
            ("drag back inside", { $0.report(.press(.primary)); $0.report(.move(.primary), 7); $0.report(.release(.primary)) }),
            ("stationary drag report", { $0.report(.press(.primary)); $0.report(.move(.primary)); $0.report(.release(.primary)) }),
            ("overlapping presses", { $0.report(.press(.primary)) }),
            ("middle button", { $0.report(.press(.middle)); $0.report(.release(.middle)) }),
            ("secondary button mid-press", {
                $0.report(.press(.primary)); $0.report(.press(.secondary)); $0.report(.release(.primary))
            }),
            ("modifiers change during press", { $0.report(.press(.primary)); $0.report(.release(.primary), 4, 1, .shift) }),
            ("unmapped wheel", { $0.report(.wheel(.left), 15) }),
            ("key or paste during capture", {
                $0.report(.press(.primary)); $0.pointer.interruptClicks(); $0.report(.release(.primary))
            }),
            ("reporting disabled", { $0.pointer.cancel() }),
        ]
        for (reason, interrupt) in interruptions {
            var list = ListInput()
            list.draw()
            XCTAssertEqual(list.click(), 1)
            interrupt(&list)
            XCTAssertEqual(list.click(ms: 100), 1, reason)
            XCTAssertTrue(list.opened.isEmpty, reason)
        }
        var list = ListInput()
        list.draw()
        XCTAssertEqual(list.click(), 1)
        XCTAssertEqual(list.click(4, 1, .shift, ms: 100), 1)
        XCTAssertEqual(list.click(4, 1, .shift, ms: 200), 2)
    }

    func testTargetAndOwnerLifetimeAcrossPaints() {
        let redraws: [(String, (inout ListInput) -> Void)] = [
            ("same cell, different stop", { $0.draw("Ferry") }),
            ("removed and restored", { $0.pointer.update(.init()); $0.draw() }),
            ("disabled and restored", { $0.draw(enabled: false); $0.draw() }),
            ("fully covered and restored", { $0.draw(covered: true); $0.draw() }),
            ("resize and return", { $0.draw(width: 21); $0.draw() }),
            ("modal and return", { $0.draw(owner: "help"); $0.draw() }),
        ]
        for (reason, redraw) in redraws {
            var list = ListInput()
            list.draw()
            list.click()
            redraw(&list)
            XCTAssertEqual(list.click(ms: 10), 1, reason)
            XCTAssertTrue(list.opened.isEmpty, reason)
        }
    }

    func testOpeningDetailsStartsANewSeriesInThatScreen() {
        var list = ListInput()
        list.draw()
        XCTAssertEqual(list.click(), 1)
        XCTAssertEqual(list.click(ms: 10), 2)
        list.draw(owner: "details")
        XCTAssertEqual(list.click(ms: 20), 1)
        XCTAssertEqual(list.opened, ["Pier"])

        // Two nonexclusive panes can also show the same record in adjacent cells.
        var map = TerminalHitMap<String>()
        map.add("Pier", in: .init(column: 4, line: 1, width: 1, height: 1), scope: "left")
        map.add("Pier", in: .init(column: 5, line: 1, width: 1, height: 1), scope: "right")
        list.pointer.update(map)
        XCTAssertEqual(list.click(4, 1, ms: 30), 1)
        XCTAssertEqual(list.click(5, 1, ms: 40), 1)
        XCTAssertEqual(list.opened, ["Pier"])
    }
}
