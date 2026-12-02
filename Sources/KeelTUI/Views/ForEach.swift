import Foundation

public struct ForEach<Data, ID, Content>: View, PrimitiveView where Data : RandomAccessCollection, ID : Hashable, Content : View {
    public var data: Data
    public var content: (Data.Element) -> Content
    private var id: KeyPath<Data.Element, ID>
    // Keep the IDs used to build this tree even if its elements are mutable references.
    private var renderedIDs: [ID] = []

    public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) where Data.Element: Identifiable, ID == Data.Element.ID {
        self.data = data
        self.content = content
        id = \.id
    }

    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.data = data
        self.id = id
        self.content = content

    }

    static var size: Int? { nil }

    @discardableResult
    private func install(in node: Node) -> [ID] {
        var rendered = self
        rendered.renderedIDs = data.map { $0[keyPath: id] }
        node.view = rendered
        return rendered.renderedIDs
    }

    func buildNode(_ node: Node) {
        install(in: node)
        for (index, element) in data.enumerated() {
            node.addNode(at: index, Node(view: content(element).view))
        }
    }

    func updateNode(_ node: Node) {
        let oldIDs = (node.view as! Self).renderedIDs
        let newIDs = install(in: node)
        if oldIDs == newIDs {
            for (child, element) in zip(node.children, data) { child.update(using: content(element).view) }
            return
        }
        var previous: [ID: [Node]] = [:]
        for (key, child) in zip(oldIDs, node.children).reversed() {
            previous[key, default: []].append(child)
        }
        let retained = newIDs.map { previous[$0]?.popLast() }
        for child in previous.values.flatMap({ $0 }).sorted(by: { $0.index > $1.index }) {
            node.removeNode(at: child.index)
        }
        for (index, element) in data.enumerated() {
            if let child = retained[index] {
                node.moveNode(child, to: index)
                child.update(using: content(element).view)
            } else {
                node.addNode(at: index, Node(view: content(element).view))
            }
        }
    }
}
