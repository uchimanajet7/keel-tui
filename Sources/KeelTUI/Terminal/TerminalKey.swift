import Foundation

public enum TerminalKey: Equatable, Sendable {
    case character(Character)
    case enter
    case tab
    case escape
    case backspace
    case ctrlC
    case ctrlD
    case arrowUp
    case arrowDown
    case arrowLeft
    case arrowRight
    case home
    case end
    case pageUp
    case pageDown
}

public struct TerminalKeyDecoder {
    private var decoder = TerminalInputDecoder()

    public init() {}

    public mutating func parse(data: Data) -> [TerminalKey] {
        decoder.parse(data: data, groupingCharacters: true).compactMap { event in
            guard case .key(let key) = event else { return nil }
            return key
        }
    }

    public mutating func parse(_ string: String) -> [TerminalKey] {
        parse(data: Data(string.utf8))
    }

    public mutating func flush() -> [TerminalKey] {
        let escape = decoder.hasPendingEscape
        _ = decoder.flush()
        return escape ? [.escape] : []
    }
}
