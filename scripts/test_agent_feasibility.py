import unittest
from agent_feasibility import LOADS, summarize


class Evidence(unittest.TestCase):
    def setUp(self):
        self.rows = []
        for hz in LOADS:
            for _ in range(3):
                n = hz * 60
                self.rows.append(dict(targetFPS=hz, startQPC100ns=len(self.rows)*620000000,
                                      session=4, captured=n, submitted=n, converted=n,
                                      encoded=n, encodedBytes=n*500, recordedFrames=0,
                                      unmatched=0, invalidMarkers=0, mode="hardware",
                                      seconds=60, width=1920, height=1080))

    def test_thresholds(self):
        for rate, expected in [(119.5, 120), (119.49, 60), (59.5, 60), (59.49, None)]:
            for row in self.rows:
                row["encoded"] = min(row["captured"], int(rate*60))
            self.assertEqual(summarize(self.rows)["candidate"], expected)

    def test_trial_resources_and_pacing(self):
        self.rows[0].update(longIntervalRatio=.02, encodeLongRatio=.01,
                            probeResources=[dict(seconds=t, residentBytes=5000+t, cpuSeconds=t*1.25)
                                            for t in range(0,60,5)],
                            gpuSamples=[dict(seconds=t, system=[50,35,None], probe=[30,20,None])
                                        for t in range(5,60,5)])
        first, second, _ = summarize(self.rows)["loads"][0]["runs"]
        self.assertEqual(first["probeResources"]["meanCPUPercent"], 125)
        self.assertEqual(first["gpu"]["probe"]["videoEncode"]["meanPercent"], 20)
        self.assertEqual(first["captureLongIntervalRatio"], .02)
        self.assertEqual(first["encodeLongIntervalRatio"], .01)
        self.assertEqual(first["encodedMbps"], .12)
        self.assertIsNone(second["gpu"])
        self.assertIsNone(second["probeResources"])
        for invalid in (-1, 2, True, float("nan")):
            self.rows[1]["encodeLongRatio"] = invalid
            with self.assertRaisesRegex(ValueError, "encodeLongRatio"):
                summarize(self.rows)

    def test_distinguishes_insufficient_source_from_pipeline_limit(self):
        for row in self.rows[6:]:
            row["submitted"] = 7169
        result = summarize(self.rows)
        self.assertEqual(result["candidate"], 60)
        self.assertEqual(result["tiers"][1]["status"], "insufficientSource")
        for row in self.rows[9:]:
            row.update(submitted=8640, captured=7200, converted=7169, encoded=7168)
        tier = summarize(self.rows)["tiers"][1]
        self.assertEqual(tier["status"], "belowTarget")
        self.assertEqual(tier["drivenLoads"], [144])
        self.assertEqual([f["firstBelowTarget"] for f in tier["failures"]], ["submitted", "converted"])
        for row in self.rows[9:]:
            row.update(converted=7200, encoded=7170)
        self.assertEqual(summarize(self.rows)["tiers"][1]["passingLoads"], [144])

    def test_policy_must_match_across_loads(self):
        self.assertFalse(summarize(self.rows)["policyKnown"])
        current = dict(DWMFRAMEINTERVAL="absent", gpuPolicy=0)
        adjusted = dict(DWMFRAMEINTERVAL=15, gpuPolicy=1)
        for row in self.rows:
            row.update(policyStart=current, policyEnd=current)
        self.assertTrue(summarize(self.rows)["policyKnown"])
        self.rows[-1]["policyEnd"] = adjusted
        with self.assertRaisesRegex(ValueError, "changed during"):
            summarize(self.rows)
        self.rows[-1]["policyStart"] = adjusted
        with self.assertRaisesRegex(ValueError, "differs between"):
            summarize(self.rows)

    def test_weakest_run(self):
        for stage in ("submitted", "captured", "converted", "encoded"):
            rows = [row.copy() for row in self.rows]
            for i in (6, 9):
                rows[i][stage] = 7169
            self.assertEqual(summarize(rows)["candidate"], 60)

    def test_invalid(self):
        for change in (dict(mode="software"), dict(session=5), dict(invalidMarkers=1),
                       dict(recordedFrames=1), dict(startQPC100ns=0), dict(seconds=59),
                       dict(unmatched=1), dict(encoded=True)):
            with self.assertRaises(ValueError):
                summarize(self.rows[:-1] + [dict(self.rows[-1], **change)])
        with self.assertRaises(ValueError):
            summarize(self.rows[:-1])

    def test_dxgi_is_an_independent_path(self):
        direct = [dict(row,mode="dxgi") for row in self.rows]
        self.assertEqual(summarize(direct)["candidate"],120)
        with self.assertRaises(ValueError):
            summarize(direct[:-1]+self.rows[-1:])

    def test_probe_marker_bounds(self):
        for row in self.rows:
            start = row["startQPC100ns"]
            row.update(firstSubmittedMarker=121,lastSubmittedMarker=120+row["submitted"],
                       firstSubmitQPC100ns=start,lastSubmitQPC100ns=start+599999999,
                       firstCapturedMarker=120,lastCapturedMarker=120+row["captured"])
        self.assertEqual(summarize(self.rows)["candidate"],120)
        for change in (dict(firstSubmittedMarker=122),dict(firstCapturedMarker=122),
                       dict(lastSubmitQPC100ns=600000000),dict(firstSubmitQPC100ns=-1),
                       dict(lastCapturedMarker=True)):
            with self.assertRaises(ValueError):
                summarize([dict(self.rows[0],**change)]+self.rows[1:])
        del self.rows[0]["lastSubmittedMarker"]
        with self.assertRaises(ValueError):
            summarize(self.rows)


if __name__ == "__main__":
    unittest.main()
