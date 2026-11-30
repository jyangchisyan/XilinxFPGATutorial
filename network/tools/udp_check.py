#!/usr/bin/env python3
"""Send checked UDP payloads to the DDR-backed echo service; does not configure host networking."""
import argparse
import os
import socket
import struct
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ip", default="192.168.1.10")
    parser.add_argument("--port", type=int, default=5001)
    parser.add_argument("--count", type=int, default=100)
    parser.add_argument("--size", type=int, default=1024)
    parser.add_argument("--timeout", type=float, default=2.0)
    args = parser.parse_args()
    if not 4 <= args.size <= 1472 or args.count < 1 or args.timeout <= 0:
        parser.error("size must be 4..1472, count >= 1, timeout > 0")
    peer = (socket.gethostbyname(args.ip), args.port)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(args.timeout)
        for sequence in range(args.count):
            packet = struct.pack("!I", sequence) + os.urandom(args.size - 4)
            sock.sendto(packet, peer)
            try:
                reply, sender = sock.recvfrom(2048)
            except socket.timeout:
                print(f"FAIL: timeout at packet {sequence}; check UART, link, routing and firewall")
                return 1
            if sender != peer or reply != packet:
                print(f"FAIL: mismatch at packet {sequence}, sender={sender}, bytes={len(reply)}")
                return 1
    print(f"PASS: {args.count} packets x {args.size} bytes echoed exactly through DDR2")
    return 0


if __name__ == "__main__":
    sys.exit(main())
