"""Summarize one Windows session, system configuration and encoder at a time."""
import argparse
import json
from pathlib import Path

LOADS = (30, 60, 120, 144)


def summarize(rows):
    groups = {hz: [] for hz in LOADS}
    starts = set()
    mode = session = None
    for row in rows:
        if not isinstance(row, dict):
            raise ValueError("expected a probe JSON object")
        for key in ("targetFPS", "startQPC100ns", "session", "captured", "submitted",
                    "converted", "encoded", "encodedBytes", "recordedFrames", "unmatched",
                    "invalidMarkers"):
            if type(row.get(key)) is not int or row[key] < 0:
                raise ValueError(f"invalid {key}")
        if mode is None:
            mode, session = row.get("mode"), row["session"]
        if (row.get("mode") != mode or mode not in ("hardware", "software", "dxgi")
                or row["session"] != session or row["targetFPS"] not in groups
                or row.get("seconds") != 60 or row.get("width") != 1920 or row.get("height") != 1080
                or row["recordedFrames"] or row["unmatched"] or row["invalidMarkers"]
                or not row["encodedBytes"] or row["encoded"] < 2):
            raise ValueError("incompatible run or invalid frame evidence")
        start = row["startQPC100ns"]
        if any(abs(start - other) < 600_000_000 for other in starts):
            raise ValueError("duplicate or overlapping runs")
        starts.add(start)
        groups[row["targetFPS"]].append(row)
    report = []
    candidate = None
    for hz, runs in groups.items():
        if len(runs) != 3:
            raise ValueError(f"{hz} FPS requires three runs")
        rates = {key: min(run[key] for run in runs)/60
                 for key in ("submitted", "captured", "converted", "encoded")}
        report.append(dict(targetFPS=hz, minimumHz=rates))
        for tier in (60, 120):
            if hz >= tier and min(rates.values()) >= tier - 0.5:
                candidate = max(candidate or 0, tier)
    return dict(mode=mode, session=session, candidate=candidate, loads=report)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("--context", required=True, choices=("desktop", "remoteapp"))
    parser.add_argument("--configuration", required=True, choices=("current", "adjusted"))
    args = parser.parse_args()
    try:
        with args.input.open(encoding="utf-8-sig") as source:
            report = summarize(json.loads(line) for line in source if line.strip())
    except (ValueError, OSError) as error:
        parser.error(str(error))
    print(json.dumps(dict(report, context=args.context, configuration=args.configuration), indent=2))


if __name__ == "__main__":
    main()
