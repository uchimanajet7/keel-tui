import Foundation
import KeelTUI

struct ToDoList: View {
    @State private var toDos = [ToDo(text: "Hello"), ToDo(text: "World")]
    @State private var draft = ""
    @State private var needsText = false
    @State private var removed: (item: ToDo, index: Int)?
    @State private var movement: TerminalScrollMovement?

    var body: some View {
        GeometryReader { size in editor(short: size.height < 11, width: size.width.intValue) }
    }

    private func editor(short: Bool, width: Int) -> some View {
        VStack {
            if !short { Text("Tasks").bold() }
            Text(short && needsText ? "Enter a task" : "New task")
            HStack(alignment: .center) {
                TextField(text: $draft, onSubmit: add).border()
                Button("[Add task]", action: add)
            }
            if !short {
                let prompt = width >= 30 ? "Enter a task before adding it." : "Enter a task"
                Text(needsText ? prompt : "Enter to add")
            }
            if let removed {
                HStack {
                    Button("[Undo]", action: undo)
                    Text("Deleted: \(removed.item.text)")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text("Tasks (\(toDos.count))").bold()
            ScrollView(scrollRequest: $movement) {
                if toDos.isEmpty { Text("No tasks yet.") }
                ForEach(toDos) { item in
                    ToDoView(toDo: item) { delete(item) }
                }
            }
            Text("Ctrl+D to quit")
        }
    }

    private func add() {
        needsText = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !needsText else { return }
        toDos.append(ToDo(text: draft))
        draft = ""
        movement = .end
    }

    private func delete(_ item: ToDo) {
        guard let index = toDos.firstIndex(where: { $0.id == item.id }) else { return }
        removed = (toDos.remove(at: index), index)
        if !toDos.isEmpty {
            let next = min(index, toDos.count - 1)
            movement = .reveal(next ..< next + 1)
        }
    }

    private func undo() {
        guard let removed else { return }
        toDos.insert(removed.item, at: removed.index)
        movement = .reveal(removed.index ..< removed.index + 1)
        self.removed = nil
    }
}
