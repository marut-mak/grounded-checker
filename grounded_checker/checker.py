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