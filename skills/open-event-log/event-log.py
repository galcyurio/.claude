#!/usr/bin/env python3
"""기기 logcat에서 애널리틱스 이벤트 블록만 출력한다.

사용법: event-log.py <기기 serial>
키: c 화면 지우기 · Ctrl-C 종료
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

CLEAR = "\033[2J\033[3J\033[H"
DIM = "\033[2m"
RESET = "\033[0m"


class EventLog:
    def __init__(self, serial):
        self.serial = serial
        self.block = None
        self.prev_line = ""

    def write(self, text):
        sys.stdout.write(text)
        sys.stdout.flush()

    def status_line(self):
        return f"{DIM}[c 지우기]{RESET}\n\n"

    def handle_log_line(self, raw):
        line = PREFIX.sub("", raw)
        if HEADER in raw:
            self.block = [f"{raw[:18]} {self.prev_line}"]
        if self.block is not None:
            self.block.append(line)
            if raw.endswith(FOOTER):
                self.write("\n".join(self.block) + "\n\n")
                self.block = None
        self.prev_line = line

    def handle_key(self, char):
        if char == "c":
            self.write(CLEAR + self.status_line())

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
        print("사용법: event-log.py <기기 serial>", file=sys.stderr)
        sys.exit(1)
    serial = args[0]

    stdin_fd = sys.stdin.fileno()
    saved = termios.tcgetattr(stdin_fd)
    signal.signal(signal.SIGINT, signal.default_int_handler)
    try:
        tty.setcbreak(stdin_fd)
        EventLog(serial).run()
    except KeyboardInterrupt:
        pass
    finally:
        termios.tcsetattr(stdin_fd, termios.TCSADRAIN, saved)


if __name__ == "__main__":
    main()
