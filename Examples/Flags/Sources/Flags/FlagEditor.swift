import KeelTUI

struct FlagEditor: View {
    @State private var flag = Flag()

    var body: some View {
        GeometryReader { size in
            let short = size.height < 14
            let compact = size.width < (short ? 40 : 62)
            let width = max(1, min(compact ? 40 : 65, size.width.intValue))
            let sideColumns = short ? max(2, min(4, (width - 17) / 10)) : 1
            let columns = compact ? max(1, min(4, (width + 1) / 10)) : sideColumns
            let paletteWidth = compact ? width : max(columns * 10 - 1, ColorPicker.heading(forStripe: max(1, flag.stripes.count)).count)
            let previewWidth = compact ? width : width - 3 - paletteWidth
            let paletteRows = (StripeColor.allCases.count + columns - 1) / columns
            let actionRows = width >= 37 ? 1 : (width >= 24 ? 2 : 3)
            // The side-by-side layout needs the title, preview heading and pager,
            // actions and exit hint, plus three gaps in the full-height layout.
            let fixedRows = compact ? paletteRows + 6 + actionRows : (short ? 5 : 8)
            let height = max(1, min(compact ? 6 : 10, size.height.intValue - fixedRows))
            let preview = FlagView(flag: $flag, width: previewWidth, height: height)
            let picker = palette(columns: columns)
                .frame(width: Extended(paletteWidth), height: Extended(paletteRows + 1))
            VStack(spacing: compact || short ? 0 : 1) {
                Text("Flag editor").bold()
                if compact {
                    preview
                    picker
                } else {
                    HStack(spacing: 3) {
                        preview
                        picker
                    }
                }
                if width >= 37 {
                    HStack { add; editActions }
                } else {
                    add
                    if width >= 24 { HStack { editActions } } else { VStack { editActions } }
                }
                Text("Ctrl+D to quit")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private var add: some View {
        Button("[Add stripe]") { flag.addStripe() }
    }

    @ViewBuilder private var editActions: some View {
        if !flag.stripes.isEmpty {
            Button("[Remove stripe]") { flag.removeSelectedStripe() }
            Button("[Rotate]") {
                flag.orientation = flag.orientation == .horizontal ? .vertical : .horizontal
            }
        }
    }

    private func palette(columns: Int) -> some View {
        VStack {
            if let selected = flag.selectedIndex {
                ColorPicker(selected: selected, columns: columns) { flag.setSelectedColor($0) }
            }
        }
    }
}
