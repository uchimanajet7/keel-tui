import Foundation

@MainActor
class Layer {
    /// Both cells of a wide glyph must belong to the same content layer.
    struct PaintedCell {
        var cell: Cell
        let source: ObjectIdentifier
    }

    private(set) var children: [Layer] = []
    private(set) var parent: Layer?

    weak var content: LayerDrawing?

    var invalidated: Rect?

    weak var renderer: Renderer?

    var frame: Rect = .zero {
        didSet {
            if oldValue != frame {
                parent?.invalidate(rect: oldValue)
                parent?.invalidate(rect: frame)
            }
        }
    }

    func addLayer(_ layer: Layer, at index: Int) {
        self.children.insert(layer, at: index)
        layer.parent = self
        invalidate(rect: layer.frame)
    }

    func removeLayer(at index: Int) {
        let removed = children.remove(at: index)
        removed.parent = nil
        invalidate(rect: removed.frame)
    }

    func invalidate() {
        invalidate(rect: Rect(position: .zero, size: frame.size))
    }

    /// This recursively invalidates the same rect in the parent, in the
    /// parent's coordinate system.
    /// If the parent is the root layer, it sets the `invalidated` rect instead.
    func invalidate(rect: Rect) {
        if let parent = self.parent {
            parent.invalidate(rect: Rect(position: rect.position + frame.position, size: rect.size))
            return
        }
        renderer?.application?.scheduleUpdate()
        guard let invalidated = self.invalidated else {
            self.invalidated = rect
            return
        }
        self.invalidated = rect.union(invalidated)
    }

    func cell(at position: Position) -> Cell? {
        paintedCell(at: position)?.cell
    }

    func paintedCell(at position: Position) -> PaintedCell? {
        var painted: PaintedCell?

        // Draw children
        for child in children.reversed() {
            guard child.frame.contains(position) else { continue }
            let position = position - child.frame.position
            if let childCell = child.paintedCell(at: position) {
                if painted == nil { painted = childCell }
                if let color = childCell.cell.backgroundColor {
                    painted?.cell.backgroundColor = color
                    break
                }
            }
        }

        // Draw layer content as background
        if let cell = content?.cell(at: position) {
            if painted == nil {
                painted = PaintedCell(cell: cell, source: ObjectIdentifier(self))
            } else if painted?.cell.backgroundColor == nil {
                painted?.cell.backgroundColor = cell.backgroundColor
            }
        }

        return painted
    }

}
