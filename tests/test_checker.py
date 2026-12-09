import json
import unittest
from pathlib import Path

from grounded_checker import check

CASES = Path(__file__).resolve().parent.parent / "cases"


class TestCases(unittest.TestCase):
    def test_every_case_matches_expected(self):
        files = sorted(CASES.glob("*.json"))
        self.assertGreaterEqual(len(files), 3)
        for path in files:
            case = json.loads(path.read_text(encoding="utf-8"))
            with self.subTest(case=path.stem):
                report = check(case["reference"], case["answer"], case.get("required_facts"))
                self.assertEqual([c.verdict for c in report.claims], case["expected"])
                self.assertEqual(report.missing_required, case.get("expected_missing", []))


class TestRules(unittest.TestCase):
    REF = "Refunds take 5 business days. Gift cards are not refundable."

    def test_changed_number_is_contradiction(self):
        self.assertEqual(check(self.REF, "Refunds take 10 business days.").claims[0].verdict, "CONTRADICTED")

    def test_dropped_negation_is_contradiction(self):
        self.assertEqual(check(self.REF, "Gift cards are refundable.").claims[0].verdict, "CONTRADICTED")

    def test_empty_answer_has_no_claims(self):
        self.assertEqual(check(self.REF, "").claims, [])


class TestNeedsReview(unittest.TestCase):
    REF = "Refunds take 5 business days."

    def test_supported_answer_auto_passes(self):
        self.assertFalse(check(self.REF, "Refunds take 5 business days.").needs_review)

    def test_doubtful_answer_goes_to_review(self):
        report = check(self.REF, "Refunds take 5 business days. We also give free gifts.")
        self.assertTrue(report.needs_review)
        self.assertEqual([c.needs_review for c in report.claims], [False, True])

    def test_missing_required_fact_goes_to_review(self):
        report = check(self.REF, "Refunds take 5 business days.", ["Gift cards are not refundable"])
        self.assertTrue(report.needs_review)


if __name__ == "__main__":
    unittest.main()