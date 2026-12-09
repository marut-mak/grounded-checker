# Adds the frty2/Assure idea: needs_review flag, Assure case, tests, README section.
# Run inside D:\grounded-checker
$ErrorActionPreference = "Stop"
if (-not (Test-Path .\grounded_checker\checker.py)) { throw "Run this inside D:\grounded-checker" }
$utf8 = New-Object System.Text.UTF8Encoding($false)

[IO.File]::WriteAllText("$PWD/README.md", @'
# Grounded or not

A small checker that takes a **reference document** and an **AI answer**, splits the answer into claims (sentences), and gives each claim a verdict:

| Verdict | Meaning |
|---|---|
| SUPPORTED | Most content words appear in one reference sentence, numbers match, negation agrees |
| PARTIAL | Some of the claim is backed, some is added |
| CONTRADICTED | Same topic as a reference sentence, but a number changed or a "not" was added/dropped |
| UNSUPPORTED | The reference doesn't back it |

Every claim and every report also gets a `needs_review` flag: only a clear SUPPORTED passes on its own; everything else goes to a person.

It can also flag **required facts the answer left out** (`required_facts` in a case file).

No dependencies, no API keys. Python 3.9+.

## Run

On Windows, use `py` instead of `python` if `python` is not found.

```bash
python -m grounded_checker --all          # run every example case
python -m unittest -v                     # run the tests
python -m grounded_checker --case cases/partial.json --json
python -m grounded_checker --reference ref.txt --answer answer.txt
```

## Cases (`cases/`)

All use the same returns policy as the reference.

- `supported.json` - answer restates the policy
- `unsupported.json` - answer invents a lifetime warranty
- `partial.json` - free return shipping (true) + prepaid courier pickup (invented)
- `contradicts.json` - 60 days instead of 30; says sale items can be returned
- `off_topic.json` - talks about headquarters
- `missing_fact.json` - correct, but leaves out "sale items are final sale"
- `assure.json` - reference written from the public frty2 Assure page; includes two trick claims (see below)

Each case holds its expected verdicts, and `tests/test_checker.py` checks them all.

## How it works

1. Split reference and answer into sentences.
2. Reduce each sentence to content words (lower-case, stopwords removed, crude suffix stemming, "thirty" -> "30").
3. For each claim, find the reference sentence with the highest share of the claim's content words.
4. If that overlap is high enough to be the same topic, check numbers and negation -> CONTRADICTED on mismatch.
5. Otherwise score >= 0.75 -> SUPPORTED, >= 0.40 -> PARTIAL, else UNSUPPORTED.

## Where it gets it wrong

- **Paraphrase and synonyms**: "money back" vs "refund" scores low, so a true claim can come out UNSUPPORTED.
- **Claims spread over two sentences** of the reference are compared to one sentence at a time.
- **Negation is a word check**: "only non-sale items" vs "sale items cannot be returned" can confuse it; double negatives too.
- **One sentence = one claim**: "free shipping and a lifetime warranty" is one PARTIAL instead of one SUPPORTED + one UNSUPPORTED.
- **Wording, not meaning, in the Assure case**: "must install an app" vs "nothing to install" and "photos are kept in the United States" (photos are in Mumbai; only the AI voice is in the US) both come out PARTIAL instead of CONTRADICTED. The test records what the checker does today, and `known_misses` in `cases/assure.json` says what it should do. Both still get `needs_review`, so neither would pass silently.
- Thresholds are hand-picked on seven cases.

## One thing I'd change

Swap word overlap for an NLI model (entailment / contradiction / neutral) run locally, keeping the number and negation checks as hard guards on top, and split compound sentences into atomic claims before checking. Then grow the case set with real support-bot answers and tune thresholds against it.

## Idea for frty2: the same rule for Assure

Assure's public page says only what the camera showed counts as evidence, and what the AI says or the person claims counts for nothing. Anything doubtful goes to a human reviewer. This checker applies that rule to text: a claim counts only if the reference shows it, and anything not clearly supported is flagged with `needs_review`.

Where I'd use it (my proposal, not how Assure works today):

- **Check the AI's words on the call.** Before the AI tells someone on site "your certificate passes" or explains a rule, check the sentence against the customer's rule list. If it isn't supported, the AI doesn't say it, and the call is flagged.
- **Check the report against the evidence.** Every line in the per-call PDF should trace back to a frozen frame's result or a form answer. A line that doesn't is held for the reviewer, with the evidence it was checked against.
- **Same queue, more evidence.** The reviewer sees the claim, its verdict and the closest reference sentence, the same way they already see the photo and the short clip.
- **For Academy and WAWM**: run the tutor's or assistant's answer against the course or policy text before it is sent.

The Assure case shows where this would need more than word overlap. Facts that sit next to each other (photos in Mumbai, voice in the US) are the easiest for a model to mix up and the hardest for a word-overlap check to catch, which is why I'd add an entailment model for production and keep the human review step.
'@, $utf8)

[IO.File]::WriteAllText("$PWD/grounded_checker/checker.py", @'
"""Grounded-or-not checker.

Splits an AI answer into claims (sentences) and checks each one against a
reference document using simple, deterministic rules:

  SUPPORTED     - most content words appear in one reference sentence,
                  numbers match and the negation agrees
  PARTIAL       - some of the claim is backed, some is not
  CONTRADICTED  - the claim talks about the same thing as a reference
                  sentence but flips the negation or changes a number
  UNSUPPORTED   - the reference does not back the claim
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

SUPPORTED = "SUPPORTED"
PARTIAL = "PARTIAL"
CONTRADICTED = "CONTRADICTED"
UNSUPPORTED = "UNSUPPORTED"

STOPWORDS = {
    "a", "an", "the", "and", "or", "but", "if", "of", "to", "in", "on", "at",
    "for", "by", "with", "from", "as", "is", "are", "was", "were", "be", "been",
    "being", "it", "its", "this", "that", "these", "those", "you", "your",
    "we", "our", "they", "their", "can", "will", "would", "should", "may",
    "might", "must", "do", "does", "did", "have", "has", "had", "also", "any",
    "all", "so", "than", "then", "there", "here", "which", "who", "what",
    "when", "where", "how", "up", "out", "about", "into", "per", "i", "me",
    "my", "us", "yes", "just", "please", "within",
}
NEGATIONS = {"no", "not", "never", "cannot", "cant", "dont", "doesnt",
             "isnt", "arent", "wont", "without", "none", "non"}

SUPPORT_THRESHOLD = 0.75   # share of claim content words found
PARTIAL_THRESHOLD = 0.40
TOPIC_THRESHOLD = 0.50     # overlap needed before we call it a contradiction

_NUMBER_WORDS = {"one": "1", "two": "2", "three": "3", "four": "4",
                 "five": "5", "six": "6", "seven": "7", "eight": "8",
                 "nine": "9", "ten": "10", "fourteen": "14", "thirty": "30"}


@dataclass
class ClaimResult:
    claim: str
    verdict: str
    score: float
    evidence: str | None
    reason: str
    needs_review: bool = False

    def __post_init__(self):
        # Like a human review queue: only a clear SUPPORTED passes on its own.
        self.needs_review = self.verdict != SUPPORTED


@dataclass
class Report:
    claims: list[ClaimResult]
    missing_required: list[str] = field(default_factory=list)

    def to_dict(self) -> dict:
        return {
            "claims": [c.__dict__ for c in self.claims],
            "missing_required": self.missing_required,
            "needs_review": self.needs_review,
        }

    @property
    def needs_review(self) -> bool:
        return bool(self.missing_required) or any(c.needs_review for c in self.claims)


def split_sentences(text: str) -> list[str]:
    parts = re.split(r"(?<=[.!?])\s+|\n+", text.strip())
    return [p.strip() for p in parts if len(p.strip()) > 2]


def _stem(word: str) -> str:
    for suffix in ("ing", "ed", "es", "s"):
        if word.endswith(suffix) and len(word) - len(suffix) >= 3:
            return word[: -len(suffix)]
    return word


def _tokens(text: str) -> list[str]:
    text = text.lower().replace("'", "")
    return re.findall(r"[a-z]+|\d+(?:\.\d+)?", text)


def content_words(text: str) -> set[str]:
    out = set()
    for t in _tokens(text):
        t = _NUMBER_WORDS.get(t, t)
        if t in STOPWORDS or t in NEGATIONS:
            continue
        out.add(t if t[0].isdigit() else _stem(t))
    return out


def numbers(text: str) -> set[str]:
    found = set(re.findall(r"\d+(?:\.\d+)?", text))
    found |= {_NUMBER_WORDS[t] for t in _tokens(text) if t in _NUMBER_WORDS}
    return found


def is_negated(text: str) -> bool:
    return any(t in NEGATIONS for t in _tokens(text))


def check_claim(claim: str, ref_sentences: list[str]) -> ClaimResult:
    words = content_words(claim)
    if not words:
        return ClaimResult(claim, UNSUPPORTED, 0.0, None, "no content words")

    best, best_score = None, 0.0
    for sent in ref_sentences:
        score = len(words & content_words(sent)) / len(words)
        if score > best_score:
            best, best_score = sent, score

    claim_nums = numbers(claim)
    if best is not None and best_score >= TOPIC_THRESHOLD:
        ref_nums = numbers(best)
        if claim_nums and ref_nums and not claim_nums <= ref_nums:
            return ClaimResult(claim, CONTRADICTED, best_score, best,
                               f"numbers differ: answer {sorted(claim_nums)} "
                               f"vs reference {sorted(ref_nums)}")
        if is_negated(claim) != is_negated(best):
            return ClaimResult(claim, CONTRADICTED, best_score, best,
                               "negation flips the reference")

    all_ref_nums = set().union(*(numbers(s) for s in ref_sentences)) if ref_sentences else set()
    unbacked_nums = claim_nums - all_ref_nums

    if best_score >= SUPPORT_THRESHOLD and not unbacked_nums:
        return ClaimResult(claim, SUPPORTED, best_score, best,
                           "content words and numbers found in reference")
    if best_score >= PARTIAL_THRESHOLD:
        missing = sorted(words - content_words(best or ""))
        return ClaimResult(claim, PARTIAL, best_score, best,
                           f"not in reference: {', '.join(missing)}")
    return ClaimResult(claim, UNSUPPORTED, best_score, best,
                       "reference does not mention this")


def check(reference: str, answer: str,
          required_facts: list[str] | None = None) -> Report:
    ref_sentences = split_sentences(reference)
    results = [check_claim(c, ref_sentences) for c in split_sentences(answer)]

    missing = []
    answer_words = content_words(answer)
    for fact in required_facts or []:
        fw = content_words(fact)
        if fw and len(fw & answer_words) / len(fw) < SUPPORT_THRESHOLD:
            missing.append(fact)
    return Report(results, missing)
'@, $utf8)

[IO.File]::WriteAllText("$PWD/grounded_checker/__main__.py", @'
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
'@, $utf8)

[IO.File]::WriteAllText("$PWD/tests/test_checker.py", @'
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
'@, $utf8)

[IO.File]::WriteAllText("$PWD/cases/assure.json", @'
{
  "name": "frty2 Assure (reference written from the public Assure page)",
  "reference": "Assure is an AI inspector that works over a video call. The person on site opens a link in their phone browser, with nothing to install. Before the call starts, the phone location is checked against the place on record, by default within 50 metres. The AI speaks one of 15 languages, with captions. Only what the camera showed is evidence; what the AI says and what the person claims count for nothing. Anything that fails, looks like trickery or is unclear goes to a human reviewer with its photo and a short clip. Photos are kept on Google Cloud in Mumbai, India. The AI voice runs on a model hosted in the United States. It works from about 0.3 Mbps upload. An average call takes about 6 minutes.",
  "answer": "The AI speaks 15 languages, with captions. An average call takes about 10 minutes. The person must install an app before the call. Photos are kept in the United States. Unclear cases go to a human reviewer with a photo and a short clip. Assure can also detect fake signatures on paper documents.",
  "expected": [
    "SUPPORTED",
    "CONTRADICTED",
    "PARTIAL",
    "PARTIAL",
    "SUPPORTED",
    "UNSUPPORTED"
  ],
  "known_misses": {
    "The person must install an app before the call.": "should be CONTRADICTED: reference says 'nothing to install' (no plain 'not' word)",
    "Photos are kept in the United States.": "should be CONTRADICTED: photos are in Mumbai, only the AI voice is in the US"
  }
}
'@, $utf8)

$Py = $null
foreach ($cand in @("python", "py")) {
    try { & $cand --version *> $null; if ($LASTEXITCODE -eq 0) { $Py = $cand; break } } catch {}
}
if (-not $Py) { throw "Python not found" }
& $Py -m unittest -v
if ($LASTEXITCODE -ne 0) { throw "Tests failed - not committing." }
& $Py -m grounded_checker --case cases/assure.json
git add .
git commit -m "Add needs_review flag, Assure case and frty2 idea note"
git push
