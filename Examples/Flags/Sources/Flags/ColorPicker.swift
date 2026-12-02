import KeelTUI

struct ColorPicker: View {
    let selected: Int
    let columns: Int
    let pick: (StripeColor) -> Void

    static func heading(forStripe number: Int) -> String {
        "Color for stripe \(number)"
    }

    var body: some View {
        VStack {
            Text(Self.heading(forStripe: selected + 1)).bold()
            let colors = StripeColor.allCases
            ForEach(0 ..< (colors.count + columns - 1) / columns, id: \.self) { row in
                let start = row * columns
                HStack { buttons(Array(colors[start ..< min(start + columns, colors.count)])) }
            }
        }
    }

    private func buttons(_ colors: [StripeColor]) -> some View {
        ForEach(colors, id: \.self) { color in
            let name = color.rawValue
            Button("[\(name)\(String(repeating: " ", count: 7 - name.count))]") { pick(color) }
        }
    }
}
