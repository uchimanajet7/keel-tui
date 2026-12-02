import Foundation
import KeelTUI

enum StripeColor: String, CaseIterable {
    case black = "Black", white = "White", red = "Red", green = "Green"
    case yellow = "Yellow", blue = "Blue", magenta = "Magenta"

    var color: Color {
        switch self {
        case .black: .black
        case .white: .white
        case .red: .red
        case .green: .green
        case .yellow: .yellow
        case .blue: .blue
        case .magenta: .magenta
        }
    }
}

struct Flag {
    struct Stripe: Identifiable {
        let id = UUID()
        var color: StripeColor
    }

    enum Orientation { case horizontal, vertical }
    var orientation: Orientation = .horizontal
    private(set) var stripes: [Stripe]
    private(set) var selectedID: Stripe.ID?
    var previewAnchor = 0

    init() {
        let first = Stripe(color: .green)
        stripes = [first, Stripe(color: .white)]
        selectedID = first.id
    }

    var selectedIndex: Int? {
        stripes.firstIndex { $0.id == selectedID }
    }

    func visibleRange(capacity: Int) -> Range<Int> {
        guard !stripes.isEmpty else { return 0 ..< 0 }
        let start = min(previewAnchor, stripes.count - 1) / capacity * capacity
        return start ..< min(start + capacity, stripes.count)
    }

    mutating func selectStripe(at index: Int) {
        selectedID = stripes[index].id
        previewAnchor = index
    }

    mutating func addStripe() {
        stripes.append(Stripe(color: .white))
        if stripes.count == 1 { selectStripe(at: 0) }
    }

    mutating func removeSelectedStripe() {
        guard let index = selectedIndex else { return }
        stripes.remove(at: index)
        if stripes.isEmpty {
            selectedID = nil
            previewAnchor = 0
        } else {
            selectStripe(at: min(index, stripes.count - 1))
        }
    }

    mutating func setSelectedColor(_ color: StripeColor) {
        guard let index = selectedIndex else { return }
        stripes[index].color = color
    }
}
