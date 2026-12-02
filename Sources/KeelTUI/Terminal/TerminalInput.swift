import Foundation

/// Tracking policy for an interactive terminal session using SGR cell coordinates.
public enum TerminalMouseMode: Equatable, Sendable {
    case disabled, buttonMotion, allMotion
}

public struct TerminalPoint: Equatable, Hashable, Sendable {
    public var column: Int
    public var line: Int

    public init(column: Int, line: Int) {
        self.column = column
        self.line = line
    }
}

extension TerminalPoint {
    func relative(to origin: Self) -> Self {
        func distance(_ coordinate: Int, _ start: Int) -> Int {
            let difference = coordinate.subtractingReportingOverflow(start)
            if difference.overflow { return coordinate < start ? .min : .max }
            return difference.partialValue
        }
        return Self(column: distance(column, origin.column), line: distance(line, origin.line))
    }
}

public enum TerminalMouseButton: Equatable, Sendable {
    case primary, middle, secondary
}

public enum TerminalWheelDirection: Equatable, Sendable {
    case up, down, left, right
}

public struct TerminalMouseModifiers: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let shift = Self(rawValue: 4)
    public static let meta = Self(rawValue: 8)
    public static let control = Self(rawValue: 16)
}

public struct TerminalPointerEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case press(TerminalMouseButton)
        case release(TerminalMouseButton)
        case move(TerminalMouseButton?)
        case wheel(TerminalWheelDirection)
    }

    public let kind: Kind
    public let position: TerminalPoint
    public let modifiers: TerminalMouseModifiers

    public init(_ kind: Kind, at position: TerminalPoint, modifiers: TerminalMouseModifiers = []) {
        self.kind = kind
        self.position = position
        self.modifiers = modifiers
    }
}

public enum TerminalInputEvent: Equatable {
    case key(TerminalKey)
    case pointer(TerminalPointerEvent)
    case paste(String)
}

/// One ordered stream for applications that own their key and paste interpretation.
public enum TerminalPointerInput: Equatable {
    case bytes(Data)
    case pointer(TerminalPointerEvent)
}

// Tokenize control framing before interpreting UTF-8. The only variable-length
// control buffer is bounded. Paste bodies can stream directly to a raw consumer.
private struct TerminalInputScanner {
    enum Token {
        case text(Data), control(Data), incomplete(Data), pasteBody(Data)
        case pasteStart, pasteEnd, pointer(TerminalPointerEvent)
    }

    private enum State { case ground, escape, csi, longControl, legacyMouse, paste }
    private var state = State.ground
    private var pending: [UInt8] = []
    static let pasteStart = Array("\u{1b}[200~".utf8)
    static let pasteEnd = Array("\u{1b}[201~".utf8)
    var hasPendingEscape: Bool { state == .escape }

    mutating func scan(_ data: Data) -> [Token] {
        var tokens: [Token] = []
        var text = Data()
        var opaque = Data()
        func drainOpaque() {
            if !opaque.isEmpty {
                tokens.append(.control(opaque))
                opaque = Data()
            }
        }
        func drainText() {
            guard !text.isEmpty else { return }
            tokens.append(state == .paste ? .pasteBody(text) : .text(text))
            text = Data()
        }

        for byte in data {
            if state == .paste {
                if byte == Self.pasteEnd[pending.count] {
                    pending.append(byte)
                    if pending.count == Self.pasteEnd.count {
                        drainText()
                        tokens.append(.pasteEnd)
                        pending.removeAll(keepingCapacity: true)
                        state = .ground
                    }
                } else {
                    text.append(contentsOf: pending)
                    pending.removeAll(keepingCapacity: true)
                    if byte == 0x1b { pending.append(byte) } else { text.append(byte) }
                }
                continue
            }

            if state != .ground {
                switch byte {
                case 0x18, 0x1a: // CAN and SUB cancel the current control, including a lone ESC.
                    drainOpaque()
                    pending.append(byte)
                    tokens.append(.control(Data(pending)))
                    reset()
                    continue
                case 0x03, 0x04: // Session interrupt and end-of-input keys interrupt a partial report.
                    drainOpaque()
                    if !pending.isEmpty { tokens.append(.incomplete(Data(pending))) }
                    reset()
                default: break
                }
            }

            if state == .legacyMouse && byte != 0x1b {
                pending.append(byte)
                if pending.count == 6 {
                    tokens.append(.control(Data(pending)))
                    reset()
                }
                continue
            }

            if byte == 0x1b {
                drainText()
                drainOpaque()
                if !pending.isEmpty { tokens.append(.incomplete(Data(pending))) }
                state = .escape
                pending = [byte]
                continue
            }

            switch state {
            case .ground:
                text.append(byte)
            case .escape:
                if byte == 0x5b {
                    pending.append(byte)
                    state = .csi
                } else {
                    tokens.append(.control(Data(pending)))
                    reset()
                    text.append(byte)
                }
            case .csi:
                pending.append(byte)
                if (0x40 ... 0x7e).contains(byte) {
                    if pending == Self.pasteStart {
                        tokens.append(.pasteStart)
                        pending.removeAll(keepingCapacity: true)
                        state = .paste
                    } else if pending == [0x1b, 0x5b, 0x4d] {
                        state = .legacyMouse
                    } else {
                        // The CSI final byte ends the control even when it is not an SGR report.
                        if pending[2] == 0x3c, let pointer = Self.pointer(pending) {
                            tokens.append(.pointer(pointer))
                        } else {
                            tokens.append(.control(Data(pending)))
                        }
                        reset()
                    }
                } else if pending.count >= 96 {
                    state = .longControl
                    tokens.append(.control(Data(pending)))
                    pending.removeAll(keepingCapacity: true)
                }
            case .longControl:
                opaque.append(byte)
                if (0x40 ... 0x7e).contains(byte) {
                    drainOpaque()
                    reset()
                }
            case .paste, .legacyMouse:
                break
            }
        }
        drainText()
        drainOpaque()
        return tokens
    }

    mutating func flush() -> [Token] {
        defer { reset() }
        guard !pending.isEmpty else { return [] }
        return [.incomplete(Data(pending))]
    }

    private mutating func reset() {
        state = .ground
        pending.removeAll(keepingCapacity: true)
    }

    private static func pointer(_ bytes: [UInt8]) -> TerminalPointerEvent? {
        let release = bytes.last == 0x6d
        guard release || bytes.last == 0x4d else { return nil }
        let fields = bytes.dropFirst(3).dropLast().split(separator: 0x3b, omittingEmptySubsequences: false)
        guard fields.count == 3, fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { (48 ... 57).contains($0) } }),
              let code = UInt8(String(decoding: fields[0], as: UTF8.self)), code < 128,
              let x = Int(String(decoding: fields[1], as: UTF8.self)), x > 0,
              let y = Int(String(decoding: fields[2], as: UTF8.self)), y > 0 else { return nil }
        let modifiers = TerminalMouseModifiers(rawValue: code & 28)
        let kind: TerminalPointerEvent.Kind
        let buttons: [TerminalMouseButton] = [.primary, .middle, .secondary]
        let number = Int(code & 3)
        switch code & 96 {
        case 0 where number < buttons.count:
            kind = release ? .release(buttons[number]) : .press(buttons[number])
        case 32 where !release:
            kind = .move(number < buttons.count ? buttons[number] : nil)
        case 64 where !release:
            let directions: [TerminalWheelDirection] = [.up, .down, .left, .right]
            kind = .wheel(directions[number])
        default:
            return nil
        }
        return TerminalPointerEvent(kind, at: TerminalPoint(column: x - 1, line: y - 1), modifiers: modifiers)
    }
}

public struct TerminalPointerDecoder {
    private var scanner = TerminalInputScanner()
    public init() {}
    public var hasPendingEscape: Bool { scanner.hasPendingEscape }

    public mutating func parse(data: Data) -> [TerminalPointerInput] { Self.raw(scanner.scan(data)) }
    public mutating func flush() -> [TerminalPointerInput] { Self.raw(scanner.flush()) }

    private static func raw(_ tokens: [TerminalInputScanner.Token]) -> [TerminalPointerInput] {
        var result: [TerminalPointerInput] = []
        var bytes = Data()
        for token in tokens {
            switch token {
            case .text(let data), .control(let data), .incomplete(let data), .pasteBody(let data):
                bytes.append(data)
            case .pasteStart: bytes.append(contentsOf: TerminalInputScanner.pasteStart)
            case .pasteEnd: bytes.append(contentsOf: TerminalInputScanner.pasteEnd)
            case .pointer(let pointer):
                if !bytes.isEmpty { result.append(.bytes(bytes)); bytes = Data() }
                result.append(.pointer(pointer))
            }
        }
        if !bytes.isEmpty { result.append(.bytes(bytes)) }
        return result
    }
}

public struct TerminalInputDecoder {
    private var scanner = TerminalInputScanner()
    private var utf8Tail = Data()
    private static let pasteChunkSize = 64 * 1024
    private var paste = Data()
    private var streamedPaste = false
    private var followsCarriageReturn = false

    public init() {}
    public var hasPendingEscape: Bool { scanner.hasPendingEscape }

    public mutating func parse(data: Data) -> [TerminalInputEvent] {
        parse(data: data, groupingCharacters: false)
    }

    mutating func parse(data: Data, groupingCharacters: Bool) -> [TerminalInputEvent] {
        let tokens = scanner.scan(data)
        return decode(tokens, groupingCharacters: groupingCharacters)
    }

    /// Commit a lone Escape. Discard unfinished controls, UTF-8 and the remaining tail of a paste.
    public mutating func flush() -> [TerminalInputEvent] {
        let escape = hasPendingEscape
        self = Self()
        return escape ? [.key(.escape)] : []
    }

    private mutating func decode(_ tokens: [TerminalInputScanner.Token], groupingCharacters: Bool) -> [TerminalInputEvent] {
        var events: [TerminalInputEvent] = []
        for token in tokens {
            if case .text(let bytes) = token {
                var data = utf8Tail
                data.append(bytes)
                let end = Self.completeUTF8End(in: data)
                utf8Tail = Data(data[end...])
                let text = String(decoding: data[..<end], as: UTF8.self)
                if groupingCharacters {
                    for character in text { events.append(.key(Self.key(character, legacy: true))) }
                } else {
                    // A future read can extend any grapheme. Emit complete scalars immediately
                    // so the typed stream is identical for every partition of the same bytes.
                    for scalar in text.unicodeScalars {
                        if !(followsCarriageReturn && scalar == "\n") {
                            events.append(.key(Self.key(Character(scalar))))
                        }
                        followsCarriageReturn = scalar == "\r"
                    }
                }
                continue
            }
            utf8Tail.removeAll()
            followsCarriageReturn = false
            switch token {
            case .pointer(let pointer): events.append(.pointer(pointer))
            case .pasteStart:
                paste = Data()
                streamedPaste = false
            case .pasteBody(let data):
                appendPaste(data, to: &events)
            case .pasteEnd:
                if !paste.isEmpty || !streamedPaste { events.append(.paste(String(decoding: paste, as: UTF8.self))) }
                paste = Data()
            case .control(let data), .incomplete(let data):
                if let key = Self.controls[String(decoding: data, as: UTF8.self)] { events.append(.key(key)) }
            case .text: break
            }
        }
        return events
    }

    private mutating func appendPaste(_ bytes: Data, to events: inout [TerminalInputEvent]) {
        var remaining = bytes[...]
        while !remaining.isEmpty {
            let count = min(remaining.count, Self.pasteChunkSize - paste.count)
            paste.append(contentsOf: remaining.prefix(count))
            remaining = remaining.dropFirst(count)
            if paste.count == Self.pasteChunkSize {
                var end = Self.completeUTF8End(in: paste)
                if paste[end - 1] == 0x0d { end -= 1 } // Keep CRLF in a single paste event.
                events.append(.paste(String(decoding: paste[..<end], as: UTF8.self)))
                paste = Data(paste[end...])
                streamedPaste = true
            }
        }
    }

    private static func completeUTF8End(in data: Data) -> Data.Index {
        let end = data.endIndex
        var lead = end - 1
        while lead > data.startIndex && end - lead < 4 && data[lead] & 0xc0 == 0x80 { lead -= 1 }
        let length: Int
        switch data[lead] {
        case 0xc2...0xdf: length = 2
        case 0xe0...0xef: length = 3
        case 0xf0...0xf4: length = 4
        default: return end
        }
        return end - lead < length ? lead : end
    }

    private static let controls: [String: TerminalKey] = [
        "\u{1b}": .escape, "\u{1b}[A": .arrowUp, "\u{1b}[B": .arrowDown,
        "\u{1b}[C": .arrowRight, "\u{1b}[D": .arrowLeft, "\u{1b}[H": .home, "\u{1b}[F": .end,
        "\u{1b}[1~": .home, "\u{1b}[7~": .home, "\u{1b}[4~": .end, "\u{1b}[8~": .end,
        "\u{1b}[5~": .pageUp, "\u{1b}[6~": .pageDown
    ]

    private static func key(_ character: Character, legacy: Bool = false) -> TerminalKey {
        switch character {
        // The typed scalar stream folds CRLF across reads. The legacy Character stream preserves it.
        case "\n", "\r": .enter
        case "\t": .tab
        case "\u{7f}": .backspace
        case "\u{08}" where !legacy: .backspace
        case "\u{03}": .ctrlC
        case "\u{04}": .ctrlD
        default: .character(character)
        }
    }
}
