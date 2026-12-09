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
## How I built it (AI tools)

The brief suggests Codex. I don't have a Codex subscription, so I used Claude as the coding assistant instead, the same way: brief in, plan, push back, check.

- **Plan:** asked for a deterministic checker (no paid API, one command), per the brief. I kept it to the Python standard library so reviewers need nothing installed.
- **What I checked myself:** ran the tests and every case locally on Windows, and read each verdict against the reference by hand.
- **Problems found while checking, and fixed:**
  - The first test run said "NO TESTS RAN": `tests/` was missing `__init__.py`, so discovery skipped it.
  - `python` was not found on my Windows machine (Store alias); the setup now falls back to `py`.
  - The README came out with garbled characters (non-ASCII written by Windows PowerShell 5.1); I made all files ASCII and fixed the README.
- **Where I didn't accept a "pass":** the Assure case has two claims the checker gets wrong (PARTIAL instead of CONTRADICTED). I kept them in, recorded them as `known_misses`, and wrote them up instead of tuning thresholds until they passed.
- **What I'd do with more time:** split compound sentences into separate claims, and add a local entailment model, keeping the number and negation checks as hard guards.