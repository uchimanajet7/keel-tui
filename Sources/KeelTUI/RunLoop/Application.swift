import Foundation
#if os(macOS)
import AppKit
#endif

@MainActor
public class Application {
    private let node: Node
    private let window = Window()
    private let control: Control
    private let renderer: Renderer
    private let lifecycle = TerminalLifecycle()
    private let runLoopType: RunLoopType
    private let mouseMode: TerminalMouseMode
    private var decoder = TerminalInputDecoder()
    private var interaction: TerminalPointerInteraction<ControlPointerTarget>
    private var pointerLayout = ControlPointerLayout()
    private var invalidatedNodes: [Node] = []
    private var updateScheduled = false
    private var hasDisplayed = false
    private var inputSource: DispatchSourceRead?
    private var signals: [DispatchSourceSignal] = []

    public convenience init<I: View>(rootView: I, runLoopType: RunLoopType = .dispatch) {
        self.init(rootView: rootView, runLoopType: runLoopType, mouseMode: .disabled)
    }

    public convenience init<I: View>(rootView: I, runLoopType: RunLoopType = .dispatch, mouseMode: TerminalMouseMode) {
        self.init(rootView: rootView, runLoopType: runLoopType, mouseMode: mouseMode,
                  write: { FileHandle.standardOutput.write(Data($0.utf8)) })
    }

    init<I: View>(rootView: I, runLoopType: RunLoopType, mouseMode: TerminalMouseMode,
                  interaction: TerminalPointerInteraction<ControlPointerTarget> = .init(),
                  write: @escaping (String) -> Void) {
        self.runLoopType = runLoopType
        self.mouseMode = mouseMode
        self.interaction = interaction
        node = Node(view: VStack(content: rootView).view)
        node.build()
        control = node.control!
        window.addControl(control)
        renderer = Renderer(layer: window.layer, write: write)
        window.layer.renderer = renderer
        node.application = self
        renderer.application = self
        window.focus(control.firstSelectableElement)
    }

    public enum RunLoopType {
        case dispatch
        #if os(macOS)
        /// Run an NSApplication alongside the terminal application.
        case cocoa
        #endif
    }

    public func start() {
        guard let size = terminalSize() else { return }
        // Install interruption handling before changing any terminal attributes.
        let signalNumbers = [SIGINT, SIGTERM, SIGHUP, SIGWINCH]
        for number in signalNumbers {
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [self] in
                if number == SIGWINCH {
                    if let size = terminalSize() { display(size: size) }
                } else { stop() }
            }
            signals.append(source)
            source.resume()
        }
        let previousSignals = signalNumbers.map { ($0, signal($0, SIG_IGN)) }
        defer {
            inputSource?.cancel()
            for source in signals { source.cancel() }
            signals.removeAll()
            lifecycle.restore()
            for (number, previous) in previousSignals { signal(number, previous) }
        }
        guard lifecycle.enter(mouseMode: mouseMode) else { return }
        display(size: size)
        let source = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        source.setEventHandler { [self] in
            let data = FileHandle.standardInput.availableData
            if data.isEmpty { stop() }
            receive(data, terminalSize: terminalSize())
        }
        inputSource = source
        source.resume()

        switch runLoopType {
        case .dispatch: dispatchMain()
        #if os(macOS)
        case .cocoa:
            let observer = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.lifecycle.restore() } }
            defer { NotificationCenter.default.removeObserver(observer) }
            NSApplication.shared.setActivationPolicy(.accessory)
            NSApplication.shared.run()
        #endif
        }
    }

    private func terminalSize() -> Size? {
        TerminalSize.read().map { Size(width: Extended($0.width), height: Extended($0.height)) }
    }

    func display(size: Size) {
        interaction.captured?.control.cancelPointer()
        interaction.cancel()
        window.layer.frame.size = size
        renderer.setCache()
        hasDisplayed = true
        window.layer.invalidate()
        update()
    }

    func receive(_ data: Data, terminalSize: Size? = nil, receivedAt time: ContinuousClock.Instant = .now) {
        // The read source and SIGWINCH can become ready on the same run-loop turn.
        let resized = terminalSize.map { $0 != window.layer.frame.size } ?? false
        if resized, let terminalSize { display(size: terminalSize) }
        if updateScheduled { update() }
        for event in decoder.parse(data: data) {
            switch event {
            case .key(let key):
                interaction.interruptClicks()
                handle(key)
            case .paste(let text):
                interaction.interruptClicks()
                window.firstResponder?.handlePaste(text)
            case .pointer(let event): if !resized { handle(event, receivedAt: time) }
            }
            // A single read may contain another click after an action changed the tree.
            if updateScheduled { update() }
        }
    }

    private func handle(_ event: TerminalPointerEvent, receivedAt time: ContinuousClock.Instant) {
        guard mouseMode != .disabled else { return }
        if case .press(.primary) = event.kind { interaction.captured?.control.cancelPointer() }
        guard let result = interaction.handle(event, receivedAt: time) else { return }
        let target = result.gesture.target
        if case .release(_, inside: true) = result.gesture, target.control.selectable {
            window.focus(target.control)
            // Acquiring focus can run a hover callback that changes or removes the button.
            if updateScheduled { update() }
            // Release already matched the painted cell. A focus callback may move the
            // same target; only its continued availability matters at this point.
            guard interaction.map.allowsCapture(target, in: nil) else { return }
        }
        if let origin = pointerLayout.origins[ObjectIdentifier(target.control)] {
            target.control.handlePointer(result.gesture, clickCount: result.clickCount, at: event.position, origin: origin)
        }
    }

    private func handle(_ key: TerminalKey) {
        let focus = window.firstResponder
        switch key {
        case .arrowDown: window.focus(focus?.selectableElement(below: 0))
        case .arrowUp: window.focus(focus?.selectableElement(above: 0))
        case .arrowLeft: window.focus(focus?.selectableElement(leftOf: 0))
        case .arrowRight: window.focus(focus?.selectableElement(rightOf: 0))
        case .character(let character): focus?.handleEvent(character)
        case .enter: focus?.handleEvent("\n")
        case .tab: focus?.handleEvent("\t")
        case .backspace: focus?.handleEvent(ASCII.DEL)
        case .ctrlC, .ctrlD: stop()
        default: break
        }
    }

    func invalidateNode(_ node: Node) {
        invalidatedNodes.append(node)
        scheduleUpdate()
    }

    func scheduleUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            if let self, self.updateScheduled { self.update() }
        }
    }

    private func update() {
        let pending = invalidatedNodes
        invalidatedNodes.removeAll()
        for node in pending where node.root === self.node { node.update(using: node.view) }
        if hasDisplayed {
            control.layout(size: window.layer.frame.size)
            renderer.update()
            if mouseMode != .disabled {
                let size = window.layer.frame.size
                var layout = ControlPointerLayout(clippedGlyphCells: renderer.clippedGlyphCells)
                layout.collect(control, parent: TerminalPoint(column: 0, line: 0),
                               clip: TerminalFrame(column: 0, line: 0, width: size.width.intValue, height: size.height.intValue))
                let previous = interaction.captured
                interaction.update(layout.map)
                if interaction.captured == nil { previous?.control.cancelPointer() }
                pointerLayout = layout
            }
        }
        updateScheduled = false
        if !invalidatedNodes.isEmpty { scheduleUpdate() }
    }

    private func stop() -> Never {
        interaction.captured?.control.cancelPointer()
        interaction.cancel()
        lifecycle.restore()
        exit(0)
    }
}
