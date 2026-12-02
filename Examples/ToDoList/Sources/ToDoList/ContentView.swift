import KeelTUI

struct ContentView: View {
    var body: some View {
        ToDoList()
            .frame(maxWidth: 64, alignment: .topLeading)
            .padding(.horizontal, 1)
    }
}
