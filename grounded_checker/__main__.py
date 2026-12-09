"""CLI: python -m grounded_checker --reference ref.txt --answer ans.txt
       python -m grounded_checker --case cases/supported.json
       python -m grounded_checker --all"""
import argparse
import json
import sys
from pathlib import Path

from .checker import check

CASES_DIR = Path(__file__).resolve().parent.parent / "cases"


def print_report(name, report):
    print(f"\n=== {name} ===")
    for c in report.claims:
        print(f"[{c.verdict:<12}] {c.claim}")
        print(f"    score={c.score:.2f}  {c.reason}")
    for fact in report.missing_required:
        print(f"[MISSING     ] {fact}")
    status = "SEND TO HUMAN REVIEW" if report.needs_review else "AUTO-PASS"
    print(f"--> {status}")


def run_case(path):
    case = json.loads(Path(path).read_text(encoding="utf-8"))
    report = check(case["reference"], case["answer"], case.get("required_facts"))
    return case, report


def main(argv=None):
    p = argparse.ArgumentParser(description="Check if an AI answer is grounded in a reference.")
    p.add_argument("--reference", help="path to reference text file")
    p.add_argument("--answer", help="path to answer text file")
    p.add_argument("--case", help="path to a case JSON file")
    p.add_argument("--all", action="store_true", help="run every case in cases/")
    p.add_argument("--json", action="store_true", help="print JSON instead of text")
    a = p.parse_args(argv)

    if a.all:
        for path in sorted(CASES_DIR.glob("*.json")):
            case, report = run_case(path)
            print_report(case.get("name", path.stem), report)
        return 0
    if a.case:
        case, report = run_case(a.case)
        name = case.get("name", a.case)
    elif a.reference and a.answer:
        report = check(Path(a.reference).read_text(encoding="utf-8"),
                       Path(a.answer).read_text(encoding="utf-8"))
        name = "answer"
    else:
        p.error("give --reference and --answer, or --case, or --all")

    if a.json:
        print(json.dumps(report.to_dict(), indent=2))
    else:
        print_report(name, report)
    return 0


if __name__ == "__main__":
    sys.exit(main())