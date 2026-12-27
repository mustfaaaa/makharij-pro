"""How slow the server is for its slowest visitors, from its own log.

    sudo docker compose logs --no-log-prefix --since 24h api | python3 latency.py

p95 is the time that 95 of 100 requests stayed under. It is the server's own time:
what the phone's connection adds is not in it.
"""
import json
import sys
from collections import defaultdict


def p(times, share):
    times = sorted(times)
    return times[max(0, -(-len(times) * share // 100) - 1)]


def table(lines):
    took, failed = defaultdict(list), defaultdict(int)
    for line in lines:
        try:
            entry = json.loads(line)
            name = f"{entry['method']} {entry['path']}" if entry["event"] == "request" else "result after a live recitation"
            took[name].append(entry["ms"])
            failed[name] += entry.get("status", 200) >= 500
        except (ValueError, KeyError, TypeError):
            continue                       # an ordinary log line
    yield f"{'p50 ms':>8} {'p95 ms':>8} {'worst':>8} {'asked':>6} {'failed':>6}  what"
    for name, times in sorted(took.items(), key=lambda kv: -p(kv[1], 95)):
        yield f"{p(times, 50):8.0f} {p(times, 95):8.0f} {max(times):8.0f} {len(times):6} {failed[name]:6}  {name}"


if __name__ == "__main__":
    print("\n".join(table(sys.stdin)))
