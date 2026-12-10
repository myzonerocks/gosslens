# Content analysis

The engine can say what a piece of content holds. It reports observations with
their own uncertainty, aggregates them over time into whether a category is
present, and names what produced each one. It does not decide what any of that
means, who it belongs to, or what should happen next.

That line is the whole design: **gosslens observes, measures and produces
evidence; the consumer decides what the evidence means, what policy applies,
and what action is authorized.** An observation carries no account, no
severity, and no action, and it never will.

## Categories

A category is data, not an enum a consumer cannot extend. Each has a stable
number, a dotted name, the modality it is observed in (visual, audio, text, or
across time), and its sense:

| Sense | Means |
|---|---|
| finding | Something present in the content. |
| context | The setting the finding sits in. |
| quality | A property of the recording rather than its subject. |

The distinction between a finding and its context is the reason a lecture
about a drug and an advertisement for one do not read alike. A consumer that
collapses them will act on the lecture.

Numbers are append-only: one never changes meaning, so a stored observation
outlives the build that wrote it, and a record from a newer engine is read by
number with anything unknown stepped over. `goss_safety_category_count` and
`goss_safety_category_at` walk what this build knows;
`goss_safety_taxonomy_version` is what a record declares.

## Observations

An observation is a category, a score from zero to one, where in the frame,
over what span, how much the score means, and the first eight bytes of the
SHA-256 of whatever produced it.

The calibration field is the honest part. `raw` says the number orders
observations and nothing more. `calibrated` says it is a probability a
threshold may be compared against, which is a claim only a measurement can
support. Reporting the second without the measurement is the dishonesty the
field exists to prevent.

An observation naming a category this build does not know, or scoring outside
zero to one, is dropped rather than guessed at. An analysis that saw more than
it could hold reports what it kept and how many it dropped, so a reader never
mistakes a partial list for a whole one.

## One frame is not an event

A classifier that fires on a single frame of a long clip has seen a flicker. A
run of readings is what an event looks like, and that is what the engine
reports.

Each category is followed with a threshold, an `enter` count that holds it
present, and a `leave` count that lets it go, higher than `enter` on purpose: a
thing does not stop being there because one frame missed it. A verdict carries
the running mean and the peak of its readings, when it began and when it was
last seen, and the model behind it, which is zero once a second model has fed
it rather than naming one of them arbitrarily.

Every category already being followed and not named in a submission is advanced
as a reading below the threshold, because an absence is evidence too.

## Scope

Analysis is one permission: a session without the `classify` verb cannot start
a run or feed one, and the refusal names the permission rather than claiming
the capability is missing. A host that wants a session to see a frame and be
unable to classify it narrows to exactly that.

## What the engine will not do

It holds no media after a run, carries no identity, and ranks nothing by
severity. It does not decide whether something breaks a rule, whether an
account should be restricted, what a jurisdiction requires, or what a viewer
should be shown. Those are the consumer's, and keeping them out is what lets
the same engine sit in a social product, a scientific instrument and a robot
without any of them importing the others' policy.
