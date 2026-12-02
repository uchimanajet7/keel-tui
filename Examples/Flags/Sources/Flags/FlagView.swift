import KeelTUI

struct FlagView: View {
    @Binding var flag: Flag
    let width: Int
    let height: Int

    var body: some View {
        let horizontal = flag.orientation == .horizontal
        let capacity = horizontal ? max(1, height / 2) : max(1, width / 15)
        let range = flag.visibleRange(capacity: capacity)
        let visible = range.map { (offset: $0, element: flag.stripes[$0]) }
        return VStack {
            Text("Select a stripe").bold()
            if visible.isEmpty {
                Text("No stripes. Choose Add stripe.")
            } else if horizontal {
                VStack(spacing: 0) {
                    ForEach(visible, id: \.element.id) { index, stripe in
                        let rows = share(of: height, at: index - range.lowerBound, count: visible.count)
                        band(index, stripe, width: width, height: rows)
                    }
                }
            } else {
                HStack(spacing: 1) {
                    ForEach(visible, id: \.element.id) { index, stripe in
                        let columns = share(of: width - (visible.count - 1), at: index - range.lowerBound, count: visible.count)
                        band(index, stripe, width: columns, height: height)
                    }
                }
            }
            if flag.stripes.count > capacity {
                HStack {
                    if range.lowerBound > 0 {
                        Button("[Prev]") { flag.previewAnchor = range.lowerBound - 1 }
                    }
                    Text("\(range.lowerBound + 1)-\(range.upperBound) of \(flag.stripes.count)")
                    if range.upperBound < flag.stripes.count {
                        Button("[Next]") { flag.previewAnchor = range.upperBound }
                    }
                }
            }
        }
        .frame(width: Extended(width), height: Extended(height + 2))
    }

    private func share(of cells: Int, at offset: Int, count: Int) -> Int {
        cells / count + (offset < cells % count ? 1 : 0)
    }

    private func band(_ index: Int, _ stripe: Flag.Stripe, width: Int, height: Int) -> some View {
        Button(focusStyle: .underline, action: { flag.selectStripe(at: index) }) {
            VStack(spacing: 0) {
                Text("\(stripe.id == flag.selectedID ? "(*)" : "( )") \(index + 1) \(stripe.color.rawValue)")
                    .frame(width: Extended(width))
                stripe.color.color.frame(width: Extended(width), height: Extended(height - 1))
            }
        }
    }
}
