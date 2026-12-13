import unittest

from agent_echo import summarize


class EchoTests(unittest.TestCase):
    def test_variable_intervals(self):
        result = summarize([[0, 4, 30, 36], [50, 55, 50, 55]])
        self.assertEqual(result["responseP95"], dict(estimateMS=31, lowerMS=26, upperMS=36))
        self.assertEqual(result["responseP50"]["lowerMS"], 0)

    def test_missed(self):
        rows = [[i, i+1, i+2, i+3] for i in range(0, 76, 4)]
        rows.append([80, 81, "", ""])
        self.assertEqual(summarize(rows)["includingMissesP95"]["estimateMS"], 2)
        rows.append([90, 91, "", ""])
        self.assertIsNone(summarize(rows)["includingMissesP95"])
        self.assertIsNone(summarize(rows[-1:])["responseP95"])

    def test_invalid(self):
        for rows in ([], [[0, 1, "", 3]], [[0, 1, 2, "inf"]], [[2, 3, 0, 1]],
                     [[0, 1, 2, 3], [2, 3, 4, 5]]):
            with self.assertRaises(ValueError):
                summarize(rows)


if __name__ == "__main__":
    unittest.main()
