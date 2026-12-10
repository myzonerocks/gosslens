# Validation

Nothing this engine reports is calibrated. Every reading is raw, which means
the number orders observations and says nothing about how often it is right.
That is the honest state and it is enforced rather than written down: a
binding that labels its own output a probability is refused when it attaches,
and the op that answers what a claim rests on answers that nothing does, for
every category.

This document is how that changes.

## What a measurement is

A row, and a row is five things together:

| Part | Why it is required |
|---|---|
| The category | A measurement of one thing says nothing about another. |
| The language | True of a sentence, not of a picture, so a picture's row leaves it empty rather than pretending. |
| The corpus digest | A claim names the data it rests on. A changed corpus is a different row. |
| The threshold | A rate without the threshold it was taken at is not a rate. |
| Both halves of the result | The share of annotated positives found, and the share of negatives called positive. |

The last one is the one that gets dropped, so it is the one worth stating. The
share of positives found can be made to look like anything by moving the
threshold until it does. Reported alone it is not a measurement, it is a
decision about what to show.

## What is reported, and what is not

A measurement produces a curve: both halves at every threshold. The engine
carries one row per category, at a threshold where the two halves cross, and
that row is a default rather than an answer. A consumer reads the curve and
picks the threshold its own use can afford, because the cost of a false
positive is the consumer's to weigh and nobody else's.

A category with too few annotated positives is reported as not measured. A
rate computed over a handful of examples is a number with no interval around
it, and publishing one is worse than publishing nothing, because nothing
cannot be mistaken for knowledge.

## What else has to be measured

Accuracy is the easiest of these and the least interesting.

- **False positives broken out**, not aggregated. An aggregate hides exactly
  the failure that matters: a capability can be accurate overall and wrong
  about one group of people, and the aggregate will not say so.
- **Robustness**, against the same corpus recompressed, rescaled, rotated, and
  with the obfuscations the text normaliser folds. A score that survives only
  clean input is reported as a score on clean input.
- **Presentation attacks**, for anything a person could hold up to a camera to
  defeat.
- **Device performance**: time per inference and peak resident set on the
  smallest target. A capability that cannot run inside a frame budget is not a
  capability, it is a demonstration.
- **ABI compatibility**: every struct's size against the baseline, so a
  consumer built against an older header is never handed a short buffer.

## The rule

A reading may call itself calibrated only where a row exists for it. Until
then it is raw, and raw is not a disclaimer: it is the accurate description of
a number nobody has checked.

The recipes are in `tools/models/`: `openimages_set.py` builds a labelled set
from permissively licensed sources with each image's own attribution beside
it, `measure_calibration.py` turns a run over that set into rows, and `pin.py`
records a model by the digest it actually had rather than by a tag somebody
can move.
