import Darwin
import Foundation
import Testing
@testable import KeelTUI

struct TerminalInterruptTests {
    @Test func applicationSubmitsPastedTextOnceAndExitsOnTheNextCtrlC() async throws {
        let result = try await #require(processExitsWith: .success, observing: [\.standardOutputContent]) {
            var master: Int32 = -1, slave: Int32 = -1
            try #require(openpty(&master, &slave, nil, nil, nil) == 0)
            let emulator = FileHandle(fileDescriptor: master, closeOnDealloc: true)
            let tty = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
            let session = TerminalLifecycle(input: tty, output: tty)
            try #require(session.enter(mouseMode: .buttonMotion))
            defer { session.restore() }

            let app = await MainActor.run {
                let field = TextField { text in
                    FileHandle.standardOutput.write(Data("<submitted>\(text)</submitted>".utf8))
                }
                return Application(rootView: field, runLoopType: .dispatch, mouseMode: .buttonMotion, write: { _ in })
            }
            let input = Data("\u{1b}[200~A\u{3}B\r\nC\u{1b}[201~\r\n\u{3}".utf8)
            try emulator.write(contentsOf: input)

            var remaining = input.count
            var buffer = [UInt8](repeating: 0, count: remaining)
            while remaining > 0 {
                var descriptor = pollfd(fd: slave, events: Int16(POLLIN), revents: 0)
                try #require(poll(&descriptor, 1, 2000) > 0)
                let count = read(slave, &buffer, remaining)
                try #require(count > 0)
                remaining -= count
                await app.receive(Data(buffer.prefix(count)))
            }
            // Reaching the end means the unpasted Ctrl+C failed to terminate the application.
            _exit(EXIT_FAILURE)
        }
        #expect(String(decoding: result.standardOutputContent, as: UTF8.self) == "<submitted>AB C</submitted>")
    }
}
