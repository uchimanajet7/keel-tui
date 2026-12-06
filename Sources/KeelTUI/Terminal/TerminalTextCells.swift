/// A single line indexed by terminal cells and Swift Character offsets.
public struct TerminalTextCells {
    private let boundaries: [Int]
    private let offsets: [Int]
    let characters: [Character]

    public init(_ text: String) {
        characters = Array(text)
        var boundaries = [0]
        var offsets: [Int] = []
        for (index, character) in characters.enumerated() {
            offsets.append(contentsOf: repeatElement(index, count: TerminalDisplayWidth.width(of: character)))
            boundaries.append(offsets.count)
        }
        self.boundaries = boundaries
        self.offsets = offsets
    }

    public var width: Int { offsets.count }

    /// The pointed Character on either cell of a wide glyph, or nil outside the text.
    public func characterOffset(atColumn column: Int) -> Int? {
        offsets.indices.contains(column) ? offsets[column] : nil
    }

    /// Clamp to a Character boundary. The trailing cell of a wide character selects its end.
    public func insertionOffset(atColumn column: Int) -> Int {
        guard column >= 0 else { return 0 }
        guard column < width else { return characters.count }
        let index = offsets[column]
        return column == boundaries[index] ? index : index + 1
    }

    public func column(atCharacterOffset offset: Int) -> Int {
        boundaries[min(max(0, offset), characters.count)]
    }

    func glyph(at column: Int) -> (index: Int, character: Character, continuation: Bool)? {
        guard offsets.indices.contains(column) else { return nil }
        let index = offsets[column]
        return (index, characters[index], column != boundaries[index])
    }
}
