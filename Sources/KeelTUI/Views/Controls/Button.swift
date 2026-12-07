import Foundation

private struct ButtonClickIdentity: Hashable {
    let id: AnyHashable
    let owner: AnyHashable
}

/// How a button marks keyboard focus within its visible label.
public enum ButtonFocusStyle {
    /// Reverse the terminal's foreground and background for the focused label.
    case inverted
    /// Underline the label while retaining its original colors.
    case underline
}

public struct Button<Label: View>: View, PrimitiveView {
    let label: VStack<Label>
    let focusStyle: ButtonFocusStyle
    let hover: () -> Void
    let action: () -> Void
    private var doubleClick: (identity: ButtonClickIdentity, perform: () -> Void)?

    public init(action: @escaping () -> Void, hover: @escaping () -> Void = {}, @ViewBuilder label: () -> Label) {
        self.init(focusStyle: .inverted, action: action, hover: hover, label: label)
    }

    public init(focusStyle: ButtonFocusStyle, action: @escaping () -> Void, hover: @escaping () -> Void = {},
                @ViewBuilder label: () -> Label) {
        self.focusStyle = focusStyle
        self.label = VStack(content: label())
        self.action = action
        self.hover = hover
    }

    public init(_ text: String, hover: @escaping () -> Void = {}, action: @escaping () -> Void) where Label == Text {
        self.focusStyle = .inverted
        self.label = VStack(content: Text(text))
        self.action = action
        self.hover = hover
    }

    /// Run the ordinary action on the first click and this action on the second.
    /// Supply a stable record ID and input owner across redraws. Later clicks in the same series do nothing.
    public func onDoubleClick(id: some Hashable, in owner: some Hashable, perform: @escaping () -> Void) -> Self {
        var button = self
        button.doubleClick = (ButtonClickIdentity(id: AnyHashable(id), owner: AnyHashable(owner)), perform)
        return button
    }

    static var size: Int? { 1 }

    func buildNode(_ node: Node) {
        node.addNode(at: 0, Node(view: label.view))
        let control = ButtonControl(action: action, hover: hover)
        control.doubleClick = doubleClick
        control.label = node.children[0].control(at: 0)
        control.addSubview(control.label, at: 0)
        control.buttonLayer?.focusStyle = focusStyle
        node.control = control
    }

    func updateNode(_ node: Node) {
        node.view = self
        let control = node.control as! ButtonControl
        control.buttonLayer?.focusStyle = focusStyle
        control.action = action
        control.doubleClick = doubleClick
        control.hover = hover
        node.children[0].update(using: label.view)
    }

    private class ButtonControl: Control {
        var action: () -> Void
        var hover: () -> Void
        var doubleClick: (identity: ButtonClickIdentity, perform: () -> Void)?
        var label: Control!
        weak var buttonLayer: ButtonLayer?

        init(action: @escaping () -> Void, hover: @escaping () -> Void) {
            self.action = action
            self.hover = hover
        }

        override func size(proposedSize: Size) -> Size {
            return label.size(proposedSize: proposedSize)
        }

        override func layout(size: Size) {
            super.layout(size: size)
            self.label.layout(size: size)
        }

        override func handleEvent(_ char: Character) {
            if char == "\n" || char == " " {
                action()
            }
        }

        override func addPointerRegions(to layout: inout ControlPointerLayout, frame: TerminalFrame, clip: TerminalFrame) {
            layout.addButton(ControlPointerTarget(control: self, identity: doubleClick?.identity), in: clip)
        }

        override func handlePointer(_ gesture: TerminalPointerGesture<ControlPointerTarget>, clickCount: Int?,
                                    at point: TerminalPoint, origin: TerminalPoint) {
            guard case .release(_, inside: true) = gesture else { return }
            guard let doubleClick else {
                action()
                return
            }
            switch clickCount {
            case 1: action()
            case 2: doubleClick.perform()
            default: break
            }
        }

        override var selectable: Bool { true }

        override func becomeFirstResponder() {
            super.becomeFirstResponder()
            buttonLayer?.highlighted = true
            hover()
            layer.invalidate()
        }

        override func resignFirstResponder() {
            super.resignFirstResponder()
            buttonLayer?.highlighted = false
            layer.invalidate()
        }

        override func makeLayer() -> Layer {
            let layer = ButtonLayer()
            self.buttonLayer = layer
            return layer
        }
    }

    private class ButtonLayer: Layer {
        var focusStyle: ButtonFocusStyle = .inverted {
            didSet { if oldValue != focusStyle { invalidate() } }
        }
        var highlighted = false

        override func paintedCell(at position: Position) -> PaintedCell? {
            var painted = super.paintedCell(at: position)
            if highlighted {
                switch focusStyle {
                case .inverted: painted?.cell.attributes.inverted.toggle()
                case .underline:
                    if painted?.cell.char != " " { painted?.cell.attributes.underline = true }
                }
            }
            return painted
        }
    }
}
