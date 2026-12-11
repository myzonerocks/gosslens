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

## Running a classifier

A host attaches a visual classifier to an open run and declares what its
outputs mean: the input size and normalisation, which tensor and index the
scores start at, how the outputs are read, and the category each one reports.
The engine then feeds the camera to it, reads whatever it last published, and
turns those numbers into observations that aggregate exactly as a host's own
would.

The mapping is the host's because only whoever trained a net knows what its
outputs say. An output mapped to no category is declared an absence and
reported as no finding at all, which is how a neutral class ends a run rather
than becoming a claim that nothing is there.

| Read as | For a net that emits |
|---|---|
| direct | probabilities already |
| logistic | independent logits, one per label |
| softmax | one distribution over its labels |

Reading a net the wrong way turns a number into a measurement it is not, so
the choice is declared rather than guessed. A binding naming an input nobody
can prepare, an output nobody can read, or a category this build does not know
is refused whole: a model that quietly reports less than the host asked for is
worse than one that does not load.

Graphic violence is the one category the engine recommends nothing for, and
the reason is a measurement rather than a preference. The candidate net names
its outputs `LABEL_0` and `LABEL_1`, no document anywhere says which is which,
and its own example code reads the same unhelpful names back. A mapping for it
would rest on a guess, and a guess that is wrong reports the opposite of the
truth and never says so.

So it was measured instead. Scored over a thousand annotated pictures the net
answered about two thirds on one output whatever it was shown, and that output
was very slightly higher on weapon-bearing scenes, which is the wrong sign for
the mapping its name would suggest. The category stays reachable for a host's
own weights; what the engine will not do is recommend a binding it cannot
justify.

For explicit imagery the engine recommends a classifier and hands out its
binding, so nobody rediscovers a preparation from a model card: a vision
transformer over a square crop under a symmetric range, whose five labels map
to the drawn, explicit and suggestive categories with the two non-sexual ones
declared absences. `goss_safety_explicit_binding` is that binding. The weights
are still the host's to fetch and licence, which is the point: a recommendation
is not a dependency.

The weights are the host's. The engine ships none here, and attaching one
needs both the `classify` and `load_model` permissions, so a session that may
see frames and classify them still cannot be handed a net it did not ask for.
`goss_session_safety_model_digest` reads the whole SHA-256 of what is attached,
against the same digest a model lock pins.

## Matching against what a host already holds

A host can hand the run a set of references and ask whether the picture in
front of the camera resembles one. A reference is a number the host chose and
a hash of a picture, and the engine learns nothing about what the number
names. `goss_safety_hash_picture` is the same function the engine matches
with, so a host enrols its own library with it rather than reimplementing one
that drifts.

The hash is the low-frequency block of a cosine transform over a sampled grid
of the picture's luma, thresholded against its own median, with the brightness
term held out. That survives rescaling, recompression and a change in
exposure. It does not survive a crop, a rotation or a redraw, and it says
nothing about whether two pictures are the same work. It finds a re-upload.

A picture carrying almost no structure is refused rather than hashed, because
every blank frame hashes alike and matching one against another would call two
walls the same work.

Text and sound match the same way. `goss_safety_hash_text` is a similarity
hash over a text's words, where changing a few words moves a few bits rather
than all of them: it finds a copy and a lightly edited copy, and it does not
find a paraphrase. `goss_safety_hash_audio` hashes one window of mono audio by
the shape of its spectrum rather than its volume, so a re-encode still
matches; one window is not a match, so a host enrols a track as a run of them
and matches the run.

A text with almost no words in it and a window of silence are refused rather
than hashed, for the same reason a blank picture is: a hash everything matches
is worse than no hash.

A hit is reported as `match.reference_visual` with the similarity as its
score, and it aggregates like any other observation, so a single frame that
resembles a reference is a flicker and a run of them is a match. What a
resemblance means for a right to publish is the consumer's: the engine reports
that two pictures look alike and how closely, and never that one is a copy of
the other or that anybody owns either.

## Categories answered by a question

Some categories have no trained classifier anyone has published under a
licence this repository accepts. Leaving them out is not the answer and neither
is pretending a weight exists, so those are answered by an image-text model
against sentences declared in the repository: a set that says the category is
present and a set that says it is not. A category's score is the closest
present sentence less the closest absent one, put on the same zero-to-one
scale every other observation uses.

The sentences are embedded once at export, so a device runs the image tower and
a dot product and carries no tokenizer. The table records the row count of the
prompt set it was built from, and a table built from a different set is refused
rather than scored against the wrong sentences: a category answered by a
question nobody asked is not a reading.

Every prompted score is raw and will stay raw until a corpus measures it.
`goss_safety_prompted_count` and `goss_safety_prompted_at` name which
categories came from a question rather than from a trained net, so a consumer
can treat them accordingly rather than having to know.

## Whether the picture is worth reading

This needs no model. Exposure, clipping, focus and how much the picture varies
at all are arithmetic over the frame the run already has, and a classifier
asked about a picture nobody can see reports noise with the same confidence it
reports a finding. An open run measures every frame it reads and reports
`quality.unusable` when the picture is too dark, too blown, too soft, or too
flat to be content.

The score is the worst reason rather than the sum of them, because a frame
ruined one way is not ruined twice over, and the calibration is raw because
this is a measurement of the recording rather than a probability about its
subject.

## What a run does not pay for

A net asked about a frame nobody can see answers noise, and a net asked again
about a scene that has not changed answers what it already answered. Both cost
milliseconds a camera does not have, so neither is asked: the cheap signals
run first and decide whether the expensive one runs at all.

Scene change is the cheapest of them, measured from the same grid the exposure
reading comes from, and reported as `temporal.scene_change` so a consumer can
localise an event to the moment it began rather than to the frame a classifier
happened to answer on.

`goss_session_safety_skipped` reports what the cascade saved, split by reason,
so a host reads the saving rather than taking it on trust.

## Removing a region

Hiding something is drawing, not deciding, so the engine draws it: a caller
names regions of an RGBA picture and a treatment, and `goss_safety_redact`
removes them in place and answers how many it removed. A fill destroys the
content, a pixelate keeps the shape of what was there, and a blur keeps its
colour and motion. None of the three can be undone from the result.

The strength is one to a hundred and scales to the region, so the same number
reads the same on a thumbnail and on a frame. Every pixel outside a region is
left bit-identical.

A region nobody can read hides nothing. That is worth stating because the
opposite convention holds elsewhere: an observation with an unset region means
the whole picture, since a classifier that read all of it said something about
all of it. Carrying that default into redaction would black out a frame because
a number arrived broken, so this validates the region instead of standing in
for it.

What should be hidden is still the consumer's. The engine will remove a region
it is told to remove and never choose one.

## Activity, which only exists over time

A still frame cannot carry an activity: a person mid-fall and a person mid-jump
are the same picture. So a clip classifier attaches alongside the others, reads
a run of frames rather than one, and reports onto the same categories. Its
binding is the sound-event shape, because a video net publishes its classes the
same scattered way.

One cheap signal applies here and one does not. A frame nobody can read is
still not worth an inference. A scene holding still is no reason to skip, since
an activity is precisely what changes over time, and skipping on stillness
would be skipping on the signal. `goss_session_safety_clip_filled` says how
much of the window has arrived, because a clip classifier says nothing until
its window fills and a host should know it is waiting rather than reading
nothing.

## Where it changed, not only that it did

A whole-frame number says a scene moved. A consumer inspecting a structure, a
shoreline or a shelf needs to know which part of it moved and by how much, so
the frame is divided into tiles and the change is reported with the region it
happened in. The tiles come off the same grid the exposure reading already
produces, so localising costs nothing the frame was not already paying.

Most of the frame moving is the camera, not a thing, and that reports no
region at all: the whole-frame reading already says the scene changed, and
pointing at a region when everything moved would be pointing at nothing.
`goss_session_safety_motion` reports how many tiles moved out of the total, so
a host can tell the two apart itself.

One detail worth knowing, because it decides what the answer means. The
reported score saturates at the same point the whole-frame one does, so a
number reads the same at both scales. Once two tiles both saturate, that score
can no longer say which moved more, and "where did it change most" is exactly
the question. So ordering compares the unsaturated difference while reporting
keeps the shared scale.

## Sound

A sound-event net attaches the same way a visual one does, with one difference
in the shape of its binding: such a net publishes hundreds of classes and a
host wants a handful scattered across them, so a mapping names an output index
per category rather than a contiguous run. A net narrower than the widest index
a binding reads is refused before a single window is fed.

Sound arrives on its own clock rather than the camera's, so a window is
submitted rather than taken from the frame path. A softmax, where a net needs
one, is taken over the whole output vector and not over the mapped subset,
because a distribution over part of a net's classes is not a distribution.

## Speech, which is a guess with a number on it

A transcript is not a sentence somebody typed. A recogniser hands over what it
thinks it heard along with how sure it is, and acting on a misheard sentence is
worse than not hearing it, so a host declares a floor and a transcript below it
produces no finding at all. A floor of exactly one admits only a recogniser
claiming certainty, which is a defensible setting and the reason the comparison
is inclusive.

What is read carries the recogniser's confidence folded into its score. The
same scam wording read at nine tenths confidence is a weaker finding than the
same words typed, because it is: one of them might not have been said.

A host also declares the languages the deployment has measured itself against.
Speech in a language outside that list is refused, and refused visibly: the run
records that the recording carried speech this engine is not measured for,
rather than returning an empty result that reads exactly like silence. An empty
list takes any tag, which is honest, and is not the same as having measured
one.

Refusal and silence are distinguishable at the call: a transcript the floor
turned away answers again rather than ok, so a caller never mistakes one for
the other.

## A translation is a longer guess

A translated transcript carries two guesses, not one: what a recogniser heard,
and what a translator made of it. They compound, so the confidence acted on is
their product. Two nine-tenths steps make an eight-tenths sentence, and a floor
of nine tenths turns that away.

That is the point rather than a flaw. A translated sentence has been through
two chances to be wrong, and reporting either half alone is the dishonesty the
calibration field exists to prevent. The engine takes both halves and does the
multiplication, so a host reads the product rather than multiplying it itself
and perhaps not; `goss_safety_compound_confidence` is that arithmetic on its
own for a host that wants it before deciding whether to submit at all.

The language that matters is the one translated into, because that is the
language of the sentence being read. A deployment that has measured itself
against English reads an English translation of Swahili speech, and refuses
Swahili speech directly, which is the correct way round.

## Text, with no camera

Text reaches a run directly. Two things happen to it, and the first matters
more than it sounds: it is normalised, because obfuscated text is how a filter
is walked past. Zero-width characters are dropped, digits and symbols standing
in for letters are restored, runs collapse, everything lower-cases. The folding
is crude on purpose and the same crudeness on both sides of any comparison, so
`FR33 M0N3Y` and `free money` reach a classifier as one sentence.
`goss_safety_normalise_text` is that folding, for a host feeding its own
classifier.

Then the patterns run. A pattern is not a model, so what it reports is what it
matched and nothing more: a scam read as a shape rather than a word, which
takes urgency and a way to pay and a reason to hurry together, since no single
list decides it; a way to reach a person; and something that looks like a
secret, found by its shape because a long run mixing cases and digits with no
spaces is what a key looks like and what a word never is.

Two of the patterns earn more confidence than the rest, and it is worth
saying why. A card number is found by the checksum every payment card prints
on itself: sixteen digits is a coincidence, sixteen digits that satisfy that
checksum is not. And a travel document's machine-readable band, a long run of
capitals padded with angle brackets, looks like nothing else anybody writes.
Those are patterns that cannot be stumbled into, which is a different thing
from a word list that can.

The word list for a document needs two of its words together, because one is
ordinary prose: a sentence can mention a date of birth without being a
passport.

Every one of these is raw. A match is not a probability until a corpus says
what it is, and the categories that need judgement wait for weights rather
than being guessed at here.

## Scope

Analysis is one permission: a session without the `classify` verb cannot start
a run or feed one, and the refusal names the permission rather than claiming
the capability is missing. A host that wants a session to see a frame and be
unable to classify it narrows to exactly that.

## What may call itself calibrated

Nothing, today, and that is recorded rather than hidden. A score is calibrated
when a measurement says what it means, so the engine carries the list of
measurements and holds every claim to it. The list is empty: no corpus has
been run, so every reading this engine produces is raw.

That is enforced rather than documented. A binding that sets its calibration
to calibrated for a category with no measured row is refused at attach, which
means a host cannot label its own guess a probability even by accident.
`goss_safety_calibrated` answers what the measurement behind a claim was, and
answers that none exists for every category this engine knows.

A row is a category, the language it was measured in, the digest of the corpus
it was measured against, the threshold it was taken at, and both halves of the
result: the share of annotated positives found, and the share of negatives
called positive. One of those halves alone can be made to look like anything,
which is why neither has a default and a row without a corpus digest is not a
measurement.

## Validation

What any of these readings is worth is a separate question from whether they
exist, and [VALIDATION.md](VALIDATION.md) is that question: what a measurement
has to be before it counts as one, why the share of positives found is not a
measurement on its own, and what else has to be measured before a capability
is advertised rather than merely shipped.

## What the engine will not do

It holds no media after a run, carries no identity, and ranks nothing by
severity. It does not decide whether something breaks a rule, whether an
account should be restricted, what a jurisdiction requires, or what a viewer
should be shown. Those are the consumer's, and keeping them out is what lets
the same engine sit in a social product, a scientific instrument and a robot
without any of them importing the others' policy.
