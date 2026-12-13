"""Compare 60-second trials or hour-long marker runs for one Windows session."""
import argparse
import json
import math
import statistics
from pathlib import Path


def read_pair(source, log):
    probe = json.loads(source.read_text(encoding="utf-8-sig"))
    reports = []
    recoveries = {}
    for line in log.read_text(encoding="utf-8-sig").splitlines():
        recovery_prefix = "RemoteApp recovery "
        if line.startswith(recovery_prefix):
            event = json.loads(line[len(recovery_prefix):])
            key, phase, time = event["id"], event["phase"], event["time"]
            if not math.isfinite(time) or time < 0:
                raise ValueError("invalid recovery time")
            if phase == "start" and key not in recoveries:
                detected = event["detected"]
                if not math.isfinite(detected) or detected < time:
                    raise ValueError("invalid recovery detection")
                cause = event.get("cause", "unknown")
                if cause not in ("unknown", "ended", "connection", "stream", "identity", "decode",
                                 "aspect", "presentation", "heartbeat", "capability"):
                    raise ValueError("invalid recovery cause")
                recoveries[key] = dict(start=time, detected=detected, elapsedMS=None, cause=cause)
            elif phase == "present" and key in recoveries:
                entry = recoveries[key]
                if entry["elapsedMS"] is not None or time < entry["detected"]:
                    raise ValueError("invalid recovery presentation")
                entry["elapsedMS"] = (time-entry["start"])*1000
                entry["afterDetectionMS"] = (time-entry["detected"])*1000
            else:
                raise ValueError("unmatched recovery event")
        for prefix in ("Native RAIL marker ", "RemoteApp marker "):
            if line.startswith(prefix):
                reports.append((prefix.startswith("Native"), json.loads(line[len(prefix):])))
    if len(reports) != 1:
        raise ValueError(f"{log} must contain exactly one marker report")
    if recoveries:
        if reports[0][0]:
            raise ValueError("unexpected Agent recovery in native log")
        reports[0][1]["recoveries"] = list(recoveries.values())
    return (probe, *reports[0])


def path_name(native, report):
    if native:
        return "native"
    encoding = report["encoding"]
    if encoding["unknown"] or encoding["unconfirmed"]:
        return "unconfirmed"
    paths = [name for name in ("hardware", "software") if encoding[name] > 0]
    return paths[0] if len(paths) == 1 else "mixed" if paths else "unconfirmed"


def process_resources(samples):
    if not samples:
        return None
    minutes = {}
    gaps = []
    previous = None
    for sample in samples:
        t, rss, cpu = (sample[k] for k in ("seconds", "residentBytes", "cpuSeconds"))
        if not (math.isfinite(t) and t >= 0 and math.isfinite(cpu) and cpu >= 0
                and isinstance(rss, int) and rss > 0):
            raise ValueError("invalid process resource sample")
        if previous is not None:
            if t <= previous["seconds"] or cpu < previous["cpuSeconds"]:
                raise ValueError("unordered process resource samples")
            gaps.append(t-previous["seconds"])
        minutes.setdefault(int(t//60), []).append(rss)
        previous = sample
    elapsed = samples[-1]["seconds"] - samples[0]["seconds"]
    cpu_delta = samples[-1]["cpuSeconds"] - samples[0]["cpuSeconds"]
    return dict(samples=len(samples), seconds=elapsed, maxGapSeconds=max(gaps, default=None),
                meanCPUPercent=100*cpu_delta/elapsed if elapsed else None,
                peakResidentBytes=max(s["residentBytes"] for s in samples),
                minuteMedianBytes={str(k): statistics.median(v) for k, v in minutes.items()})


def memory_trend(stats):
    minutes = stats["minuteMedianBytes"]
    if any(str(m) not in minutes for m in range(30, 60)):
        return None
    blocks = [statistics.median(minutes[str(m)] for m in range(start, start+5))
              for start in range(30, 60, 5)]
    steps = [b-a for a, b in zip(blocks, blocks[1:])]
    # A single allocation or isolated spike should not flag sustained growth.
    rises = sum(delta > 0 for delta in steps)
    change = blocks[-1]-blocks[0]
    return dict(fiveMinuteMedianBytes=blocks, risingSteps=rises, changeBytes=change,
                medianBytesPerMinute=statistics.median(steps)/5,
                reviewGrowth=rises >= 4 and change >= 4096)


def gpu_usage(samples):
    if not samples:
        return None
    times = [sample["seconds"] for sample in samples]
    if (any(not math.isfinite(t) or t < 0 for t in times)
            or any(a >= b for a, b in zip(times, times[1:]))):
        raise ValueError("invalid GPU timeline")
    result = dict(samples=len(times), seconds=times[-1]-times[0],
                  maxGapSeconds=max((b-a for a, b in zip(times, times[1:])), default=None))
    for process in ("system", "probe", "agent"):
        rows = [s[process] for s in samples if process in s]
        if not rows:
            continue
        if any(not isinstance(row, list) or len(row) != 3 for row in rows):
            raise ValueError("invalid GPU engine sample")
        result[process] = {}
        for i, engine in enumerate(("3D", "videoEncode", "other")):
            points = [(s["seconds"], s[process][i]) for s in samples
                      if process in s and s[process][i] is not None]
            values = [v for _, v in points]
            times = [t for t, _ in points]
            if any(not 0 <= v <= 100 for v in values):
                raise ValueError("invalid GPU utilization")
            result[process][engine] = dict(samples=len(values), peakPercent=max(values, default=None),
                                           seconds=times[-1]-times[0] if times else 0,
                                           maxGapSeconds=max((b-a for a,b in zip(times,times[1:])), default=None),
                                           meanPercent=statistics.mean(values) if values else None)
    return result


def bandwidth(samples, key):
    if not samples or len(samples) < 2 or any(key not in s for s in samples):
        return None
    counts = [s[key] for s in samples]
    if any(type(n) is not int or n < 0 for n in counts) or any(a > b for a, b in zip(counts, counts[1:])):
        raise ValueError("invalid receive byte count")
    elapsed = samples[-1]["seconds"] - samples[0]["seconds"]
    return (counts[-1]-counts[0])*8e-6/elapsed


def uncovered_seconds(counts, missing_frames):
    """Count complete source seconds outside the presented marker range."""
    uncovered = 0
    for n in counts:
        if n > missing_frames:
            break
        if n:
            uncovered += 1
            missing_frames -= n
    return uncovered


def idle_metrics(probe, native, report, counts, issues):
    pacing = report["pacing"]
    resume = probe["resumeMarker"]
    returned = probe["resumeQPC100ns"]
    started = probe.get("resumePresentStartQPC100ns", returned)
    legacy = "resumePresentStartQPC100ns" not in probe
    offset = (started-probe["startQPC100ns"])/1e7
    if (counts is None or not 50 <= offset < 60 or
            not started <= returned < probe["startQPC100ns"]+600000000 or
            resume != probe["firstSubmittedMarker"]+sum(counts[:50])):
        issues.add("resumeSource")
    if counts and any(counts[10:50]):
        issues.add("idleSourceActivity")
    before, after = pacing.get("beforeMaxInterval"), pacing.get("afterMaxInterval")
    missed = None
    if not (before and after and report["firstMarker"] <= before < resume <= after <= report["lastMarker"]
            and pacing["maxIntervalMS"] >= 39000):
        issues.add("idleRecoveryMissing")
    else:
        missed = after-resume
        if missed:
            issues.add("resumeMarkerLost")
    latency = None
    if not native and missed is not None and "resumeSource" not in issues:
        gap = report.get("gapPresentation")
        if not gap or gap.get("marker") != after:
            issues.add("resumeTimingMissing")
        else:
            present, delta, error = (gap[k] for k in ("present", "offset", "uncertainty"))
            if not all(math.isfinite(v) for v in (present, delta, error)) or not 0 <= error < 0.5:
                raise ValueError("invalid resume clock sample")
            elapsed = present-delta-started/1e7
            if elapsed < -error or present > pacing["lastTimes"]["present"]:
                issues.add("resumeClockAlignment")
            else:
                latency = dict(marker=after, estimateMS=elapsed*1000, errorMS=error*1000,
                               lowerMS=max(0, elapsed-error)*1000, upperMS=(elapsed+error)*1000)

    def middle(samples):
        return [s for s in samples or [] if 15 <= s["seconds"] <= 45]
    mac = middle(report.get("macResources"))
    activity = {}
    for name, samples in (("mac", mac), ("probe", middle(probe.get("probeResources"))),
                          ("agent", middle(probe.get("agentResources")))):
        if native and name == "agent":
            continue
        stats = process_resources(samples)
        if not stats or stats["seconds"] < 19 or stats["maxGapSeconds"] > 10:
            issues.add(name+"IdleCoverage")
        activity[name] = stats
    active_hz = pacing["measured"]/20
    if active_hz < probe["targetFPS"]-0.5:
        issues.add("activeRate")
    return dict(resumeMarker=resume, resumeSourceSeconds=offset, missedAfterResume=missed,
                resumeOrigin="presentReturn" if legacy else "presentStart",
                presentCallMS=None if legacy or "resumeSource" in issues else (returned-started)/1e4,
                resumeToPresentation=latency,
                presentedPerActiveSecond=active_hz,
                rdpMbps=bandwidth(mac, "rdpBytes"), agentMbps=bandwidth(mac, "agentBytes"),
                resources=activity)


def trial(probe, native, report):
    pacing = report["pacing"]
    tier = probe["targetFPS"]
    duration = probe["seconds"]
    if (probe["mode"] != "source" or duration not in (60, 3600) or
            (probe["width"], probe["height"]) != (1920, 1080) or tier not in (60, 120)
            or pacing["targetFPS"] != tier or pacing["sourceVerified"] is not True):
        raise ValueError("incompatible marker run")
    start = probe["startQPC100ns"]
    first, last = probe["firstSubmittedMarker"], probe["lastSubmittedMarker"]
    if not (0 < first <= last and last-first+1 == probe["submitted"] and
            start <= probe["firstSubmitQPC100ns"] < probe["lastSubmitQPC100ns"] < start+duration*10_000_000):
        raise ValueError("invalid source bounds")
    issues = set() if native else set(report["receiverIssues"])
    idle = probe.get("scene") == "idle"
    if idle:
        if duration != 60:
            raise ValueError("idle requires a 60-second trial")
        issues.discard("fps")
    counts = probe.get("submittedPerSecond")
    slow_seconds = None
    if counts is None:
        issues.add("sourceCadenceMissing")
    else:
        if (not isinstance(counts, list) or len(counts) != duration
                or any(type(n) is not int or n < 0 for n in counts)
                or sum(counts) != probe["submitted"]):
            raise ValueError("inconsistent per-second source counts")
        slow_seconds = [i for i, n in enumerate(counts, start=1)
                        if n < tier and not (idle and 11 <= i <= 50)]
    if probe["submitted"] < tier*(20 if idle else duration) or slow_seconds:
        issues.add("sourceRate")
    if report["unreadable"] or pacing["rejected"]:
        issues.add("marker")
    if pacing["seconds"] + 1/tier < duration-1:
        issues.add("duration")
    longest = pacing.get("maxIntervalMS")
    resources = process_resources(report.get("macResources"))
    rdp_rate = bandwidth(report.get("macResources"), "rdpBytes")
    agent_rate = bandwidth(report.get("macResources"), "agentBytes")
    total_rate = None
    if not rdp_rate or (not native and not agent_rate):
        issues.add("bandwidthCoverage")
    else:
        total_rate = rdp_rate if native else rdp_rate + agent_rate
    source_resources = process_resources(probe.get("probeResources"))
    agent_resources = process_resources(probe.get("agentResources"))
    gpu = gpu_usage(probe.get("gpuSamples"))
    if not gpu or gpu["seconds"] < duration-15 or gpu["maxGapSeconds"] > 11:
        issues.add("gpuCoverage")
    elif not native and path_name(native, report) == "hardware":
        encoder = gpu.get("agent", {}).get("videoEncode")
        if not encoder or not encoder["samples"]:
            issues.add("gpuEncoderMissing")
        elif encoder["seconds"] < duration-15 or encoder["maxGapSeconds"] > 11:
            issues.add("gpuEncoderCoverage")
    if probe.get("agentRunning") is False:
        issues.add("agentExited")
    if native and "agentResources" in probe:
        issues.add("nativeWithAgent")
    for stats, issue, process in ((resources, "resourceCoverage", "mac"),
                                  (source_resources, "probeCoverage", "probe"),
                                  (agent_resources, "agentCoverage", "agent")):
        if native and process == "agent":
            continue
        if not stats or stats["seconds"] < duration-10 or stats["maxGapSeconds"] > 10:
            issues.add(issue)
            continue
        if duration == 3600:
            trend = memory_trend(stats)
            if trend is None:
                issues.add(issue)
            else:
                stats["lastHalfHour"] = trend
                if trend["reviewGrowth"]:
                    issues.add(process+"MemoryGrowth")
    if duration == 3600:
        if not native and "agentRunning" not in probe:
            issues.add("agentStatusMissing")
        if longest is None or not math.isfinite(longest) or longest <= 0:
            issues.add("missingInterval")
        elif longest >= 1000:
            issues.add("presentationStall")
    measured = pacing["measured"]
    leading = trailing = loss = None
    leading_seconds = trailing_seconds = None
    if measured < 2:
        issues.add("insufficientFrames")
    else:
        lo, hi = report["firstMarker"], report["lastMarker"]
        if not (0 < lo < hi and hi-lo+1 == pacing["sourceFrames"] == measured+pacing["lostFrames"]
                and 0 <= pacing["lostFrames"] and 0 <= pacing["longIntervals"] < measured
                and pacing["seconds"] > 0
                and math.isclose(pacing["fps"], (measured-1)/pacing["seconds"])
                and math.isclose(pacing["lossRatio"], pacing["lostFrames"]/(hi-lo+1))
                and math.isclose(pacing["longIntervalRatio"], pacing["longIntervals"]/(measured-1))):
            raise ValueError("inconsistent Mac frame counts")
        if lo < first or hi > last:
            issues.add("markerAlignment")
        else:
            leading, trailing = lo-first, last-hi
            loss = (leading+pacing["lostFrames"]+trailing)/probe["submitted"]
            if counts is not None:
                leading_seconds = uncovered_seconds(counts, leading)
                trailing_seconds = uncovered_seconds(reversed(counts), trailing)
                if leading_seconds or trailing_seconds:
                    issues.add("boundaryCoverage")
        if not idle and pacing["fps"] < tier-0.5:
            issues.add("fps")
        if pacing["lossRatio"] >= 0.01 or (loss is not None and loss >= 0.01):
            issues.add("loss")
        if pacing["longIntervalRatio"] >= 0.01:
            issues.add("longIntervals")
        if not native:
            begin = start/1e7
            if not (begin <= report["firstCaptureSeconds"] < report["lastCaptureSeconds"] < begin+duration+1):
                issues.add("clockAlignment")
    if not native:
        if report["displayEligible"] is not True:
            issues.add("display")
        if report["encoding"]["tiers"] != [tier]:
            issues.add("tier")
        if (report["latencyCount"] != measured or report["latencyVerdict"] != "withinLimit"
                or not 0 <= report.get("p95MS", -1) <= report.get("p95UpperMS", -1) <= 50):
            issues.add("latency")
    idle_report = idle_metrics(probe, native, report, counts, issues) if idle else None
    recoveries = report.get("recoveries", [])
    for recovery in recoveries:
        if recovery["elapsedMS"] is None:
            issues.add("nativePresentationMissing")
        elif recovery["elapsedMS"] > 2000:
            issues.add("nativeRecoverySlow")
    return dict(startQPC100ns=start, lastPresentationSeconds=pacing["lastTimes"].get("present"),
                recoveries=recoveries, idle=idle_report,
                sourceHz=probe["submitted"]/duration, fps=pacing["fps"], loss=loss,
                minimumSourceHz=min(counts) if counts else None, belowTargetSeconds=slow_seconds,
                intervalLoss=pacing.get("lossRatio"), leadingFramesMissing=leading,
                leadingSecondsMissing=leading_seconds, trailingSecondsMissing=trailing_seconds,
                trailingFramesMissing=trailing,
                measuredSeconds=pacing["seconds"], maxIntervalMS=longest,
                rdpMbps=rdp_rate, agentMbps=agent_rate, totalMbps=total_rate,
                macResources=resources, probeResources=source_resources, agentResources=agent_resources, gpu=gpu,
                longIntervals=pacing["longIntervalRatio"], p95MS=report.get("p95MS"),
                p95UpperMS=report.get("p95UpperMS"), issues=sorted(issues))


def session_policy(probe):
    if "policyStart" not in probe and "policyEnd" not in probe:
        return None
    snapshots = []
    for key in ("policyStart", "policyEnd"):
        policy = probe.get(key)
        if not isinstance(policy, dict) or set(policy) != {"DWMFRAMEINTERVAL", "gpuPolicy"}:
            raise ValueError("incomplete session policy")
        for value in policy.values():
            if value is not None and value != "absent" and not (type(value) is int and 0 <= value <= 0xffffffff):
                raise ValueError("invalid session policy")
        snapshots.append(policy)
    if snapshots[0] != snapshots[1]:
        raise ValueError("session policy changed during trial")
    return snapshots[0]


def recovery_summary(runs):
    groups = {}
    for run in runs:
        for event in run["recoveries"]:
            group = groups.setdefault(event.get("cause", "unknown"),
                                      dict(attempts=0, missing=0, slow=0, worstMS=None))
            group["attempts"] += 1
            elapsed = event["elapsedMS"]
            if elapsed is None:
                group["missing"] += 1
            else:
                group["slow"] += int(elapsed > 2000)
                group["worstMS"] = max(group["worstMS"] or 0, elapsed)
    return groups


def compare(pairs):
    groups = {}
    starts, presentations, configurations = set(), set(), set()
    policy = None
    for probe, native, report in pairs:
        current = session_policy(probe)
        if starts and policy != current:
            raise ValueError("session policy differs between trials")
        policy = current
        start = probe["startQPC100ns"]
        end = report["pacing"]["lastTimes"].get("present")
        if start in starts or (end is not None and end in presentations):
            raise ValueError("reused marker run")
        starts.add(start)
        presentations.add(end)
        scene = probe.get("scene", "block")
        if scene not in ("block", "motion", "scroll", "idle"):
            raise ValueError("invalid probe scene")
        samples = report.get("macResources") or []
        windows = [s.get("railWindows") for s in samples]
        if any(n is not None for n in windows):
            if any(type(n) is not int or n < 1 for n in windows):
                raise ValueError("missing or invalid RemoteApp window count")
            if len(set(windows)) != 1:
                raise ValueError("RemoteApp window count changed during trial")
        count = windows[0] if windows else None
        configurations.add((probe["session"], probe["targetFPS"], scene, probe["seconds"], count))
        groups.setdefault(path_name(native, report), []).append(trial(probe, native, report))
    if len(configurations) != 1:
        raise ValueError("expected one session, target, scene, duration and RemoteApp window count")
    session, tier, scene, duration, count = configurations.pop()
    required = 3 if duration == 60 else 1
    summary = {}
    for name in sorted(set(groups) | {"native", "hardware", "software"}):
        runs = groups.get(name, [])
        summary[name] = dict(rounds=len(runs), missing=max(0, required-len(runs)),
                             roundsWithIssues=sum(bool(r["issues"]) for r in runs),
                             recoveryByCause=recovery_summary(runs),
                             minimumFPS=min((r["fps"] for r in runs), default=None), runs=runs)
    impact = {name: path_delta(summary["native"], summary[name])
              for name in ("hardware", "software") if summary["native"]["runs"] and summary[name]["runs"]}
    return dict(session=session, targetFPS=tier, scene=scene, seconds=duration, railWindows=count,
                relativeToNative=impact,
                sessionPolicy=policy, policyKnown=policy is not None and None not in policy.values(), paths=summary)


def window_impact(baseline, loaded):
    if baseline["sessionPolicy"] != loaded["sessionPolicy"]:
        raise ValueError("session policy differs between window groups")
    if baseline["railWindows"] != 1 or (loaded["railWindows"] or 0) < 2:
        raise ValueError("expected one baseline window and at least two loaded windows")
    if any(baseline[k] != loaded[k] for k in ("session", "targetFPS", "scene", "seconds")):
        raise ValueError("window comparison requires matching session, target, scene and duration")
    for key in ("startQPC100ns", "lastPresentationSeconds"):
        def values(group):
            return {r[key] for path in group["paths"].values() for r in path["runs"] if r[key] is not None}
        if values(baseline) & values(loaded):
            raise ValueError("reused marker run across window groups")

    paths = {}
    for name in ("native", "hardware", "software"):
        before, after = baseline["paths"][name], loaded["paths"][name]
        if before["runs"] and after["runs"]:
            paths[name] = path_delta(before, after)
    if not paths:
        raise ValueError("no matching native, hardware or software trials")
    return paths


def path_delta(before, after):
    def median(runs, key):
        values = []
        for run in runs:
            value = run
            for field in key.split("."):
                value = value.get(field)
                if value is None:
                    return None
            values.append(value)
        return statistics.median(values)

    metrics = {key: key for key in ("fps", "rdpMbps", "agentMbps", "totalMbps", "p95MS", "loss", "longIntervals")}
    for name in ("mac", "probe", "agent"):
        metrics[name+"CPUPoints"] = name+"Resources.meanCPUPercent"
    for name in ("system", "probe", "agent"):
        for engine in ("3D", "videoEncode", "other"):
            metrics[name+"GPU"+engine+"Points"] = f"gpu.{name}.{engine}.meanPercent"
    deltas = {}
    for label, key in metrics.items():
        a, b = median(before["runs"], key), median(after["runs"], key)
        deltas[label] = None if a is None or b is None else b-a
    return dict(missingRounds=before["missing"]+after["missing"],
                roundsWithIssues=before["roundsWithIssues"]+after["roundsWithIssues"], medianDelta=deltas)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", nargs=2, type=Path, action="append", required=True,
                        metavar=("PROBE_JSON", "MAC_LOG"))
    parser.add_argument("--baseline-run", nargs=2, type=Path, action="append",
                        metavar=("PROBE_JSON", "MAC_LOG"), help="single-window reference for multi-window trials")
    args = parser.parse_args()
    try:
        result = compare(read_pair(*pair) for pair in args.run)
        if args.baseline_run:
            baseline = compare(read_pair(*pair) for pair in args.baseline_run)
            result["windowImpact"] = window_impact(baseline, result)
            result["baseline"] = baseline
        print(json.dumps(result, indent=2, allow_nan=False))
    except (OSError, ValueError, TypeError, KeyError, AttributeError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
