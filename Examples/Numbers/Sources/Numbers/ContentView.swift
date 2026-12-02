import KeelTUI

struct ContentView: View {
    @State private var count = 1
    @State private var movement: TerminalScrollMovement?

    var body: some View {
        GeometryReader { size in
            VStack(spacing: size.height < 10 ? 0 : 1) {
                Text("Numbers").bold()
                if size.width >= 40 { HStack { actions(narrow: false) } }
                else { VStack { actions(narrow: size.width < 27) } }
                ScrollView(scrollRequest: $movement) {
                    ForEach(1 ... count, id: \.self) { Text("Number \($0)") }
                }
                .border()
                Text("Ctrl+D to quit")
            }
            .padding(.horizontal, size.width >= 22 ? 1 : 0)
        }
    }

    @ViewBuilder private func actions(narrow: Bool) -> some View {
        Button("[Add number]") { changeCount(by: 1) }
        if count > 1 {
            Button("[Remove last number]") { changeCount(by: -1) }
        } else if narrow {
            VStack {
                Text("Remove last").italic()
                Text("(unavailable)").italic()
            }
        } else {
            Text("Remove last (unavailable)").italic()
        }
    }

    private func changeCount(by delta: Int) {
        count += delta
        movement = .end
    }
}
