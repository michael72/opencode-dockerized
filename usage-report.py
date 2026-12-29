#!/usr/bin/python3
"""Print OpenCode sessions and token usage per day or month.

Run by 'opencode-dockerized.sh stats daily|monthly' inside the container, which
passes this file to 'python3 -c' (so changes need no image rebuild). Reads
OpenCode's database read-only; periods follow the TZ environment variable.
Must run on the image's system Python (3.11), standard library only.
"""

import argparse
import json
import os
import sqlite3
import sys
from datetime import date, datetime, time, timedelta
from pathlib import Path

DATA_DIR = os.environ.get("OPENCODE_DATA_DIR") or Path.home() / ".local/share/opencode"
DB_PATH = Path(DATA_DIR) / "opencode.db"
PERIOD_FORMATS = {"daily": "%Y-%m-%d", "monthly": "%Y-%m"}
DEFAULT_DAILY_DAYS = 30

# One assistant message is one model call and carries its own token counts, so a
# session that spans several days is split correctly. It counts as a session in
# each period it was active in. Subagent sessions are those with a parent.
QUERY = """
SELECT strftime(:format, m.time_created / 1000, 'unixepoch', 'localtime') AS period,
       COUNT(DISTINCT CASE WHEN s.parent_id IS NULL THEN s.id END) AS sessions,
       COUNT(DISTINCT CASE WHEN s.parent_id IS NOT NULL THEN s.id END) AS subagents,
       COALESCE(SUM(m.data ->> '$.tokens.input'), 0) AS input,
       COALESCE(SUM(m.data ->> '$.tokens.output'), 0) AS output,
       COALESCE(SUM(m.data ->> '$.tokens.reasoning'), 0) AS reasoning,
       COALESCE(SUM(m.data ->> '$.tokens.cache.read'), 0) AS cache_read,
       COALESCE(SUM(m.data ->> '$.tokens.cache.write'), 0) AS cache_write,
       COALESCE(SUM(m.data ->> '$.cost'), 0.0) AS cost
FROM session_message m JOIN session_v2 s ON s.id = m.session_id
WHERE m.type = 'assistant' AND m.time_created >= :since
GROUP BY period ORDER BY period
"""

Row = dict[str, str | int | float]


def non_negative_int(value: str) -> int:
    if not value.isdecimal():
        raise argparse.ArgumentTypeError(f"expected a number of days, got '{value}'")
    return int(value)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="stats", description="Show sessions and token usage per day or month."
    )
    parser.add_argument("period", choices=PERIOD_FORMATS)
    span = parser.add_mutually_exclusive_group()
    span.add_argument(
        "--days",
        type=non_negative_int,
        help="only the last N days; 0 means today "
        f"(default: {DEFAULT_DAILY_DAYS} for daily, everything for monthly)",
    )
    span.add_argument("--all", action="store_true", help="the whole history")
    parser.add_argument("--json", action="store_true", help="print JSON")
    return parser.parse_args()


def start_timestamp(days: int | None) -> int:
    """Local midnight in ms of the first of the last `days` days (None: no limit)."""
    if days is None:
        return 0
    try:
        first_day = date.today() - timedelta(days=max(days, 1) - 1)
        return int(datetime.combine(first_day, time.min).timestamp() * 1000)
    except (OverflowError, ValueError):  # further back than dates go
        return 0


def fetch(period_format: str, since: int) -> list[Row]:
    connection = sqlite3.connect(f"{DB_PATH.as_uri()}?mode=ro", uri=True, timeout=10)
    connection.row_factory = sqlite3.Row
    try:
        cursor = connection.execute(QUERY, {"format": period_format, "since": since})
        return [dict(row) for row in cursor]
    finally:
        connection.close()


def print_table(rows: list[Row]) -> None:
    header = [name.replace("_", " ") for name in rows[0]]
    lines = [header]
    for row in rows:
        *counts, cost = list(row.values())[1:]
        lines.append([str(row["period"]), *(f"{n:,}" for n in counts), f"${cost:,.2f}"])
    widths = [max(map(len, column)) for column in zip(*lines)]
    rule = "  ".join("-" * width for width in widths)
    for index, line in enumerate(lines):
        if index in (1, len(lines) - 1):
            print(rule)
        first, *others = line
        cells = [first.ljust(widths[0])]
        cells += [cell.rjust(width) for cell, width in zip(others, widths[1:])]
        print("  ".join(cells))


def main() -> int:
    args = parse_args()
    days: int | None = args.days
    if days is None and args.period == "daily" and not args.all:
        days = DEFAULT_DAILY_DAYS
    since = start_timestamp(days)

    if not DB_PATH.exists():
        print("No OpenCode database found - no sessions yet?", file=sys.stderr)
        return 1
    try:
        rows = fetch(PERIOD_FORMATS[args.period], since)
        # Queried, not summed: a session active in two periods counts once here
        total = fetch("total", since)
    except sqlite3.Error as error:
        print(f"Cannot read the OpenCode database: {error}", file=sys.stderr)
        return 1

    if args.json:
        result = {args.period: rows, "total": total[0] if total else None}
        print(json.dumps(result, indent=2))
    elif rows:
        print_table(rows + total)
    else:
        print("No usage in this period.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
