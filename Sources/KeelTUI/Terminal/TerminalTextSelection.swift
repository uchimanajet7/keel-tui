import Foundation

/// Selection and editing positions in a logical draft, measured in Swift Characters.
public struct TerminalTextSelection {
    /// The logical draft after the latest synchronization or edit.
    public private(set) var text: String
    /// The fixed Character offset from which the selection extends.
    public private(set) var anchor: Int
    /// The moving Character offset, which can lie on either side of the anchor.
    public private(set) var caret: Int

    /// The selected Characters in source order, independent of the drag direction.
    public var range: Range<Int> { min(anchor, caret)..<max(anchor, caret) }

    // A decoder may deliver a grapheme one scalar at a time. Its next byte belongs
    // before the unchanged suffix, even when that boundary is inside a new Character.
    private var insertionByteOffset: Int?

    /// Start with an empty selection at the end of the draft.
    public init(_ text: String = "") {
        self.text = text
        caret = text.count
        anchor = caret
    }

    /// Adopt an external draft. A byte change clears the selection and moves to the end.
    @discardableResult
    public mutating func synchronize(_ value: String) -> Bool {
        guard !value.utf8.elementsEqual(text.utf8) else { return false }
        self = Self(value)
        return true
    }

    /// Collapse the selection to a clamped insertion position.
    public mutating func placeCaret(at offset: Int) {
        extend(to: offset)
        anchor = caret
    }

    /// Move the caret, keeping the original anchor even when the drag reverses.
    public mutating func extend(to offset: Int) {
        insertionByteOffset = nil
        caret = min(max(0, offset), text.count)
    }

    /// Select the localized word containing a pointed Character. A separator or standalone
    /// symbol selects one Character. An offset outside the text collapses to the nearer end.
    public mutating func selectWord(at offset: Int) {
        placeCaret(at: offset)
        guard offset == caret, caret < text.count else { return }
        let text = self.text
        let hit = text.index(text.startIndex, offsetBy: caret)
        let glyph = hit..<text.index(after: hit)
        var lower = glyph.lowerBound, upper = glyph.upperBound
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .localized, .substringNotRequired]) {
            _, word, _, stop in
            if word.overlaps(glyph) {
                // Expand from the hit in Swift Character steps, including any partial grapheme
                // at a boundary returned by the platform's word segmenter.
                while lower > word.lowerBound { lower = text.index(before: lower) }
                while upper < word.upperBound { upper = text.index(after: upper) }
            }
            if word.upperBound > hit { stop = true }
        }
        anchor = text.distance(from: text.startIndex, to: lower)
        caret = anchor + text.distance(from: lower, to: upper)
    }

    /// Replace the selection once and continue inserting immediately before the original suffix.
    public mutating func replaceSelection(with replacement: String) {
        let bounds: Range<String.Index>
        if let insertionByteOffset, range.isEmpty {
            let index = text.utf8.index(text.utf8.startIndex, offsetBy: insertionByteOffset)
            bounds = index..<index
        } else {
            let lower = text.index(text.startIndex, offsetBy: range.lowerBound)
            let upper = text.index(lower, offsetBy: range.count)
            bounds = lower..<upper
        }
        let prefix = String(text.unicodeScalars[..<bounds.lowerBound]) + replacement
        text = prefix + String(text.unicodeScalars[bounds.upperBound...])
        insertionByteOffset = prefix.utf8.count
        caret = prefix.count
        anchor = caret
    }

    /// Remove the selection, or one Character before an unselected caret.
    public mutating func deleteBackward() {
        insertionByteOffset = nil
        if range.isEmpty { anchor = max(0, caret - 1) }
        replaceSelection(with: "")
    }

    mutating func endInsertion() { insertionByteOffset = nil }
}
