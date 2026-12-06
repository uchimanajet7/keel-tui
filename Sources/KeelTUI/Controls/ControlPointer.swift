import Foundation

struct ControlPointerTarget: Hashable {
    let control: Control
    var part: TerminalScrollTarget?
    var identity: AnyHashable?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.control === rhs.control && lhs.part == rhs.part && lhs.identity == rhs.identity
    }
    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(control))
        hasher.combine(part)
        hasher.combine(identity)
    }
}

@MainActor
struct ControlPointerLayout {
    var map = TerminalHitMap<ControlPointerTarget>()
    var origins: [ObjectIdentifier: TerminalPoint] = [:]
    var clippedGlyphCells: Set<TerminalPoint> = []

    /// Keep the button's padding and swatch clickable, omitting any cells the renderer clipped.
    mutating func addButton(_ target: ControlPointerTarget, in frame: TerminalFrame) {
        guard clippedGlyphCells.contains(where: frame.contains) else {
            map.add(target, in: frame)
            return
        }
        for line in frame.line...frame.maxLine {
            var start = frame.column
            for column in frame.column...frame.maxColumn where clippedGlyphCells.contains(.init(column: column, line: line)) {
                map.add(target, in: TerminalFrame(column: start, line: line, width: column - start, height: 1))
                start = column + 1
            }
            map.add(target, in: TerminalFrame(column: start, line: line, width: frame.maxColumn - start + 1, height: 1))
        }
    }

    @discardableResult
    mutating func collect(_ control: Control, parent: TerminalPoint, clip: TerminalFrame,
                          precedingSiblings: TerminalFrame? = nil) -> TerminalFrame? {
        let rect = control.layer.frame
        let origin = TerminalPoint(column: parent.column + rect.minColumn.intValue,
                                   line: parent.line + rect.minLine.intValue)
        let frame = TerminalFrame(column: origin.column, line: origin.line,
                                  width: rect.size.width.intValue, height: rect.size.height.intValue)
        let visible = clip.intersection(frame)
        guard !visible.isEmpty else { return nil }
        if let precedingSiblings, visible.intersects(precedingSiblings) {
            maskPaintedCells(of: control.layer, origin: origin, in: visible.intersection(precedingSiblings))
        }
        origins[ObjectIdentifier(control)] = origin
        control.addPointerRegions(to: &self, frame: frame, clip: visible)
        var previous: TerminalFrame?
        for child in control.children {
            if let next = collect(child, parent: origin, clip: visible, precedingSiblings: previous) {
                previous = previous.map { $0.union(next) } ?? next
            }
        }
        return visible
    }

    // Only overlapping siblings need cell-level inspection. Transparent holes
    // keep the target underneath; painted cells mask it before front targets are added.
    private mutating func maskPaintedCells(of layer: Layer, origin: TerminalPoint, in frame: TerminalFrame) {
        for line in frame.line...frame.maxLine {
            var start: Int?
            for column in frame.column...frame.maxColumn {
                let position = Position(column: Extended(column - origin.column), line: Extended(line - origin.line))
                if layer.cell(at: position) != nil {
                    if start == nil { start = column }
                } else if let first = start {
                    map.block(TerminalFrame(column: first, line: line, width: column - first, height: 1))
                    start = nil
                }
            }
            if let start {
                map.block(TerminalFrame(column: start, line: line, width: frame.maxColumn - start + 1, height: 1))
            }
        }
    }
}

extension TerminalPointerGesture {
    var target: ID {
        switch self {
        case .press(let id), .drag(let id), .release(let id, _), .wheel(let id, _): id
        }
    }
}


private extension TerminalFrame {
    func union(_ other: Self) -> Self {
        let x = min(column, other.column), y = min(line, other.line)
        return Self(column: x, line: y, width: max(maxColumn, other.maxColumn) - x + 1,
                    height: max(maxLine, other.maxLine) - y + 1)
    }
}
