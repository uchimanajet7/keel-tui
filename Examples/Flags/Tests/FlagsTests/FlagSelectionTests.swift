import XCTest
@testable import Flags

final class FlagSelectionTests: XCTestCase {
    func testAddKeepsTheSelectedStripeAsThePaletteTarget() {
        var flag = Flag()
        flag.selectStripe(at: 1)
        let selected = flag.stripes[1].id

        flag.addStripe()
        XCTAssertEqual(flag.selectedID, selected)
        XCTAssertEqual(flag.selectedIndex, 1)
        XCTAssertNotEqual(flag.stripes[2].id, selected)

        flag.setSelectedColor(.red)
        XCTAssertEqual(flag.stripes.map(\.color), [.green, .red, .white])
    }

    func testBrowsingAnotherPageKeepsTheTargetUntilAStripeIsChosen() {
        var flag = Flag()
        flag.selectStripe(at: 1)
        let selected = flag.stripes[1].id
        for _ in 0 ..< 4 { flag.addStripe() }

        XCTAssertEqual(flag.visibleRange(capacity: 2), 0 ..< 2)
        flag.previewAnchor = 2
        XCTAssertEqual(flag.visibleRange(capacity: 2), 2 ..< 4)
        XCTAssertEqual(flag.selectedID, selected)
        flag.setSelectedColor(.blue)
        XCTAssertEqual(flag.stripes.filter { $0.color == .blue }.map(\.id), [selected])

        flag.selectStripe(at: 3)
        XCTAssertEqual(flag.selectedID, flag.stripes[3].id)
        XCTAssertEqual(flag.visibleRange(capacity: 3), 3 ..< 6)
    }

    func testRemovingTheSelectedStripeSelectsItsNextNeighborThenItsPreviousNeighbor() {
        var flag = Flag()
        flag.addStripe()
        let ids = flag.stripes.map(\.id)
        flag.selectStripe(at: 1)

        flag.removeSelectedStripe()
        XCTAssertEqual(flag.stripes.map(\.id), [ids[0], ids[2]])
        XCTAssertEqual(flag.selectedID, ids[2])
        flag.setSelectedColor(.yellow)
        XCTAssertEqual(flag.stripes.map(\.color), [.green, .yellow])

        flag.removeSelectedStripe()
        XCTAssertEqual(flag.selectedID, ids[0])
        XCTAssertEqual(flag.selectedIndex, 0)
    }

    func testRemovingTheOnlyStripeClearsTheTargetAndAddingTheFirstRestoresOne() {
        var flag = Flag()
        flag.removeSelectedStripe()
        flag.removeSelectedStripe()
        XCTAssertTrue(flag.stripes.isEmpty)
        XCTAssertNil(flag.selectedID)
        XCTAssertEqual(flag.visibleRange(capacity: 2), 0 ..< 0)
        flag.setSelectedColor(.red)
        flag.removeSelectedStripe()

        flag.addStripe()
        XCTAssertEqual(flag.stripes.map(\.color), [.white])
        XCTAssertEqual(flag.selectedID, flag.stripes[0].id)
    }
}
