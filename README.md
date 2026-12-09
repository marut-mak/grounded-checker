# Grounded or not

A small checker that takes a **reference document** and an **AI answer**, splits the answer into claims (sentences), and gives each claim a verdict:

| Verdict | Meaning |
|---|---|
| SUPPORTED | Most content words appear in one reference sentence, numbers match, negation agrees |
| PARTIAL | Some of the claim is backed, some is added |
| CONTRADICTED | Same topic as a reference sentence, but a number changed or a "not" was added/dropped |
| UNSUPPORTED | The reference doesn't back it |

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
- Thresholds are hand-picked on six cases.

## One thing I'd change

Swap word overlap for an NLI model (entailment / contradiction / neutral) run locally, keeping the number and negation checks as hard guards on top, and split compound sentences into atomic claims before checking. Then grow the case set with real support-bot answers and tune thresholds against it.