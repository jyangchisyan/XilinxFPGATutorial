#!/usr/bin/env python3
"""Long-running stability test for the FreeRTOS image on a board that is already running.

Standard library only. Records the UART (read-only, never writes to it) and,
from the host, pings the board and runs network/tools/udp_check.py on a schedule.
Every 10 minutes and at the end it rewrites <out>/summary.md, so a run can be
inspected while it goes or stopped early with Ctrl-C (the summary is still written).

What it watches on the UART:
  - the monitor line each second: lowest stack free per task, lowest heap free,
    ddr_fail, udp_drop, LED toggles against the board's own time;
  - reboots: the board's time going backwards or a new boot banner;
  - every other line (NET_READY, lease and link messages, RTOS_FATAL, ...) as an event.

Usage:
  python3 rtos/tools/soak_test.py --ip 192.168.1.113 --hours 4
Outputs in --out (default build/rtos/soak/<start time>/): uart.log, host.log, summary.md.
"""
import argparse
import os
import re
import select
import signal
import subprocess
import sys
import termios
import threading
import time
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
UDP_CHECK = ROOT / "network" / "tools" / "udp_check.py"
MONITOR = re.compile(
    r"t=\s*(\d+) ms led_toggles=(\d+) ddr_passes=(\d+) ddr_fail=(\d+) heap_free=(\d+) "
    r"stack_free\(words\) (.*?) net_stage=(\w+) udp_rx=(\d+) udp_tx=(\d+) udp_drop=(\d+)")
STACK = re.compile(r"(\w+)=(\d+)")
PING_SUMMARY = re.compile(r"(\d+) packets transmitted, (\d+) received")
PING_RTT = re.compile(r"= [\d.]+/([\d.]+)/([\d.]+)/")


def open_port(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOCTTY | os.O_NONBLOCK)
    attrs = termios.tcgetattr(fd)
    attrs[0] = attrs[1] = attrs[3] = 0
    attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    attrs[4] = attrs[5] = termios.B115200
    termios.tcsetattr(fd, termios.TCSANOW, attrs)
    termios.tcflush(fd, termios.TCIFLUSH)
    return fd


def stamp():
    return datetime.now().strftime("%Y-%m-%d %H:%M:%S")


class Board:
    """State parsed from the UART, updated by the reader thread."""

    def __init__(self):
        self.lock = threading.Lock()
        self.first = self.last = None          # (host time, monitor groups)
        self.min_stack = {}
        self.min_heap = None
        self.max_ddr_fail = 0
        self.max_udp_drop = 0
        self.stage_counts = {}
        self.reboots = []
        self.events = []
        self.lines = 0
        self.led_errors = 0                    # seconds where led_toggles != 2 * board seconds

    def monitor(self, now, m):
        board_ms, toggles = int(m.group(1)), int(m.group(2))
        with self.lock:
            if self.last and board_ms < int(self.last[1][0]):
                self.reboots.append(f"{stamp()} board time went back from "
                                    f"{self.last[1][0]} ms to {board_ms} ms")
                self.first = None
            if self.first is None:
                self.first = (now, m.groups())
            self.last = (now, m.groups())
            if toggles != 2 * (board_ms // 1000):
                self.led_errors += 1
            heap = int(m.group(5))
            self.min_heap = heap if self.min_heap is None else min(self.min_heap, heap)
            self.max_ddr_fail = max(self.max_ddr_fail, int(m.group(4)))
            self.max_udp_drop = max(self.max_udp_drop, int(m.group(10)))
            for task, words in STACK.findall(m.group(6)):
                words = int(words)
                self.min_stack[task] = min(self.min_stack.get(task, words), words)
            stage = m.group(7)
            self.stage_counts[stage] = self.stage_counts.get(stage, 0) + 1

    def event(self, text):
        with self.lock:
            if text.startswith("=== FreeRTOS") and self.lines > 0:
                self.reboots.append(f"{stamp()} boot banner: {text}")
            self.events.append(f"{stamp()} {text}")


def uart_reader(port, log_path, board, stop):
    fd = open_port(port)
    buffer = b""
    with open(log_path, "a", buffering=1) as log:
        while not stop.is_set():
            ready, _, _ = select.select([fd], [], [], 0.5)
            if not ready:
                continue
            buffer += os.read(fd, 4096)
            while b"\n" in buffer:
                raw, buffer = buffer.split(b"\n", 1)
                text = raw.decode("ascii", "replace").replace("\0", "").strip()
                if not text:
                    continue
                log.write(f"{stamp()} {text}\n")
                m = MONITOR.search(text)
                if m:
                    board.monitor(time.monotonic(), m)
                else:
                    board.event(text)
                board.lines += 1
    os.close(fd)


class Host:
    """Results of the host-side checks."""

    def __init__(self, log_path):
        self.log = open(log_path, "a", buffering=1)
        self.ping_runs = self.ping_sent = self.ping_received = 0
        self.ping_worst_avg = self.ping_worst_max = 0.0
        self.ping_lossy = []
        self.udp_runs = self.udp_pass = 0
        self.udp_failures = []

    def note(self, text):
        self.log.write(f"{stamp()} {text}\n")

    def ping(self, ip):
        out = subprocess.run(["ping", "-c", "10", "-i", "0.2", "-W", "1", "-q", ip],
                             capture_output=True, text=True).stdout
        m = PING_SUMMARY.search(out)
        sent, received = (int(m.group(1)), int(m.group(2))) if m else (10, 0)
        self.ping_runs += 1
        self.ping_sent += sent
        self.ping_received += received
        rtt = PING_RTT.search(out)
        if rtt:
            self.ping_worst_avg = max(self.ping_worst_avg, float(rtt.group(1)))
            self.ping_worst_max = max(self.ping_worst_max, float(rtt.group(2)))
        if received != sent:
            self.ping_lossy.append(f"{stamp()} {received}/{sent}")
        self.note(f"ping {received}/{sent} " + (f"avg={rtt.group(1)} max={rtt.group(2)} ms" if rtt else ""))

    def udp(self, ip, count, size):
        result = subprocess.run([sys.executable, str(UDP_CHECK), "--ip", ip,
                                 "--count", str(count), "--size", str(size)],
                                capture_output=True, text=True)
        text = (result.stdout + result.stderr).strip().splitlines()
        last = text[-1] if text else f"exit {result.returncode}"
        self.udp_runs += 1
        if result.returncode == 0 and last.startswith("PASS"):
            self.udp_pass += 1
        else:
            self.udp_failures.append(f"{stamp()} {count}x{size}: {last}")
        self.note(f"udp {count}x{size}: {last}")


def write_summary(path, args, started, board, host, finished):
    elapsed = time.monotonic() - started
    with board.lock:
        last = board.last[1] if board.last else None
        board_span = ((board.last[0] - board.first[0]) if board.first else 0)
        lines = [
            f"# Soak test {'result' if finished else '(in progress)'}",
            "",
            f"- Started: {args.started_at}; {'finished' if finished else 'updated'}: {stamp()}",
            f"- Host elapsed: {elapsed / 3600:.2f} h of {args.hours} h planned; board {args.ip}",
            "",
            "| Check | Result |",
            "| --- | --- |",
            f"| Reboots | {len(board.reboots)} |",
            f"| Board uptime at last monitor line | {int(last[0]) // 1000 if last else 0} s "
            f"(observed for {board_span / 3600:.2f} h) |",
            f"| `ddr_fail` (max) | {board.max_ddr_fail} |",
            f"| `udp_drop` (max) | {board.max_udp_drop} |",
            f"| LED 1 Hz | {'every second exact' if board.led_errors == 0 else f'{board.led_errors} seconds off'} |",
            f"| Lowest heap free | {board.min_heap} bytes |",
            "| Lowest stack free (words) | " +
            ", ".join(f"{t} {w}" for t, w in sorted(board.min_stack.items())) + " |",
            "| `net_stage` seconds | " +
            ", ".join(f"{s}: {n}" for s, n in sorted(board.stage_counts.items())) + " |",
            f"| Ping | {host.ping_received}/{host.ping_sent} replies in {host.ping_runs} runs; "
            f"worst run avg {host.ping_worst_avg:.3f} ms, worst single {host.ping_worst_max:.3f} ms |",
            f"| `udp_check.py` | {host.udp_pass}/{host.udp_runs} PASS |",
            f"| Board counters at end | " + (f"udp_rx={last[7]} udp_tx={last[8]} udp_drop={last[9]} "
                                            f"ddr_passes={last[2]}" if last else "none") + " |",
            "",
        ]
        for title, items in (("Reboots", board.reboots), ("Ping runs with loss", host.ping_lossy),
                             ("UDP failures", host.udp_failures), ("UART events", board.events)):
            lines.append(f"## {title} ({len(items)})")
            lines.append("")
            lines.extend(f"- {item}" for item in items[-200:])
            lines.append("")
    Path(path).write_text("\n".join(lines))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--ip", required=True)
    parser.add_argument("--port", default="/dev/ttyUSB1")
    parser.add_argument("--hours", type=float, default=4.0)
    parser.add_argument("--ping-every", type=int, default=60, help="seconds between ping runs")
    parser.add_argument("--udp-every", type=int, default=300, help="seconds between UDP checks")
    parser.add_argument("--out")
    args = parser.parse_args()
    args.started_at = stamp()
    out = Path(args.out) if args.out else ROOT / "build" / "rtos" / "soak" / datetime.now().strftime("%Y%m%d-%H%M%S")
    out.mkdir(parents=True, exist_ok=True)

    board, host, stop = Board(), Host(out / "host.log"), threading.Event()
    reader = threading.Thread(target=uart_reader, args=(args.port, out / "uart.log", board, stop), daemon=True)
    reader.start()
    signal.signal(signal.SIGTERM, lambda *_: stop.set())
    started = time.monotonic()
    end = started + args.hours * 3600
    next_ping = next_udp = next_summary = started
    udp_index = 0
    print(f"SOAK_STARTED out={out} hours={args.hours}", flush=True)
    try:
        while time.monotonic() < end and not stop.is_set():
            now = time.monotonic()
            if now >= next_ping:
                host.ping(args.ip)
                next_ping += args.ping_every
            if now >= next_udp:
                # Every 12th check (hourly by default) crosses the 512-slot ring boundary.
                count, size = (600, 1472) if udp_index % 12 == 11 else (100, 1024)
                host.udp(args.ip, count, size)
                udp_index += 1
                next_udp += args.udp_every
            if now >= next_summary:
                write_summary(out / "summary.md", args, started, board, host, False)
                next_summary += 600
            time.sleep(1)
    except KeyboardInterrupt:
        pass
    stop.set()
    reader.join(timeout=2)
    write_summary(out / "summary.md", args, started, board, host, True)
    healthy = (not board.reboots and board.max_ddr_fail == 0 and board.max_udp_drop == 0
               and board.led_errors == 0
               and host.ping_received == host.ping_sent and host.udp_pass == host.udp_runs
               and not any("RTOS_FATAL" in e for e in board.events))
    print(f"SOAK_{'PASS' if healthy else 'FAIL'} summary={out / 'summary.md'}", flush=True)
    return 0 if healthy else 1


if __name__ == "__main__":
    sys.exit(main())
