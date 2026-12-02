import Foundation

/// Owns an alternate screen and the input modes explicitly enabled for it.
public final class TerminalLifecycle {
    private let write: (String) throws -> Void
    private let interactive: Bool
    private let input: FileHandle?
    private var originalInput: termios?
    private var pendingScreenResets: [String] = []
    private var enabledModes: [Int] = []
    private var requestedMouseTracking = false
    public private(set) var isActive = false
    public var mouseMode: TerminalMouseMode {
        if enabledModes.contains(1003) { return .allMotion }
        if enabledModes.contains(1002) { return .buttonMotion }
        return .disabled
    }

    private var hasPendingRestore: Bool {
        !pendingScreenResets.isEmpty || !enabledModes.isEmpty || originalInput != nil
    }

    /// An output-only lifecycle. The caller owns its input and termios settings.
    public convenience init(write: @escaping (String) -> Void) {
        self.init(isInteractive: false, write: write)
    }

    /// Set isInteractive only for a known interactive input and output pair.
    public init(isInteractive: Bool, write: @escaping (String) throws -> Void) {
        self.write = write
        interactive = isInteractive
        input = nil
    }

    /// Own the exact input attributes and output modes of this pair of terminal handles.
    public init(input: FileHandle = .standardInput, output: FileHandle = .standardOutput) {
        self.input = input
        interactive = isatty(input.fileDescriptor) == 1 && isatty(output.fileDescriptor) == 1
        write = { try output.write(contentsOf: Data($0.utf8)) }
    }

    deinit { restore() }

    public func enter() {
        if !isActive { _ = enter(mouseMode: .disabled) }
    }

    /// On setup failure, undo every mode attempted before the failure.
    @discardableResult
    public func enter(mouseMode: TerminalMouseMode) -> Bool {
        if isActive { return setMouseMode(mouseMode) }
        if hasPendingRestore {
            restore()
            guard !hasPendingRestore else { return false }
        }
        if let input {
            var saved = termios()
            guard interactive, tcgetattr(input.fileDescriptor, &saved) == 0 else { return false }
            var mode = saved
            // The decoder distinguishes CRLF from two independently typed newlines.
            mode.c_iflag &= ~tcflag_t(IGNCR | ICRNL | INLCR)
            mode.c_lflag &= ~tcflag_t(ECHO | ICANON)
            originalInput = saved
            guard tcsetattr(input.fileDescriptor, TCSAFLUSH, &mode) == 0 else {
                restore()
                return false
            }
        }
        isActive = true
        pendingScreenResets = [EscapeSequence.showCursor, EscapeSequence.disableAlternateBuffer]
        do {
            try write(EscapeSequence.enableAlternateBuffer)
            try write(EscapeSequence.clearScreen)
            try write(EscapeSequence.hideCursor)
            return setMouseMode(mouseMode)
        } catch {
            restore()
            return false
        }
    }

    /// Change reporting in place. A keyboard-only or redirected sink emits no tracking sequences.
    @discardableResult
    public func setMouseMode(_ mode: TerminalMouseMode) -> Bool {
        guard isActive else { return false }
        guard interactive, mouseMode != mode else { return true }
        if mode != .disabled, !prepareBracketedPasteInput() {
            restore()
            return false
        }
        let desired: [Int]
        switch mode {
        case .disabled: desired = []
        case .buttonMotion: desired = [2004, 1006, 1002]
        case .allMotion: desired = [2004, 1006, 1003]
        }
        do {
            for number in enabledModes.reversed() where !desired.contains(number) {
                try write("\u{1b}[?\(number)l")
                enabledModes.removeAll { $0 == number }
            }
            for number in desired where !enabledModes.contains(number) {
                enabledModes.append(number)
                if number == 1002 || number == 1003 { requestedMouseTracking = true }
                try write("\u{1b}[?\(number)h")
            }
            return true
        } catch {
            restore()
            return false
        }
    }

    private func prepareBracketedPasteInput() -> Bool {
        guard !requestedMouseTracking, let input else { return true }
        let fd = input.fileDescriptor
        var current = termios()
        guard tcgetattr(fd, &current) == 0 else { return false }
        // Read control bytes before the tty can turn them into signals or flow control.
        // A paste can still be in flight after reporting is disabled, up to session restore.
        var mode = current
        cfmakeraw(&mode)
        mode.c_oflag = current.c_oflag
        mode.c_cflag = current.c_cflag
        return tcsetattr(fd, TCSANOW, &mode) == 0
    }

    public func restore() {
        isActive = false
        // Leave the alternate screen before turning off tracking so wheels do not become arrow keys.
        pendingScreenResets = pendingScreenResets.filter { !writeReset($0) }
        for number in enabledModes.reversed() {
            if writeReset("\u{1b}[?\(number)l") {
                enabledModes.removeAll { $0 == number }
            }
        }
        if requestedMouseTracking, let input {
            discardInFlightTerminalInput(from: input.fileDescriptor)
        }
        requestedMouseTracking = false
        if var saved = originalInput, let input {
            tcflush(input.fileDescriptor, TCIFLUSH)
            if tcsetattr(input.fileDescriptor, TCSANOW, &saved) == 0 {
                // Darwin sets PENDIN when TCSANOW re-enables canonical input.
                tcflush(input.fileDescriptor, TCIFLUSH)
                originalInput = nil
            }
        }
    }

    private func writeReset(_ sequence: String) -> Bool {
        // A caller may exit immediately after restore(). Retry an idempotent reset once here.
        for _ in 0..<2 {
            do {
                try write(sequence)
                return true
            } catch { continue }
        }
        return false
    }

    private func discardInFlightTerminalInput(from input: Int32) {
        // The emulator may have already read both resets and still have wheel input queued
        // for delivery. Keep echo off for this bounded interval, including gaps between packets.
        let deadline = (DispatchTime.now() + .milliseconds(150)).uptimeNanoseconds
        var descriptor = pollfd(fd: input, events: Int16(POLLIN), revents: 0)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { return }
            let remainingMilliseconds = Int32((deadline - now + 999_999) / 1_000_000)
            let ready = poll(&descriptor, 1, remainingMilliseconds)
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0, descriptor.revents & Int16(POLLHUP | POLLERR | POLLNVAL) == 0 else { return }
            tcflush(input, TCIFLUSH)
        }
    }
}
