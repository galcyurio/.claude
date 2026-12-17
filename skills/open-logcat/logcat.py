#!/usr/bin/env python3
"""기기 logcat을 조건에 맞는 줄만 골라 출력한다.

사용법: logcat.py --serial <serial> [--events] [--uid <uid>] [--spec <TAG:LEVEL>]...
                  [--grep <정규식>] [--exclude <정규식>] [--summary <머리줄>]
키: c 화면 지우기 · Ctrl-C 종료
"""
import argparse
import codecs
import os
import re
import select
import signal
import subprocess
import sys
import termios
import tty

EVENT_HEADER = "──── 이벤트 로그 ────"
EVENT_FOOTER = "─────────────────────"
DLOG_PREFIX = re.compile(r"^.*DLog *\( *\d+\): ")
# -v time 형식: "12-17 15:17:25.123 E/Tag( 1234): 메시지"
PRIORITY = re.compile(r"^\S+ \S+ ([VDIWEF])/")

CLEAR = "\033[2J\033[3J\033[H"
DIM = "\033[2m"
RESET = "\033[0m"
PRIORITY_COLORS = {"W": "\033[33m", "E": "\033[31m", "F": "\033[1;31m"}


class LineFilter:
    def __init__(self, grep, exclude):
        self.grep = re.compile(grep) if grep else None
        self.exclude = re.compile(exclude) if exclude else None

    def accepts(self, text):
        if self.grep and not self.grep.search(text):
            return False
        if self.exclude and self.exclude.search(text):
            return False
        return True


class LogcatView:
    def __init__(self, args):
        self.args = args
        self.line_filter = LineFilter(args.grep, args.exclude)
        self.block = None
        self.prev_line = ""

    def write(self, text):
        sys.stdout.write(text)
        sys.stdout.flush()

    def status_line(self):
        return f"{DIM}{self.args.summary} · [c 지우기]{RESET}\n\n"

    def logcat_command(self):
        command = ["adb", "-s", self.args.serial, "logcat", "-T", "1", "-v", "time"]
        if self.args.uid:
            command.append(f"--uid={self.args.uid}")
        if self.args.events:
            command += ["-s", "DLog:I"]
        elif self.args.spec:
            command += ["-s", *self.args.spec]
        return command

    def handle_log_line(self, raw):
        if self.args.events:
            self.handle_event_line(raw)
        elif self.line_filter.accepts(raw):
            self.write(colorize(raw) + "\n")

    def handle_event_line(self, raw):
        line = DLOG_PREFIX.sub("", raw)
        if EVENT_HEADER in raw:
            self.block = [f"{raw[:18]} {self.prev_line}"]
        if self.block is not None:
            self.block.append(line)
            if raw.endswith(EVENT_FOOTER):
                text = "\n".join(self.block)
                if self.line_filter.accepts(text):
                    self.write(text + "\n\n")
                self.block = None
        self.prev_line = line

    def handle_key(self, char):
        if char == "c":
            self.write(CLEAR + self.status_line())

    def run(self):
        process = subprocess.Popen(
            self.logcat_command(),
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


def colorize(line):
    match = PRIORITY.match(line)
    color = PRIORITY_COLORS.get(match.group(1)) if match else None
    return f"{color}{line}{RESET}" if color else line


def parse_args():
    parser = argparse.ArgumentParser()
    parser.add_argument("--serial", required=True)
    parser.add_argument("--events", action="store_true")
    parser.add_argument("--uid")
    parser.add_argument("--spec", action="append", default=[])
    parser.add_argument("--grep")
    parser.add_argument("--exclude")
    parser.add_argument("--summary", default="logcat")
    return parser.parse_args()


def main():
    args = parse_args()
    stdin_fd = sys.stdin.fileno()
    saved = termios.tcgetattr(stdin_fd)
    signal.signal(signal.SIGINT, signal.default_int_handler)
    try:
        tty.setcbreak(stdin_fd)
        LogcatView(args).run()
    except KeyboardInterrupt:
        pass
    finally:
        termios.tcsetattr(stdin_fd, termios.TCSADRAIN, saved)


if __name__ == "__main__":
    main()
