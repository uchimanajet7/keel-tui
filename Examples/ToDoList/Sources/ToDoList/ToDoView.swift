import KeelTUI

struct ToDoView: View {
    let toDo: ToDo
    let onDelete: () -> Void

    var body: some View {
        HStack {
            Button("[Delete]", action: onDelete)
            Text(toDo.text)
        }
    }
}
