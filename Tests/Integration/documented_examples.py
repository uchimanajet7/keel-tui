"""Build the README and DocC programs from their published code and run them on a PTY."""

import fcntl
import os
from pathlib import Path
import re
import select
import signal
import struct
import subprocess
import tempfile
import termios
import time
import unittest


ROOT = Path(__file__).resolve().parents[2]
CATALOG = ROOT / "Sources/KeelTUI/KeelTUI.docc"


def listing(path, marker):
    blocks = re.findall(r"^\x60{3}swift\n(.*?)^\x60{3}$", path.read_text(), re.M | re.S)
    (block,) = [block for block in blocks if marker in block]
    return block


class Terminal:
    def __init__(self, package, width):
        self.package = package
        self.width = width

    def __enter__(self):
        self.master, self.slave = os.openpty()
        self.original = termios.tcgetattr(self.slave)
        self.set_width(self.width)
        self.process = subprocess.Popen(["swift", "run"], cwd=self.package,
                                        stdin=self.slave, stdout=self.slave, stderr=self.slave)
        return self

    def __exit__(self, *_):
        if self.process.poll() is None:
            self.process.kill()
        self.process.wait()
        os.close(self.master)
        os.close(self.slave)

    def set_width(self, width):
        fcntl.ioctl(self.slave, termios.TIOCSWINSZ, struct.pack("HHHH", 8, width, 0, 0))

    def resize(self, width):
        self.set_width(width)
        self.process.send_signal(signal.SIGWINCH)

    def wait_for(self, *labels):
        data = bytearray()
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            if select.select([self.master], [], [], 0.1)[0]:
                data.extend(os.read(self.master, 65536))
                text = re.sub(rb"\x1b\[[0-?]*[ -/]*[@-~]", b"", data).decode(errors="replace")
                if all(label in text for label in labels):
                    return text
        raise AssertionError(f"Timed out waiting for {labels!r}: {bytes(data[-500:])!r}")

    def click(self, column, row):
        point = f"\x1b[<0;{column + 1};{row + 1}"
        os.write(self.master, (point + "M" + point + "m").encode())

    def quit(self, key=b"\x04"):
        os.write(self.master, key)
        if self.process.wait(timeout=10) != 0 or termios.tcgetattr(self.slave) != self.original:
            raise AssertionError("The program did not exit cleanly and restore the terminal")


class DocumentedExamples(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        build = ROOT / ".build"
        build.mkdir(exist_ok=True)
        temporary = tempfile.TemporaryDirectory(prefix="documented-examples-", dir=build)
        cls.addClassCleanup(temporary.cleanup)
        directory = Path(temporary.name)
        (directory / "keel-tui").symlink_to(ROOT, target_is_directory=True)
        cls.package = directory / "MyTerminalApp"
        cls.source = cls.package / "Sources/MyTerminalApp/main.swift"
        cls.source.parent.mkdir(parents=True)

    def build(self, code):
        self.source.write_text(code)
        subprocess.run(["swift", "build"], cwd=self.package, check=True)

    def starter(self, document, code):
        (self.package / "Package.swift").write_text(listing(document, "import PackageDescription"))
        self.build(code)
        with Terminal(self.package, 40) as tty:
            tty.wait_for("Hello, world!", "Ctrl+D to quit")
            tty.quit()

    def test_readme_starter_and_resized_footer(self):
        readme = ROOT / "README.md"
        self.starter(readme, listing(readme, "struct MyTerminalView"))
        self.build(listing(readme, "func runStatus"))
        with Terminal(self.package, 12) as tty:
            tty.wait_for("q Quit")
            tty.resize(40)
            screen = tty.wait_for("r Refresh data", "q Quit")
            footer = next(line for line in screen.splitlines() if "r Refresh data" in line)
            tty.click(footer.index("Refresh data"), 1)
            tty.wait_for("Refreshes: 1")
            tty.click(footer.index("q Quit"), 1)
            self.assertEqual(tty.process.wait(timeout=10), 0)
            self.assertEqual(termios.tcgetattr(tty.slave), tty.original)

    def test_docc_starter_and_resized_button(self):
        guide = CATALOG / "KeelTUI.md"
        self.starter(guide, listing(guide, "struct MyTerminalView") + "\n" + listing(guide, "\n.start()"))
        self.build(listing(CATALOG / "MouseInput.md", "func runButton"))
        with Terminal(self.package, 5) as tty:
            tty.wait_for("[Run ")
            tty.resize(16)
            tty.wait_for("[Run demo]")
            tty.click(7, 0)
            tty.wait_for("Runs 1", "Ctrl+D to quit")
            tty.click(12, 0)
            self.assertFalse(select.select([tty.master], [], [], 0.2)[0],
                             "Clicking beyond the painted label produced another frame")
            os.write(tty.master, b"\r")
            tty.wait_for("Runs 2")
            tty.quit()

    def test_public_click_and_text_selection_examples(self):
        guide = CATALOG / "MouseInput.md"
        (self.package / "Package.swift").write_text(listing(CATALOG / "KeelTUI.md", "import PackageDescription"))
        examples = [listing(guide, marker) for marker in ("struct StopRow", "struct StopListInput", "struct RouteNote")]
        self.build("\n".join(examples) + """
let size = TerminalSize(width: 20, height: 1)
let row = TerminalFrame(column: 0, line: 0, width: 20, height: 1)
var stops = StopListInput()
stops.update(rows: [("Pier", row)], route: "Harbor", size: size)
var selected: [String] = [], opened: [String] = []
var note = RouteNote()
note.selection.synchronize("橋 landing")
var map = TerminalHitMap<String>()
map.add("note", in: row)
var pointer = TerminalPointerInteraction<String>()
pointer.update(map, terminalSize: size)
let time = ContinuousClock.now
for _ in 0..<2 {
    for kind: TerminalPointerEvent.Kind in [.press(.primary), .release(.primary)] {
        let event = TerminalPointerEvent(kind, at: .init(column: 1, line: 0))
        stops.handle(.pointer(event), receivedAt: time, select: { selected.append($0) }, open: { opened.append($0) })
        if let result = pointer.handle(event, receivedAt: time) {
            note.handle(result.gesture, clickCount: result.clickCount, column: event.position.column)
        }
    }
}
precondition(selected == ["Pier"] && opened == ["Pier"])
precondition(note.selection.range == 0..<1)
note.selection.replaceSelection(with: "Ferry")
let stop = StopRow(stop: note.selection.text, route: "Harbor", select: {}, open: {})
Application(rootView: stop, mouseMode: .buttonMotion).start()
""")
        with Terminal(self.package, 20) as tty:
            tty.wait_for("Ferry landing")
            tty.quit()


if __name__ == "__main__":
    unittest.main()
