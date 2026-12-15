#!/usr/bin/env python3
"""Checks tercuman.caddy.tmpl against the rules of the infrastructure repository's renderer.

That renderer fills in __HOST__ and __TLS__ by plain replacement, so it refuses a template where a
placeholder is missing, repeated, or sits in a comment, and one whose braces do not balance. Running
the same rules here catches a broken template on every push, before it reaches the server. It also
requires every remote_ip range to be an exact CIDR (no host bits set), which catches a mistyped range.

Usage: check-template.py [TEMPLATE]   (default: tercuman.caddy.tmpl next to this script)
Exits 0 when every rule holds; otherwise prints one line per broken rule and exits 1.
Standard library only.
"""
import ipaddress
import re
import sys
from pathlib import Path

PLACEHOLDERS = ("__HOST__", "__TLS__")


def check(text: str) -> list[str]:
    problems: list[str] = []
    lines = text.splitlines()

    # Each known placeholder exactly once, and no other __NAME__ token the renderer would not fill.
    for name in PLACEHOLDERS:
        count = text.count(name)
        if count != 1:
            problems.append(f"{name} appears {count} times, expected exactly 1")
    for unknown in sorted(set(re.findall(r"__[A-Z][A-Z0-9_]*__", text)) - set(PLACEHOLDERS)):
        problems.append(f"unknown placeholder {unknown}")

    for number, line in enumerate(lines, start=1):
        stripped = line.strip()
        has_placeholder = any(name in line for name in PLACEHOLDERS)
        # A placeholder after a "#" is in a comment, whole-line or trailing.
        if has_placeholder and "#" in line:
            problems.append(f"line {number}: placeholder inside a comment")
        if "__HOST__" in line and line != "__HOST__ {":
            problems.append(f"line {number}: the site line must be exactly '__HOST__ {{'")
        if "__TLS__" in line and stripped != "__TLS__":
            problems.append(f"line {number}: __TLS__ must be a whole line on its own")
        if line.startswith(" "):
            problems.append(f"line {number}: indented with spaces, tabs expected")

    # Every remote_ip argument is a CIDR range written exactly: no host bits set. A typo such as
    # 2a06:98c1::/29 (for 2a06:98c0::/29) still parses loosely and would silently match the
    # wrong addresses, so strict parsing is what catches it offline.
    for number, line in enumerate(lines, start=1):
        words = line.split()
        if not words or words[0] != "remote_ip":
            continue
        if len(words) == 1:
            problems.append(f"line {number}: remote_ip without a range")
        for word in words[1:]:
            if "/" not in word:
                problems.append(f"line {number}: {word!r} is not a CIDR range")
                continue
            try:
                ipaddress.ip_network(word, strict=True)
            except ValueError as error:
                problems.append(f"line {number}: {word!r} is not an exact CIDR range ({error})")

    # __HOST__ opens the one site block: it is the first line that is neither blank nor a comment.
    first = next((line for line in lines if line.strip() and not line.lstrip().startswith("#")), None)
    if first != "__HOST__ {":
        problems.append("the first line of the block must be the site line '__HOST__ {'")

    # Braces balance and never close more than is open.
    depth = 0
    for number, line in enumerate(lines, start=1):
        for char in line:
            depth += {"{": 1, "}": -1}.get(char, 0)
            if depth < 0:
                problems.append(f"line {number}: '}}' closes more than is open")
                depth = 0
    if depth != 0:
        problems.append(f"braces do not balance: {depth} left open")

    return problems


def main() -> int:
    path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).with_name("tercuman.caddy.tmpl")
    problems = check(path.read_text(encoding="utf-8"))
    for problem in problems:
        print(f"{path}: {problem}")
    if not problems:
        print(f"{path}: template rules hold")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
