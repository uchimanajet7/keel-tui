import Foundation

public struct GeometryReader<Content: View>: View, PrimitiveView {
    let content: (Size) -> Content

    public init(@ViewBuilder content: @escaping (Size) -> Content) {
        self.content = content
    }

    static var size: Int? { 1 }

    func buildNode(_ node: Node) {
        let control = GeometryReaderControl(node: node)
        node.addNode(at: 0, Node(view: VStack(content: content(control.geometry))))
        control.addSubview(node.children[0].control(at: 0), at: 0)
        node.control = control
    }

    func updateNode(_ node: Node) {
        node.view = self
        let control = node.control as! GeometryReaderControl
        node.children[0].update(using: VStack(content: content(control.geometry)))
    }

    private class GeometryReaderControl: Control {
        weak var node: Node?
        var geometry = Size(width: 1, height: 1)

        init(node: Node) {
            self.node = node
        }

        override func size(proposedSize: Size) -> Size {
            return proposedSize
        }

        override func layout(size: Size) {
            super.layout(size: size)
            // Resolve the measured branch before it can be painted or receive a click.
            if geometry != size, let node {
                geometry = size
                node.view.updateNode(node)
            }
            children[0].layout(size: size)
        }
    }
}
