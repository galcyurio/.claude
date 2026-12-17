#!/usr/bin/env python3
"""기기 logcat에서 애널리틱스 이벤트 블록만 출력한다.

사용법: event-log.py <기기 serial> [--filter <글자>]
키: c 화면 지우기 · f 필터 입력 · F 필터 해제 · Ctrl-C 종료
"""
import codecs
import os
import re
import select
import signal
import subprocess
import sys
import termios
import tty

HEADER = "──── 이벤트 로그 ────"
FOOTER = "─────────────────────"
PREFIX = re.compile(r"^.*DLog *\( *\d+\): ")
MAX_EVENTS = 2000

CLEAR = "\033[2J\033[3J\033[H"
ERASE_LINE = "\r\033[K"
DIM = "\033[2m"
BOLD = "\033[1m"
RESET = "\033[0m"


class EventLog:
    def __init__(self, serial, initial_filter):
        self.serial = serial
        self.filter = initial_filter
        self.events = []
        self.block = None
        self.prev_line = ""
        self.pending_output = []
        self.input_mode = False
        self.input_buffer = ""

    def write(self, text):
        sys.stdout.write(text)
        sys.stdout.flush()

    def status_line(self):
        filter_text = f"필터: {BOLD}{self.filter}{RESET}{DIM}" if self.filter else "필터 없음"
        return f"{DIM}[{filter_text} · c 지우기 · f 필터 · F 필터 해제]{RESET}\n\n"

    def matches(self, event):
        return not self.filter or self.filter.lower() in event.lower()

    def render_all(self):
        shown = [event for event in self.events if self.matches(event)]
        self.write(CLEAR + self.status_line() + "".join(shown))

    def emit(self, event):
        self.events.append(event)
        if len(self.events) > MAX_EVENTS:
            del self.events[: len(self.events) - MAX_EVENTS]
        if not self.matches(event):
            return
        if self.input_mode:
            self.pending_output.append(event)
        else:
            self.write(event)

    def handle_log_line(self, raw):
        line = PREFIX.sub("", raw)
        if HEADER in raw:
            self.block = [f"{raw[:18]} {self.prev_line}"]
        if self.block is not None:
            self.block.append(line)
            if raw.endswith(FOOTER):
                self.emit("\n".join(self.block) + "\n\n")
                self.block = None
        self.prev_line = line

    def draw_prompt(self):
        self.write(f"{ERASE_LINE}{BOLD}필터:{RESET} {self.input_buffer}")

    def finish_input(self, commit):
        self.input_mode = False
        self.write(ERASE_LINE)
        if commit:
            self.filter = self.input_buffer.strip()
            self.pending_output.clear()
            self.render_all()
        else:
            self.write("".join(self.pending_output))
            self.pending_output.clear()

    def handle_key(self, char):
        if self.input_mode:
            if char in ("\r", "\n"):
                self.finish_input(commit=True)
            elif char == "\x1b":
                self.finish_input(commit=False)
            elif char in ("\x7f", "\b"):
                self.input_buffer = self.input_buffer[:-1]
                self.draw_prompt()
            elif char.isprintable():
                self.input_buffer += char
                self.draw_prompt()
            return
        if char == "c":
            self.events.clear()
            self.write(CLEAR + self.status_line())
        elif char == "f":
            self.input_mode = True
            self.input_buffer = self.filter
            self.draw_prompt()
        elif char == "F":
            self.filter = ""
            self.render_all()

    def run(self):
        process = subprocess.Popen(
            ["adb", "-s", self.serial, "logcat", "-T", "1", "-v", "time", "-s", "DLog:I"],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
        stdin_fd = sys.stdin.fileno()
        log_fd = process.stdout.fileno()
        key_decoder = codecs.getincrementaldecoder("utf-8")(errors="ignore")
        log_decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
        log_rest = ""

        self.write(CLEAR + self.status_line())
        try:
            while True:
                readable, _, _ = select.select([stdin_fd, log_fd], [], [])
                if log_fd in readable:
                    chunk = os.read(log_fd, 65536)
                    if not chunk:
                        self.write(f"\n{DIM}[logcat이 끝났다. 기기 연결을 확인한다]{RESET}\n")
                        return
                    log_rest += log_decoder.decode(chunk)
                    *lines, log_rest = log_rest.split("\n")
                    for line in lines:
                        self.handle_log_line(line.rstrip("\r"))
                if stdin_fd in readable:
                    for char in key_decoder.decode(os.read(stdin_fd, 1024)):
                        self.handle_key(char)
        finally:
            process.terminate()


def main():
    args = sys.argv[1:]
    if not args:
        print("사용법: event-log.py <기기 serial> [--filter <글자>]", file=sys.stderr)
        sys.exit(1)
    serial = args[0]
    initial_filter = ""
    if len(args) >= 3 and args[1] == "--filter":
        initial_filter = args[2]

    stdin_fd = sys.stdin.fileno()
    saved = termios.tcgetattr(stdin_fd)
    signal.signal(signal.SIGINT, signal.default_int_handler)
    try:
        tty.setcbreak(stdin_fd)
        EventLog(serial, initial_filter).run()
    except KeyboardInterrupt:
        pass
    finally:
        termios.tcsetattr(stdin_fd, termios.TCSADRAIN, saved)


if __name__ == "__main__":
    main()
