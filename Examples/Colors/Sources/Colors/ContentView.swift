import KeelTUI

struct ContentView: View {
    @State private var offset = 0

    var body: some View {
        GeometryReader { size in
            let spacing = size.height < 12 ? 0 : 1
            VStack(alignment: .center, spacing: Extended(spacing)) {
                Text("ANSI Colors").bold()
                if size.width >= 128 && size.height >= 20 {
                    ColorRow(colorStates: ColorState.normalColors)
                    ColorRow(colorStates: ColorState.brightColors)
                } else {
                    table(width: size.width.intValue, height: size.height.intValue, spacing: spacing)
                }
                VStack(alignment: .center) {
                    if size.width >= 33 {
                        Text("FG = foreground   BG = background")
                    } else {
                        Text("FG = foreground")
                        Text("BG = background")
                    }
                    Text("Ctrl+D to quit")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private func table(width: Int, height: Int, spacing: Int) -> some View {
        let colors = ColorState.normalColors
        let tight = width < 37
        let available = height - (width < 33 ? 5 : 4) - 2 * spacing
        let rows = max(1, min(colors.count, available >= colors.count ? available : available - 2))
        let first = min(offset, colors.count - rows)
        return VStack {
            Text(tight ? "Color  Normal Bright" : "Color    Normal FG/BG   Bright FG/BG").bold()
            ForEach(first ..< first + rows, id: \.self) { index in
                HStack(spacing: tight ? 0 : 1) {
                    Text(colors[index].name).frame(width: tight ? 7 : 8)
                    codes(colors[index], tight: tight, width: tight ? 6 : 14)
                    codes(ColorState.brightColors[index], tight: tight, width: tight ? 7 : 14)
                }
            }
            if rows < colors.count {
                HStack {
                    if first > 0 { Button(width < 24 ? "[Prev]" : "[Previous]") { offset = max(0, first - rows) } }
                    Text("\(first + 1)-\(first + rows)/\(colors.count)")
                    if first + rows < colors.count {
                        Button("[Next]") { offset = min(colors.count - rows, first + rows) }
                    }
                }
                Text(tight ? "Arrows + Enter" : "Left/Right to choose, Enter to page")
            }
        }
    }

    private func codes(_ color: ColorState, tight: Bool, width: Int) -> some View {
        HStack(spacing: tight ? 0 : 1) {
            color.color.frame(width: tight ? 1 : 2, height: 1)
            Text(tight ? "\(color.fgCode)/\(color.bgCode)" : "\(color.fgCode) / \(color.bgCode)")
        }
        .frame(width: Extended(width))
    }
}
