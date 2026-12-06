import AppKit

/// A display region in paint order. An ID identifies the same logical target across redraws.
public struct TerminalHitMap<ID: Hashable> {
    public enum Input { case primary, wheel, both }

    private struct Region {
        let id: ID?
        let frame: TerminalFrame
        let input: Input
        let enabled: Bool
        let scope: ID?
    }

    private var regions: [Region] = []
    public let exclusiveScope: ID?

    /// With an exclusive scope, even empty space outside that scope blocks background input.
    public init(exclusiveScope: ID? = nil) {
        self.exclusiveScope = exclusiveScope
    }

    public mutating func add(_ id: ID, in frame: TerminalFrame, clippedTo clip: TerminalFrame? = nil,
                             input: Input = .primary, isEnabled: Bool = true, scope: ID? = nil) {
        let visible = clip.map { frame.intersection($0) } ?? frame
        guard !visible.isEmpty, exclusiveScope == nil || exclusiveScope == scope else { return }
        regions.append(Region(id: id, frame: visible, input: input, enabled: isEnabled, scope: scope))
    }

    /// Mask earlier regions beneath a painted surface or intentionally inactive gutter.
    public mutating func block(_ frame: TerminalFrame, input: Input = .both, scope: ID? = nil) {
        guard !frame.isEmpty, exclusiveScope == nil || exclusiveScope == scope else { return }
        regions.append(Region(id: nil, frame: frame, input: input, enabled: false, scope: scope))
    }

    public func target(at point: TerminalPoint, for input: Input = .primary) -> ID? {
        let hit = region(at: point, for: input)
        return hit?.enabled == true ? hit?.id : nil
    }

    private func region(at point: TerminalPoint, for input: Input) -> Region? {
        regions.last { ($0.input == .both || $0.input == input) && $0.frame.contains(point) }
    }

    fileprivate func scope(at point: TerminalPoint) -> ID? { region(at: point, for: .primary)?.scope }

    func allowsCapture(_ id: ID, in scope: ID?) -> Bool {
        for index in regions.indices.reversed() {
            let candidate = regions[index]
            guard candidate.id == id, candidate.scope == scope, candidate.enabled, candidate.input != .wheel else { continue }
            var visible = [candidate.frame]
            for cover in regions[(index + 1)...] where cover.input != .wheel && cover.frame.intersects(candidate.frame) {
                visible = visible.flatMap { $0.excluding(cover.frame) }
                if visible.isEmpty { break }
            }
            if !visible.isEmpty { return true }
        }
        return false
    }
}

public enum TerminalPointerGesture<ID: Hashable>: Equatable {
    case press(ID)
    case drag(ID)
    /// True only when released on the same enabled target that received the press.
    case release(ID, inside: Bool)
    case wheel(ID, TerminalWheelDirection)
}

/// Retain one interaction per input stream and replace its map after each drawing.
public struct TerminalPointerInteraction<ID: Hashable> {
    private struct Click {
        let id: ID
        let scope: ID?
        let release: TerminalPointerEvent
        let time: ContinuousClock.Instant
        let count: Int
    }

    public private(set) var map = TerminalHitMap<ID>()
    public private(set) var captured: ID?
    private var capturedScope: ID?
    private var terminalSize: TerminalSize?
    private let clickInterval: Duration
    private var clickPress: TerminalPointerEvent?
    private var lastClick: Click?

    /// Use the macOS double-click interval, or 500 ms when the setting is unavailable.
    public init() {
        let interval = NSEvent.doubleClickInterval
        self.init(clickInterval: interval > 0 && interval.isFinite ? .seconds(interval) : .milliseconds(500))
    }

    /// Set the maximum inclusive interval between consecutive releases.
    public init(clickInterval: Duration) {
        self.clickInterval = max(.zero, clickInterval)
    }

    /// Install a painted map and cancel an old press if the physical terminal changed size.
    /// Pass the full terminal dimensions, including when the canvas occupies only part of it.
    public mutating func update(_ map: TerminalHitMap<ID>, terminalSize: TerminalSize) {
        if let previous = self.terminalSize, previous != terminalSize { cancel() }
        self.terminalSize = terminalSize
        update(map)
    }

    public mutating func update(_ map: TerminalHitMap<ID>) {
        if self.map.exclusiveScope != map.exclusiveScope || captured.map({ !map.allowsCapture($0, in: capturedScope) }) == true {
            cancel()
        } else if let lastClick, !map.allowsCapture(lastClick.id, in: lastClick.scope) {
            interruptClicks()
        }
        self.map = map
    }

    /// End capture when closing or replacing a screen, resizing, or disabling reporting.
    public mutating func cancel() {
        captured = nil
        capturedScope = nil
        interruptClicks()
    }

    /// Discard the click series on a key or paste. An active control still receives its drag and release.
    public mutating func interruptClicks() {
        clickPress = nil
        lastClick = nil
    }

    /// Route a capture gesture. Use the timestamped overload for every report when counting clicks.
    public mutating func handle(_ event: TerminalPointerEvent) -> TerminalPointerGesture<ID>? {
        interruptClicks()
        return capture(event)
    }

    /// Route a report and count qualifying primary releases for the same target and scope.
    /// Supply the monotonic receipt time of its input batch. Only a completed click has a count.
    public mutating func handle(_ event: TerminalPointerEvent, receivedAt time: ContinuousClock.Instant)
        -> (gesture: TerminalPointerGesture<ID>, clickCount: Int?)? {
        let replacingPress = captured != nil
        let gesture = capture(event)
        var count: Int?
        switch (event.kind, gesture) {
        case (.press(.primary), .press(let id)):
            if replacingPress || lastClick?.id != id || lastClick?.scope != capturedScope ||
                lastClick?.release.modifiers != event.modifiers {
                interruptClicks()
            }
            clickPress = event
        case (.release(.primary), .release(let id, inside: true)):
            guard let press = clickPress, press.modifiers == event.modifiers,
                  event.position.isWithinOneCell(of: press.position) else {
                interruptClicks()
                return (.release(id, inside: true), nil)
            }
            var next = 1
            if let lastClick, time >= lastClick.time, time - lastClick.time <= clickInterval,
               event.position.isWithinOneCell(of: lastClick.release.position) {
                next = lastClick.count + 1
            }
            lastClick = Click(id: id, scope: map.scope(at: event.position), release: event, time: time, count: next)
            clickPress = nil
            count = next
        case (.move(nil), _):
            if let modifiers = clickPress?.modifiers ?? lastClick?.release.modifiers, modifiers != event.modifiers {
                interruptClicks()
            }
        default:
            interruptClicks()
        }
        return gesture.map { ($0, count) }
    }

    private mutating func capture(_ event: TerminalPointerEvent) -> TerminalPointerGesture<ID>? {
        switch event.kind {
        case .press(.primary):
            captured = map.target(at: event.position)
            capturedScope = map.scope(at: event.position)
            return captured.map { .press($0) }
        case .move(.primary):
            return captured.map { .drag($0) }
        case .release(.primary):
            defer {
                captured = nil
                capturedScope = nil
            }
            let sameScope = capturedScope == map.scope(at: event.position)
            return captured.map { .release($0, inside: sameScope && map.target(at: event.position) == $0) }
        case .wheel(let direction):
            return map.target(at: event.position, for: .wheel).map { .wheel($0, direction) }
        default:
            return nil
        }
    }
}

private extension TerminalPoint {
    func isWithinOneCell(of other: Self) -> Bool {
        let delta = relative(to: other)
        return (-1...1).contains(delta.column) && (-1...1).contains(delta.line)
    }
}

public extension TerminalFrame {
    func contains(_ point: TerminalPoint) -> Bool { contains(column: point.column, line: point.line) }

    func intersection(_ other: TerminalFrame) -> TerminalFrame {
        let x = max(column, other.column), y = max(line, other.line)
        guard intersects(other) else { return TerminalFrame(column: x, line: y, width: 0, height: 0) }
        return TerminalFrame(column: x, line: y, width: min(maxColumn, other.maxColumn) - x + 1,
                             height: min(maxLine, other.maxLine) - y + 1)
    }
}

private extension TerminalFrame {
    /// Remaining rectangles after a later primary-input surface covers part of this one.
    func excluding(_ cover: Self) -> [Self] {
        let overlap = intersection(cover)
        guard !overlap.isEmpty else { return [self] }
        var pieces: [Self] = []
        if line < overlap.line {
            pieces.append(Self(column: column, line: line, width: width, height: overlap.line - line))
        }
        if overlap.maxLine < maxLine {
            pieces.append(Self(column: column, line: overlap.maxLine + 1, width: width, height: maxLine - overlap.maxLine))
        }
        if column < overlap.column {
            pieces.append(Self(column: column, line: overlap.line, width: overlap.column - column, height: overlap.height))
        }
        if overlap.maxColumn < maxColumn {
            pieces.append(Self(column: overlap.maxColumn + 1, line: overlap.line, width: maxColumn - overlap.maxColumn, height: overlap.height))
        }
        return pieces
    }
}
