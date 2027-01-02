#!/usr/bin/python3 -I
"""Report OpenCode config files with a JSON syntax error.

OpenCode silently ignores such a file as a whole (it only writes a warning to
its log), so providers, permissions and MCP servers in it just disappear.
entrypoint.sh runs this before OpenCode starts and stops if it fails.

Usage: check-opencode-config FILE...
Missing and empty files are skipped. Exits with 1 if any file is broken.

Accepts what OpenCode accepts: JSON plus comments, trailing commas and a BOM.
Only positions are printed, never file content, because it may hold API keys.
Must stay stdlib-only and Python 3.11 compatible (the image's /usr/bin/python3).
"""

import json
import re
import sys
from pathlib import Path
from typing import NoReturn

# Strings come first so that comment markers and commas inside them are skipped.
# An unterminated string or comment matches neither and is left for json to reject.
TOKEN = re.compile(r'"(?:\\.|[^"\\\r\n])*"|//[^\r\n]*|/\*.*?\*/|[^\s]', re.DOTALL)


def to_plain_json(text: str) -> str:
    """Blank out comments and trailing commas, keeping all positions intact."""
    chars = list(text)
    before_previous = ""
    previous = ""
    previous_start = 0
    for match in TOKEN.finditer(text):
        token = match.group()
        if token.startswith(("//", "/*")):
            for index in range(match.start(), match.end()):
                if chars[index] not in "\r\n":
                    chars[index] = " "
            continue
        # A comma is only a valid trailing comma if it follows a value
        if token in ("}", "]") and previous == "," and before_previous not in ("", ",", "{", "[", ":"):
            chars[previous_start] = " "
        before_previous, previous, previous_start = previous, token, match.start()
    return "".join(chars)


def reject_constant(name: str) -> NoReturn:
    """Python's parser takes NaN and Infinity, OpenCode's does not."""
    raise ValueError(f"{name} is not valid JSON")


def find_error(path: Path) -> str | None:
    """Return a description of the syntax error in path, or None if it is fine."""
    try:
        text = path.read_bytes().decode("utf-8-sig", errors="replace")
    except OSError:
        return None  # missing or unreadable: not a syntax error
    if not text.strip():
        return None
    try:
        config = json.loads(to_plain_json(text), parse_constant=reject_constant)
    except json.JSONDecodeError as error:
        return f"line {error.lineno}, column {error.colno}: {error.msg}"
    except ValueError as error:
        return str(error)
    if not isinstance(config, dict):
        return "the top level must be an object: { ... }"
    return None


def main(arguments: list[str]) -> int:
    broken = False
    for argument in arguments:
        error = find_error(Path(argument))
        if error is not None:
            broken = True
            shown = re.sub(r"^/home/coder/", "~/", argument)
            print(f"\033[0;31m✗\033[0m Invalid JSON in {shown}", file=sys.stderr)
            print(f"  {error}", file=sys.stderr)
    if broken:
        print(
            "  OpenCode would ignore the whole file (providers, permissions, MCP servers, ...).\n"
            "  The mistake can also be just before that position, e.g. a missing comma or brace.",
            file=sys.stderr,
        )
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
