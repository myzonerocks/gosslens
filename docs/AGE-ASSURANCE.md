# Age assurance

The engine can tell a host, from the face in front of the camera, whether a
person is likely to be above or below an age, and whether that face is a live
person rather than a picture of one. It answers per threshold with one of three
words, pass, inconclusive or fail, and it keeps nothing about the face once the
run is over. What a host does with the answer is the host's policy; the engine
decides nothing about accounts, features or law.

This is one capability on the same rail as the rest of the engine: the face
tracker gives the geometry, the model rail runs the nets, and the C ABI hands
numbers out. See [API.md](API.md) for the calls on every SDK.

## A run

A run is started on a session whose face tracker is on, or that the host feeds
faces into through `submitFaces`. From then on every tracked frame feeds it,
and a host reads where it stands to prompt the person:

1. **Quality.** The run waits until one face is in view, large enough, sharp
   enough, lit and facing the camera. Each failing condition is a flag the host
   can turn into a hint ("move closer", "find some light").
2. **Challenges.** The run asks for movements in the order the host chose:
   blink, turn left, turn right, smile, nod. A turn or nod is judged from where
   the head rested when the challenge began, not from a fixed zero. Each
   challenge has a frame budget; one that runs out leaves liveness inconclusive.
3. **Estimating.** Estimates from the age model are collected on good frames,
   challenge frames included, and the median over the configured window is the
   estimate. The run is done once the window is full or the budget is spent.

The models read every few tracked frames, not every frame: a worker keeps only
the newest frame it was handed, and a net asked on every frame starves the one
beside it and the battery under both. The run's `infer_every` sets the stride.

A face that never moves across the still window is a picture, whatever the
model thinks of it, and liveness fails with that reason. A face that leaves
for a whole budget fails as lost.

## Thresholds and the margin

Each threshold is an age in years. The outcome is pass when the estimate minus
the margin clears it, fail when the estimate plus the margin falls short, and
inconclusive between. The margin is the host's, or when the host gives none,
the attached model's own stated error, and never less than a year. An estimate
is a measurement with an error bar, and the outcome says so rather than
rounding it to a verdict.

A run with no estimate yet answers inconclusive on every threshold.

## Liveness

Liveness has its own outcome and reason, kept apart from the age outcomes: a
failed liveness says the attempt could not be trusted, not that the person is
young. The reasons are the challenges being met, a still picture, a budget
running out, a passive score reading as a spoof, the face being lost, or
liveness never having been asked for.

The challenges are built in and need no model. A passive liveness model can be
attached as well: it scores the face region every frame, and a run whose
scores mostly fall below the floor fails as a spoof even when the challenges
were met.

## Models

The age model and the liveness model are both bring-your-own slots: TFLite or
ONNX bytes, loaded under the same bounds an authored lens model gets, read
through a binding that names the output tensor, how many entries to take, and
how to turn them into a number. An age model either emits years directly or a
probability per age band, read as the expectation over the band centres. A
liveness model emits a live score, taken as it is, through a logistic, or as
one class of a softmax.

The engine pins a model for each slot, listed in `third_party/models.lock`
and fetched with the rest: a GoogLeNet trained on age bands, and a MiniFASNet
anti-spoof net whose live class is the passive score. Their bindings come from
`goss_assurance_age_binding` and `goss_assurance_liveness_binding`, so a host
attaches them without retyping band centres, channel means or the crop each
was trained on; a binding's `crop_scale` is how far the face box grows before
sampling, since an anti-spoof net reads the surroundings of a face as much as
the face. The age model's stated error is coarse, which is what the margin is
for; a host with a better model attaches that instead and the rest of the run
is unchanged.

A model's bytes are digested at attach, and the digest is in the result, so a
record of a decision can say which model made it without keeping the model.

## What is kept

During a run: the configuration, the state machine, the last landmark set
(for motion), a small luma grid of the face (for exposure and focus), the
estimates taken, and the attached models. Nothing is written anywhere. When the
run ends, by the host or with the session, all of it is zeroed and freed. The
result a host read out is the only record, and it holds numbers: outcomes, the
estimate, the margin, the reasons, the flags and the model digests. No picture,
no landmark, no embedding, no exact age unless the host chose to keep the
estimate it was handed.

## Scope

Starting a run and reading it are compute over frames the session already
tracks, so they carry no verb of their own. Attaching a model is loading a
caller's model, which is the `load_model` verb; the tracker the run reads was
turned on under `enable_tracking`.

## What the engine will not decide

Which thresholds apply, what an inconclusive answer leads to, how many
attempts a person gets, what the law in a place requires, and whether a
platform's own age signal outranks the camera: all of that is policy, and it
lives in the host. The engine measures and says how sure it is.
