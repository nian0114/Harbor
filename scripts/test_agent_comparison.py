import json
from pathlib import Path
import tempfile
import unittest

from agent_comparison import compare, read_pair, window_impact


def pair(index, path="hardware", tier=120, duration=60):
    start = 100*index
    n = duration*tier
    probe = dict(session=1, mode="source", seconds=duration, targetFPS=tier, width=1920, height=1080,
                 submittedPerSecond=[tier]*duration,
                 startQPC100ns=start*10**7, submitted=n, firstSubmittedMarker=tier+1,
                 lastSubmittedMarker=tier+n, firstSubmitQPC100ns=start*10**7,
                 lastSubmitQPC100ns=(start+duration)*10**7-1)
    pacing = dict(targetFPS=tier, sourceVerified=True, measured=n, rejected=0,
                  sourceFrames=n, lostFrames=0, longIntervals=0, longIntervalRatio=0,
                  lossRatio=0, seconds=(n-1)/tier, fps=tier, lastTimes=dict(present=start+duration),
                  maxIntervalMS=1000/tier)
    report = dict(pacing=pacing, firstMarker=tier+1, lastMarker=tier+n, unreadable=0)
    if path != "native":
        report.update(firstCaptureSeconds=start, lastCaptureSeconds=start+duration-0.01,
                      encoding=dict(hardware=int(path!="software"), software=int(path!="hardware"),
                                    unknown=0, unconfirmed=0, tiers=[tier]),
                      receiverIssues=[] if path=="hardware" else ["hardware"], displayEligible=True,
                      latencyCount=n, latencyVerdict="withinLimit", p95MS=45, p95UpperMS=49)
    report["macResources"] = [dict(seconds=t, cpuSeconds=t*1.5, residentBytes=10000+t,
                                   rdpBytes=1000+t*125000)
                              for t in range(0, duration, 5)]
    if path != "native":
        for sample in report["macResources"]:
            sample["agentBytes"] = 3000+sample["seconds"]*250000
    probe["probeResources"] = [dict(seconds=t, cpuSeconds=t*0.1, residentBytes=20000)
                               for t in range(0, duration, 5)]
    probe["gpuSamples"] = [dict(seconds=t, system=[20, 40, None], probe=[10, None, 0],
                                agent=[None, 30, 0]) for t in range(5, duration, 5)]
    if path != "native":
        probe["agentRunning"] = True
        probe["agentResources"] = [dict(seconds=t, cpuSeconds=t*0.5, residentBytes=30000)
                                   for t in range(0, duration, 5)]
    return probe, path=="native", report


class Comparison(unittest.TestCase):
    def test_policy_snapshots(self):
        first, second = pair(1), pair(2)
        self.assertFalse(compare([first])["policyKnown"])
        policy = dict(DWMFRAMEINTERVAL="absent", gpuPolicy=0)
        first[0].update(policyStart=policy, policyEnd=policy)
        result = compare([first])
        self.assertEqual(result["sessionPolicy"], policy)
        self.assertTrue(result["policyKnown"])
        with self.assertRaisesRegex(ValueError, "policy differs"):
            compare([first, second])
        for value in (None, 1, 0):
            other = dict(DWMFRAMEINTERVAL=15, gpuPolicy=value)
            second[0].update(policyStart=other, policyEnd=other)
            self.assertEqual(compare([second])["policyKnown"], value is not None)
            with self.assertRaisesRegex(ValueError, "policy differs"):
                compare([first, second])
            with self.assertRaisesRegex(ValueError, "policy differs"):
                window_impact(dict(result, railWindows=1), dict(compare([second]), railWindows=2))
        for end in (None, {}, dict(policy, gpuPolicy=False), dict(policy, gpuPolicy=1),
                    dict(policy, gpuPolicy=-1), dict(policy, DWMFRAMEINTERVAL=2**32)):
            first[0]["policyEnd"] = end
            with self.assertRaisesRegex(ValueError, "session policy"):
                compare([first])

    def test_native_path_impact(self):
        native = [pair(i, "native") for i in range(1, 4)]
        hardware = [pair(i) for i in range(4, 7)]
        for (_, _, report), (rdp, agent) in zip(hardware, [(1, 9), (2, 1), (8, 2)]):
            for sample in report["macResources"]:
                sample["rdpBytes"] = sample["seconds"] * 125000 * rdp
                sample["agentBytes"] = sample["seconds"] * 125000 * agent
        result = compare(native + hardware + [pair(7, "software")])
        impact = result["relativeToNative"]
        self.assertEqual(impact["hardware"]["missingRounds"], 0)
        self.assertEqual(impact["hardware"]["roundsWithIssues"], 0)
        self.assertEqual(impact["hardware"]["medianDelta"]["totalMbps"], 9)
        self.assertEqual(impact["hardware"]["medianDelta"]["rdpMbps"], 1)
        self.assertIsNone(impact["hardware"]["medianDelta"]["p95MS"])
        self.assertEqual(impact["software"]["missingRounds"], 2)
        self.assertEqual(impact["software"]["medianDelta"]["totalMbps"], 2)
        self.assertEqual(compare(hardware)["relativeToNative"], {})
        del hardware[0][2]["macResources"][0]["agentBytes"]
        impact = compare(native + hardware)["relativeToNative"]["hardware"]
        self.assertIsNone(impact["medianDelta"]["totalMbps"])
        self.assertEqual(impact["roundsWithIssues"], 1)
        for sample in native[0][2]["macResources"]:
            sample["rdpBytes"] = 0
        self.assertIsNone(compare(native)["paths"]["native"]["runs"][0]["totalMbps"])

    def test_window_impact(self):
        def group(count, path="hardware"):
            rows = [pair(count*10+i, path) for i in range(3)]
            for i, (_, _, report) in enumerate(rows):
                for s in report["macResources"]:
                    s.update(railWindows=count, cpuSeconds=s["seconds"]*(count+i))
                    s["rdpBytes"] *= count if i < 2 else 100
            return compare(rows)

        single, multi = group(1), group(3)
        result = window_impact(single, multi)["hardware"]
        self.assertEqual(result["missingRounds"], 0)
        self.assertEqual(result["medianDelta"]["macCPUPoints"], 200)
        self.assertEqual(result["medianDelta"]["rdpMbps"], 2)
        self.assertEqual(result["medianDelta"]["systemGPU3DPoints"], 0)
        self.assertIsNone(result["medianDelta"]["agentGPU3DPoints"])
        for other in (single, group(3, "native"), dict(multi, scene="idle"), dict(multi, railWindows=None)):
            with self.assertRaises(ValueError):
                window_impact(single, other)
        for key in ("startQPC100ns", "lastPresentationSeconds"):
            repeated = group(3)
            repeated["paths"]["hardware"]["runs"][2][key] = single["paths"]["hardware"]["runs"][0][key]
            with self.assertRaisesRegex(ValueError, "reused"):
                window_impact(single, repeated)

    def test_window_count_must_match_across_paths_and_samples(self):
        native, hardware = pair(1, "native"), pair(2)
        self.assertIsNone(compare([native, hardware])["railWindows"])
        for sample in native[2]["macResources"]:
            sample["railWindows"] = 3
        with self.assertRaisesRegex(ValueError, "window count"):
            compare([native, hardware])
        for count in (1, 3):
            for sample in hardware[2]["macResources"]:
                sample["railWindows"] = count
            if count == 1:
                with self.assertRaisesRegex(ValueError, "window count"):
                    compare([native, hardware])
            else:
                self.assertEqual(compare([native, hardware])["railWindows"], 3)
        for invalid in (None, True, 0, 2, 3.0):
            hardware[2]["macResources"][1]["railWindows"] = invalid
            with self.assertRaisesRegex(ValueError, "window count"):
                compare([hardware])

    def test_receive_bandwidth(self):
        row = pair(1)
        def run():
            return compare([row])["paths"]["hardware"]["runs"][0]
        self.assertAlmostEqual(run()["rdpMbps"], 1)
        self.assertAlmostEqual(run()["agentMbps"], 2)
        samples = row[2]["macResources"]
        del samples[1]["agentBytes"]
        self.assertIsNone(run()["agentMbps"])
        self.assertIn("bandwidthCoverage", run()["issues"])
        samples[2]["rdpBytes"] = 0
        with self.assertRaises(ValueError):
            run()

    def test_gpu_missing_and_zero(self):
        row = pair(1)
        def run():
            return compare([row])["paths"]["hardware"]["runs"][0]
        samples = row[0]["gpuSamples"]
        samples[0]["agent"][1] = None
        gpu = run()["gpu"]["agent"]
        self.assertEqual(gpu["videoEncode"]["samples"], 10)
        self.assertEqual(gpu["videoEncode"]["meanPercent"], 30)
        self.assertEqual(gpu["other"]["peakPercent"], 0)
        self.assertIsNone(gpu["3D"]["meanPercent"])
        for point in samples:
            del point["agent"]
        self.assertIn("gpuEncoderMissing", run()["issues"])
        samples.clear()
        self.assertIn("gpuCoverage", run()["issues"])

    def test_short_run_requires_continuous_process_and_encoder_samples(self):
        row = pair(1)
        def issues():
            return compare([row])["paths"]["hardware"]["runs"][0]["issues"]
        for point in row[0]["gpuSamples"]:
            point["agent"][1] = 0
        self.assertEqual(issues(), [])
        for point in row[0]["gpuSamples"][1:]:
            point["agent"][1] = None
        self.assertEqual(issues(), ["gpuEncoderCoverage"])
        del row[2]["macResources"][2:5]
        del row[0]["probeResources"][2:]
        del row[0]["agentResources"]
        self.assertEqual(issues(), ["agentCoverage", "gpuEncoderCoverage", "probeCoverage", "resourceCoverage"])

    def test_windows_resources_and_exit(self):
        row = pair(1, duration=3600)
        def run():
            return compare([row])["paths"]["hardware"]["runs"][0]
        self.assertEqual(run()["agentResources"]["meanCPUPercent"], 50)
        self.assertAlmostEqual(run()["probeResources"]["meanCPUPercent"], 10)
        row[0]["agentRunning"] = False
        row[0]["agentResources"] = row[0]["agentResources"][:3]
        self.assertEqual(run()["issues"], ["agentCoverage", "agentExited"])
        del row[0]["probeResources"]
        del row[0]["agentRunning"]
        self.assertEqual(run()["issues"], ["agentCoverage", "agentStatusMissing", "probeCoverage"])
        native = pair(2, "native", duration=3600)
        self.assertEqual(compare([native])["paths"]["native"]["runs"][0]["issues"], [])

    def test_mac_resources(self):
        row = pair(1, "native", duration=3600)
        def run():
            return compare([row])["paths"]["native"]["runs"][0]
        stats = run()["macResources"]
        self.assertEqual(stats["meanCPUPercent"], 150)
        self.assertEqual(stats["peakResidentBytes"], 13595)
        self.assertEqual(stats["minuteMedianBytes"]["0"], 10027.5)
        samples = row[2]["macResources"]
        del samples[2:5]
        self.assertIn("resourceCoverage", run()["issues"])
        samples[1]["seconds"] = 0
        with self.assertRaises(ValueError):
            run()
        del row[2]["macResources"]
        self.assertIn("resourceCoverage", run()["issues"])
        self.assertIsNone(run()["macResources"])

    def test_hourly_evidence_is_separate(self):
        for tier in (60, 120):
            row = pair(1, tier=tier, duration=3600)
            result = compare([row])
            self.assertEqual(result["seconds"], 3600)
            hardware = result["paths"]["hardware"]
            self.assertEqual(hardware["missing"], 0)
            self.assertEqual(hardware["runs"][0]["sourceHz"], tier)
            self.assertEqual(hardware["runs"][0]["issues"], [])
            with self.assertRaises(ValueError):
                compare([row, pair(2, tier=tier)])

    def test_memory_growth_by_process(self):
        row = pair(1, duration=3600)
        def run():
            return compare([row])["paths"]["hardware"]["runs"][0]
        for samples in (row[2]["macResources"], row[0]["agentResources"], row[0]["probeResources"]):
            for sample in samples:
                sample["residentBytes"] = 4096 * (1 + sample["seconds"]//60)
        result = run()
        self.assertEqual(result["issues"], ["agentMemoryGrowth", "macMemoryGrowth", "probeMemoryGrowth"])
        for key in ("macResources", "agentResources", "probeResources"):
            trend = result[key]["lastHalfHour"]
            self.assertEqual(trend["risingSteps"], 5)
            self.assertEqual(trend["medianBytesPerMinute"], 4096)
            self.assertEqual(trend["changeBytes"], 25*4096)
        for sample in row[2]["macResources"]:
            t = sample["seconds"]
            sample["residentBytes"] = 4096 * (1 + (t >= 2700) + 100*(t == 3250))
        self.assertFalse(run()["macResources"]["lastHalfHour"]["reviewGrowth"])
        del row[2]["macResources"][420:435]
        result = run()
        self.assertIn("resourceCoverage", result["issues"])
        self.assertNotIn("lastHalfHour", result["macResources"])

    def test_hourly_stalls_and_incomplete_coverage(self):
        row = pair(1, duration=3600)
        def issues():
            return compare([row])["paths"]["hardware"]["runs"][0]["issues"]
        row[2]["pacing"]["maxIntervalMS"] = 1000
        self.assertIn("presentationStall", issues())
        del row[2]["pacing"]["maxIntervalMS"]
        self.assertIn("missingInterval", issues())
        row[2].update(pair(1)[2])
        self.assertIn("duration", issues())

    def test_idle_recovery_and_resource_coverage(self):
        row = pair(1)
        probe, _, report = row
        first = probe["firstSubmittedMarker"]
        resume = first+1200
        probe.update(scene="idle", submittedPerSecond=[120]*10+[0]*40+[120]*10,
                     submitted=2400, lastSubmittedMarker=first+2399,
                     resumeMarker=resume, resumeQPC100ns=probe["startQPC100ns"]+500000000)
        report.update(lastMarker=first+2399, latencyCount=2400, receiverIssues=["fps"])
        pacing = report["pacing"]
        pacing.update(measured=2400, sourceFrames=2400, fps=2399/pacing["seconds"],
                      maxIntervalMS=40000+1000/120, longIntervals=1, longIntervalRatio=1/2399,
                      beforeMaxInterval=resume-1, afterMaxInterval=resume)
        def run():
            return compare([row])["paths"]["hardware"]["runs"][0]
        self.assertIn("resumeTimingMissing", run()["issues"])
        report["gapPresentation"] = dict(marker=resume, present=151.035, offset=1, uncertainty=0.002)
        self.assertEqual(run()["issues"], [])
        latency = run()["idle"]["resumeToPresentation"]
        self.assertAlmostEqual(latency["estimateMS"], 35)
        self.assertAlmostEqual(latency["lowerMS"], 33)
        self.assertAlmostEqual(latency["upperMS"], 37)
        self.assertEqual(run()["idle"]["resumeOrigin"], "presentReturn")
        probe["resumePresentStartQPC100ns"] = probe["resumeQPC100ns"]
        probe["resumeQPC100ns"] += 400000
        idle = run()["idle"]
        self.assertEqual(idle["presentCallMS"], 40)
        self.assertAlmostEqual(idle["resumeToPresentation"]["estimateMS"], 35)
        probe["resumeQPC100ns"] -= 400001
        self.assertIn("resumeSource", run()["issues"])
        self.assertIsNone(run()["idle"]["resumeToPresentation"])
        probe["resumeQPC100ns"] += 1
        report["gapPresentation"]["present"] = 150.99
        self.assertIn("resumeClockAlignment", run()["issues"])
        self.assertIsNone(run()["idle"]["resumeToPresentation"])
        report["gapPresentation"]["present"] = 151.035
        self.assertEqual(run()["idle"]["missedAfterResume"], 0)
        self.assertEqual(run()["idle"]["presentedPerActiveSecond"], 120)
        pacing.update(measured=2388, lostFrames=12, lossRatio=12/2400, fps=2387/pacing["seconds"],
                      longIntervalRatio=1/2387)
        self.assertIn("activeRate", run()["issues"])
        pacing.update(measured=2400, lostFrames=0, lossRatio=0, fps=2399/pacing["seconds"],
                      longIntervalRatio=1/2399)
        self.assertEqual(run()["idle"]["resources"]["mac"]["seconds"], 30)
        pacing["afterMaxInterval"] += 1
        self.assertIn("resumeMarkerLost", run()["issues"])
        self.assertIn("resumeTimingMissing", run()["issues"])
        report["gapPresentation"]["marker"] = resume+1
        self.assertEqual(run()["idle"]["resumeToPresentation"]["marker"], resume+1)
        pacing["afterMaxInterval"] -= 2
        self.assertIn("idleRecoveryMissing", run()["issues"])
        probe["submittedPerSecond"][0] -= 1
        probe["submittedPerSecond"][20] += 1
        self.assertIn("idleSourceActivity", run()["issues"])
        self.assertIn("sourceRate", run()["issues"])
        report["macResources"] = report["macResources"][:4]
        self.assertIn("macIdleCoverage", run()["issues"])

    def test_scene_isolation(self):
        motion = pair(2)
        motion[0]["scene"] = "motion"
        self.assertEqual(compare([motion])["scene"], "motion")
        scroll = pair(3)
        scroll[0]["scene"] = "scroll"
        self.assertEqual(compare([scroll])["scene"], "scroll")
        with self.assertRaises(ValueError):
            compare([scroll, motion])
        self.assertEqual(compare([pair(1)])["scene"], "block")
        with self.assertRaises(ValueError):
            compare([pair(1), motion])
        motion[0]["scene"] = "other"
        with self.assertRaises(ValueError):
            compare([motion])

    def test_separate_paths(self):
        for tier in (60,120):
            runs = [pair(i,path,tier) for i,path in enumerate(
                ["hardware"]*3+["native"]*3+["software","mixed"])]
            runs[1][2]["p95UpperMS"] = 51
            result = compare(runs)["paths"]
            self.assertEqual(result["hardware"]["missing"],0)
            self.assertEqual(result["hardware"]["runs"][1]["issues"],["latency"])
            self.assertEqual(result["hardware"]["runs"][2]["issues"],[])
            self.assertEqual(result["native"]["minimumFPS"],tier)
            self.assertEqual(result["software"]["missing"],2)
            self.assertEqual(result["mixed"]["rounds"],1)

    def test_reject_reused_or_inconsistent_runs(self):
        for rows in ([pair(1),pair(1)], [pair(1),pair(2,tier=60)],
                     [pair(1),(*pair(2)[:2],pair(1)[2])]):
            with self.assertRaises(ValueError):
                compare(rows)
        row = pair(1)
        row[2]["pacing"]["fps"] = 121
        with self.assertRaises(ValueError):
            compare([row])

    def test_source_loss_counts_leading_and_trailing_frames(self):
        for path in ("native", "hardware"):
            for trailing in (41, 42):
                probe, native, report = pair(1, path)
                report["firstMarker"] += 30
                report["lastMarker"] -= trailing
                count = probe["submitted"] - 30 - trailing
                report["pacing"].update(measured=count, sourceFrames=count, seconds=(count-1)/120)
                if not native:
                    report["latencyCount"] = count
                run = compare([(probe, native, report)])["paths"][path]["runs"][0]
                self.assertEqual("loss" in run["issues"], trailing == 42)
                self.assertEqual(run["loss"], (30+trailing)/7200)
                self.assertEqual(run["intervalLoss"], 0)
                self.assertEqual(run["leadingFramesMissing"], 30)
                self.assertEqual(run["trailingFramesMissing"], trailing)

    def test_missing_boundary_seconds_even_when_average_passes(self):
        for path, tier in (("hardware", 120), ("native", 60)):
            for leading, trailing in ((tier, 0), (0, tier), (tier-1, tier-1)):
                probe, native, report = pair(1, path, tier, 3600)
                report["firstMarker"] += leading
                report["lastMarker"] -= trailing
                n = probe["submitted"] - leading - trailing
                report["pacing"].update(measured=n, sourceFrames=n, seconds=(n-1)/tier)
                report["latencyCount"] = n
                run = compare([(probe,native,report)])["paths"][path]["runs"][0]
                self.assertEqual(run["leadingSecondsMissing"], leading//tier)
                self.assertEqual(run["trailingSecondsMissing"], trailing//tier)
                self.assertEqual("boundaryCoverage" in run["issues"], max(leading,trailing) >= tier)
                self.assertNotIn("loss", run["issues"])
                self.assertNotIn("fps", run["issues"])

    def test_boundary_coverage_uses_actual_submissions(self):
        row = pair(1, duration=3600)
        probe, _, report = row
        probe["submittedPerSecond"][:3] = [0, 119, 241]
        report["firstMarker"] += 119
        n = probe["submitted"] - 119
        report["pacing"].update(measured=n, sourceFrames=n, seconds=(n-1)/120)
        report["latencyCount"] = n
        run = compare([row])["paths"]["hardware"]["runs"][0]
        self.assertEqual(run["leadingSecondsMissing"], 1)
        self.assertIn("sourceRate", run["issues"])
        self.assertIn("boundaryCoverage", run["issues"])

    def test_source_burst_cannot_hide_a_slow_second(self):
        for tier, duration in ((60, 60), (120, 3600)):
            row = pair(1, tier=tier, duration=duration)
            row[0]["submittedPerSecond"][-2:] = [tier+1, tier-1]
            run = compare([row])["paths"]["hardware"]["runs"][0]
            self.assertEqual(run["sourceHz"], tier)
            self.assertEqual(run["minimumSourceHz"], tier-1)
            self.assertEqual(run["belowTargetSeconds"], [duration])
            self.assertIn("sourceRate", run["issues"])

    def test_missing_or_inconsistent_source_seconds(self):
        row = pair(1, "native")
        del row[0]["submittedPerSecond"]
        run = compare([row])["paths"]["native"]["runs"][0]
        self.assertIn("sourceCadenceMissing", run["issues"])
        self.assertIsNone(run["belowTargetSeconds"])
        for counts in ([120]*59, [119]*60, [True,239]+[120]*58, [-1,241]+[120]*58):
            row[0]["submittedPerSecond"] = counts
            with self.assertRaisesRegex(ValueError, "per-second"):
                compare([row])

    def test_alignment(self):
        probe, native, report = pair(1)
        report["lastCaptureSeconds"] += 100
        probe["submitted"] -= 1
        probe["submittedPerSecond"][-1] -= 1
        probe["lastSubmittedMarker"] -= 1
        issues = compare([(probe,native,report)])["paths"]["hardware"]["runs"][0]["issues"]
        self.assertEqual(issues,["clockAlignment","markerAlignment","sourceRate"])

    def test_no_presentations_retained_as_failure(self):
        row = pair(1,"native")
        row[2]["pacing"] = dict(targetFPS=120,sourceVerified=True,measured=0,rejected=0,
                                seconds=0,fps=0,longIntervalRatio=0,lastTimes={})
        group = compare([row])["paths"]["native"]
        self.assertEqual(group["minimumFPS"],0)
        self.assertIn("insufficientFrames",group["runs"][0]["issues"])
        self.assertIsNone(group["runs"][0]["lastPresentationSeconds"])

    def test_native_recovery_timing(self):
        probe, _, report = pair(1)
        with tempfile.TemporaryDirectory() as root:
            source, log = Path(root)/"source.json", Path(root)/"mac.log"
            source.write_text(json.dumps(probe))
            def run(*times):
                lines = ["RemoteApp recovery "+json.dumps(dict(id="a", phase="start", time=160, detected=161)),
                         "RemoteApp marker "+json.dumps(report)]
                lines.extend("RemoteApp recovery "+json.dumps(dict(id="a", phase="present", time=t)) for t in times)
                log.write_text("\n".join(lines))
                return compare([read_pair(source, log)])["paths"]["hardware"]["runs"][0]
            self.assertIn("nativePresentationMissing", run()["issues"])
            self.assertIn("nativeRecoverySlow", run(162.01)["issues"])
            result = run(162)
            self.assertNotIn("nativeRecoverySlow", result["issues"])
            self.assertEqual(result["recoveries"][0]["elapsedMS"], 2000)
            self.assertEqual(result["recoveries"][0]["afterDetectionMS"], 1000)
            self.assertEqual(result["recoveries"][0]["cause"], "unknown")
            for times in ((160.5,), (162, 162), (float("nan"),)):
                with self.assertRaises(ValueError):
                    run(*times)

    def test_recovery_by_cause(self):
        with tempfile.TemporaryDirectory() as root:
            source, log = Path(root)/"source.json", Path(root)/"mac.log"
            probe, _, report = pair(1)
            source.write_text(json.dumps(probe))
            lines = ["RemoteApp marker "+json.dumps(report)]
            for i, (cause, seconds) in enumerate([("decode", 2), ("decode", 3),
                                                   ("connection", None), ("ended", 1)]):
                start = 160 + i*10
                lines.append("RemoteApp recovery "+json.dumps(dict(
                    id=str(i), phase="start", time=start, detected=start, cause=cause)))
                if seconds is not None:
                    lines.append("RemoteApp recovery "+json.dumps(dict(
                        id=str(i), phase="present", time=start+seconds)))
            log.write_text("\n".join(lines))
            paths = compare([read_pair(source, log)])["paths"]
            self.assertEqual(paths["software"]["recoveryByCause"], {})
            self.assertEqual(paths["hardware"]["recoveryByCause"], {
                "decode": dict(attempts=2, missing=0, slow=1, worstMS=3000),
                "connection": dict(attempts=1, missing=1, slow=0, worstMS=None),
                "ended": dict(attempts=1, missing=0, slow=0, worstMS=1000)})
            log.write_text("\n".join(lines).replace('"decode"', '"invalid"'))
            with self.assertRaisesRegex(ValueError, "recovery cause"):
                read_pair(source, log)

    def test_read_logs(self):
        with tempfile.TemporaryDirectory() as root:
            source, log = Path(root)/"source.json", Path(root)/"mac.log"
            for name, prefix in (("native","Native RAIL marker "),("hardware","RemoteApp marker ")):
                row = pair(1,name)
                source.write_text(json.dumps(row[0]),encoding="utf-8-sig")
                line = prefix+json.dumps(row[2])+"\n"
                log.write_text("other output\n"+line,encoding="utf-8")
                self.assertEqual(read_pair(source,log),row)
                log.write_text(line*2,encoding="utf-8")
                with self.assertRaises(ValueError):
                    read_pair(source,log)


if __name__ == "__main__":
    unittest.main()
