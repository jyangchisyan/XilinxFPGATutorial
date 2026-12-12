#!/usr/bin/env python3
"""Read the FreeRTOS image's UART and check the self-test and its 1 s timing.

Standard library only (termios). Opens the port read-only at 115200 8N1 and
never writes to it. Press CPU RESET after starting this script, or pass
--no-banner to judge a board that is already running. With --net it also
waits for the DHCP lease line (NET_READY) and prints the board's address.
"""
import argparse
import os
import re
import select
import sys
import termios
import time

STATUS = re.compile(r"t=\s*(\d+) ms led_toggles=(\d+) ddr_passes=(\d+) ddr_fail=(\d+) heap_free=(\d+)")
NET_READY = re.compile(r"NET_READY: (\d+\.\d+\.\d+\.\d+)")


def open_port(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOCTTY | os.O_NONBLOCK)
    attrs = termios.tcgetattr(fd)
    attrs[0] = 0                                   # iflag: raw input
    attrs[1] = 0                                   # oflag
    attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    attrs[3] = 0                                   # lflag: no echo, non-canonical
    attrs[4] = attrs[5] = termios.B115200
    termios.tcsetattr(fd, termios.TCSANOW, attrs)
    termios.tcflush(fd, termios.TCIFLUSH)
    return fd


def lines(fd, deadline):
    buffer = b""
    while time.monotonic() < deadline:
        ready, _, _ = select.select([fd], [], [], 0.2)
        if not ready:
            continue
        buffer += os.read(fd, 4096)
        while b"\n" in buffer:
            raw, buffer = buffer.split(b"\n", 1)
            yield time.monotonic(), raw.decode("ascii", "replace").strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", default="/dev/ttyUSB1")
    parser.add_argument("--timeout", type=float, default=30.0, help="seconds to wait for the verdict")
    parser.add_argument("--net", action="store_true", help="also require a DHCP lease (NET_READY)")
    parser.add_argument("--no-banner", action="store_true", help="do not require the boot banner")
    args = parser.parse_args()

    fd = open_port(args.port)
    print(f"Listening on {args.port}; press CPU RESET now.", flush=True)
    banner = False
    samples = []          # (host time, board ms) of each monitor line
    verdict = None
    board_ip = None
    net_failed = None
    # DHCP may take longer than the 10 s self-test; give it a minute when asked for.
    timeout = max(args.timeout, 70.0) if args.net else args.timeout
    for host_time, line in lines(fd, time.monotonic() + timeout):
        if line:
            print(line, flush=True)
        if "=== FreeRTOS" in line:
            banner, samples = True, []
        match = STATUS.search(line)
        if match:
            samples.append((host_time, int(match.group(1))))
        ready = NET_READY.search(line)
        if ready:
            board_ip = ready.group(1)
        if "network disabled" in line or "net: lwIP" in line or "net: UDP" in line or "net: cannot" in line:
            net_failed = line
        if "RTOS_SELFTEST" in line:
            verdict = line
        if verdict and (not args.net or board_ip or net_failed):
            break
        if "RTOS_FATAL" in line or "DDR_FAIL" in line:
            verdict = line
            break
    os.close(fd)

    problems = []
    if verdict is None:
        problems.append("no RTOS_SELFTEST line before timeout")
    elif "RTOS_SELFTEST PASS" not in verdict:
        problems.append(f"board reported: {verdict}")
    if args.net:
        if net_failed:
            problems.append(f"network: {net_failed}")
        elif not board_ip:
            problems.append("no NET_READY line: DHCP lease not obtained before timeout")
    if not args.no_banner and not banner:
        problems.append("boot banner not seen (press CPU RESET after starting, or use --no-banner)")
    if len(samples) >= 5:
        # Board ticks against the host's clock over the whole run; UART latency cancels out.
        host_s = samples[-1][0] - samples[0][0]
        board_s = (samples[-1][1] - samples[0][1]) / 1000.0
        error = (board_s - host_s) / host_s * 100.0
        print(f"tick check: board {board_s:.3f} s vs host {host_s:.3f} s ({error:+.2f}%)")
        if abs(error) > 1.0:
            problems.append(f"RTOS tick off by {error:+.2f}% against the host clock")
    else:
        problems.append(f"only {len(samples)} status lines; need 5 to check tick rate")

    if problems:
        for problem in problems:
            print("FAIL:", problem)
        return 1
    print("PASS: FreeRTOS self-test passed and the tick matches the host clock")
    if board_ip:
        print(f"BOARD_IP={board_ip}  (next: python3 network/tools/udp_check.py --ip {board_ip})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
