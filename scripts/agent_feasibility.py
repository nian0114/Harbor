"""Summarize one Windows session, system configuration and encoder at a time."""
import argparse
import json
from pathlib import Path
from agent_comparison import gpu_usage, process_resources, session_policy

LOADS = (30, 60, 120, 144)


def validate_markers(row):
    fields = ("firstSubmittedMarker", "lastSubmittedMarker", "firstSubmitQPC100ns",
              "lastSubmitQPC100ns", "firstCapturedMarker", "lastCapturedMarker")
    if not any(key in row for key in fields):
        return  # Older probes only reported counters.
    if any(type(row.get(key)) is not int for key in fields):
        raise ValueError("incomplete probe marker evidence")
    first, last, begin, end, captured_first, captured_last = (row[key] for key in fields)
    start = row["startQPC100ns"]
    if not (0 < first <= last <= 0xffffffff and last-first+1 == row["submitted"]
            and start <= begin < end < start+600_000_000):
        raise ValueError("inconsistent submitted marker range or timing")
    # WGC can sample a warmup picture, and it may skip intermediate IDs.
    if not (0 < captured_first <= captured_last <= 0xffffffff
            and 2 <= row["captured"] <= captured_last-captured_first+1):
        raise ValueError("inconsistent captured marker range")


def trial_metrics(row):
    for field in ("longIntervalRatio", "encodeLongRatio"):
        value = row.get(field)
        if value is not None and (type(value) not in (float, int) or not 0 <= value <= 1):
            raise ValueError(f"invalid {field}")
    return dict(startQPC100ns=row["startQPC100ns"],
                captureLongIntervalRatio=row.get("longIntervalRatio"),
                encodeLongIntervalRatio=row.get("encodeLongRatio"),
                encodedMbps=row["encodedBytes"]*8/row["seconds"]/1e6,
                probeResources=process_resources(row.get("probeResources")),
                gpu=gpu_usage(row.get("gpuSamples")))


def summarize(rows):
    groups = {hz: [] for hz in LOADS}
    starts = set()
    mode = session = policy = None
    for row in rows:
        if not isinstance(row, dict):
            raise ValueError("expected a probe JSON object")
        for key in ("targetFPS", "startQPC100ns", "session", "captured", "submitted",
                    "converted", "encoded", "encodedBytes", "recordedFrames", "unmatched",
                    "invalidMarkers"):
            if type(row.get(key)) is not int or row[key] < 0:
                raise ValueError(f"invalid {key}")
        current = session_policy(row)
        if starts and policy != current:
            raise ValueError("session policy differs between trials")
        policy = current
        if mode is None:
            mode, session = row.get("mode"), row["session"]
        if (row.get("mode") != mode or mode not in ("hardware", "software", "dxgi")
                or row["session"] != session or row["targetFPS"] not in groups
                or row.get("seconds") != 60 or row.get("width") != 1920 or row.get("height") != 1080
                or row["recordedFrames"] or row["unmatched"] or row["invalidMarkers"]
                or not row["encodedBytes"] or row["encoded"] < 2):
            raise ValueError("incompatible run or invalid frame evidence")
        validate_markers(row)
        start = row["startQPC100ns"]
        if any(abs(start - other) < 600_000_000 for other in starts):
            raise ValueError("duplicate or overlapping runs")
        starts.add(start)
        groups[row["targetFPS"]].append(row)
    report = []
    for hz, runs in groups.items():
        if len(runs) != 3:
            raise ValueError(f"{hz} FPS requires three runs")
        rates = {key: min(run[key] for run in runs)/60
                 for key in ("submitted", "captured", "converted", "encoded")}
        report.append(dict(targetFPS=hz, minimumHz=rates, runs=[trial_metrics(row) for row in runs]))
    candidate = None
    tiers = []
    for tier in (60, 120):
        driven, passed, failures = [], [], []
        for load in report:
            hz, rates = load["targetFPS"], load["minimumHz"]
            if hz < tier:
                continue
            stage = next((key for key in ("submitted", "captured", "converted", "encoded")
                          if rates[key] < tier-0.5), None)
            if stage != "submitted":
                driven.append(hz)
            if stage:
                failures.append(dict(targetFPS=hz, firstBelowTarget=stage, minimumHz=rates[stage]))
            else:
                passed.append(hz)
        if passed:
            candidate = tier
        status = "candidate" if passed else "belowTarget" if driven else "insufficientSource"
        tiers.append(dict(tier=tier, status=status, drivenLoads=driven, passingLoads=passed, failures=failures))
    return dict(mode=mode, session=session, candidate=candidate, loads=report, tiers=tiers,
                sessionPolicy=policy, policyKnown=policy is not None and None not in policy.values())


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
