"""Summarize input and visible response transitions from one camera timeline."""
import argparse
import csv
import json
import math


FIELDS = ["inputBeforeMS", "inputAfterMS", "echoBeforeMS", "echoAfterMS"]


def summarize(rows):
    samples = []
    missed = 0
    previous = -1
    for line, row in enumerate(rows, 2):
        if len(row) != 4:
            raise ValueError(f"line {line}: expected four timestamps")
        start, end = map(float, row[:2])
        if not (0 <= start < end and previous <= start and math.isfinite(end)):
            raise ValueError(f"line {line}: invalid or overlapping input")
        previous = end
        if row[2:] == ["", ""]:
            missed += 1
            continue
        before, after = map(float, row[2:])
        if not (start <= before < after and end <= after and math.isfinite(after)):
            raise ValueError(f"line {line}: invalid response")
        previous = after
        samples.append(dict(line=line, estimateMS=((before-start)+(after-end))/2,
                            lowerMS=max(0, before-end), upperMS=after-start))
    total = len(samples)+missed
    if not total:
        raise ValueError("empty recording")

    def percentile(count, fraction):
        rank = math.ceil(count*fraction)
        if not rank or rank > len(samples):
            return None
        return {key: sorted(s[key] for s in samples)[rank-1]
                for key in ("estimateMS", "lowerMS", "upperMS")}

    return dict(inputs=total, missed=missed, samples=samples,
                responseP50=percentile(len(samples), .5),
                responseP95=percentile(len(samples), .95),
                includingMissesP95=percentile(total, .95))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", choices=["native", "hardware", "software"])
    parser.add_argument("scene")
    parser.add_argument("recording", type=argparse.FileType("r", encoding="utf-8-sig"))
    args = parser.parse_args()
    reader = csv.reader(args.recording)
    if next(reader, None) != FIELDS:
        parser.error("expected " + ",".join(FIELDS))
    try:
        result = summarize(reader)
    except ValueError as exc:
        parser.error(str(exc))
    print(json.dumps(dict(path=args.path, scene=args.scene, inputToEcho=result), allow_nan=False))
