# Validation

Three categories are calibrated: fire, alcohol and weapons, each measured on a
held-back corpus with both halves of the result at every threshold. Every other
reading is raw, which means the number orders observations and says nothing
about how often it is right. That is enforced rather than written down: a
binding that labels its own output a probability is refused when it attaches,
and the op that answers what a claim rests on answers that nothing does for
every category without a row.

## The measurement there is

Fire, scored over a corpus of 1001 annotated pictures carrying 71 fire
positives, digest `f24cc590c6c1849331e591464fefa8699992c886bcb62dfba37f55c47fa02c9f`.
Both halves at every threshold:

| Threshold | Positives found | Negatives called positive |
|---|---|---|
| 0.05 | 0.972 | 0.156 |
| 0.20 | 0.972 | 0.084 |
| 0.40 | 0.958 | 0.065 |
| 0.55 | 0.944 | 0.055 |
| 0.70 | 0.930 | 0.048 |
| 0.85 | 0.930 | 0.039 |
| 0.95 | 0.916 | 0.029 |

The row in the engine records 0.70, the first point on this curve where at
least nine of ten positives are found while fewer than one negative in twenty
is called positive, and that is a default rather than an answer. Seventy-one positives is above the floor and is still a small number,
so the interval around every rate here is wide: the row says what it measured,
not what it proves.

Two things the same measurement said that are worth as much as the rates. The
net's third output, the one its config names for smoke, read 0.0004 on smoke
positives while its fire output read 0.58 on those same pictures: it reports
smoke as fire and never uses that output, so nothing maps it. And a candidate
violence net answered about two thirds on one output whatever it was shown,
which is why the engine recommends no binding for that category.

## The engine's own head, measured

The head was then run over the 1001 image validation split through the engine's
own inference runtime, digest
`880f4fe78dd39d91c76483ff02e0f1ff6b355ba9803ea6e0c069e263023cbf36`. Both halves
at every threshold, for every category the split carries enough annotated
positives to measure:

| Category | Positives | Row | Positives found | Negatives called positive |
|---|---|---|---|---|
| regulated.alcohol | 310 | 0.40 | 0.977 | 0.032 |
| weapon.knife | 79 | 0.45 | 0.962 | 0.035 |
| hazard.fire | 71 | 0.30 | 0.958 | 0.030 |
| weapon.rifle | 97 | none | 0.814 at 0.10 | 0.357 |
| weapon.other | 178 | none | 0.669 at 0.15 | 0.249 |
| danger.activity | 95 | none | 0.558 at 0.10 | 0.239 |

The first three reach a point a consumer can use and carry rows. The last three
do not: at every threshold either too few positives are found or too many
negatives are called, so they stay raw and their curves are published anyway.

That measurement also corrected something this document said. Four categories
were reported as finding nothing, read at a threshold of a half. Two of them,
weapon.rifle and weapon.other, order the data: their scores simply sit low, and
at 0.10 the rifle output finds four in five of its positives. Finding nothing
at one threshold is not finding nothing.

The categories the split cannot measure are named rather than guessed at:
context.medical with 49 positives, weapon.handgun with 20, weapon.ordnance with
18, regulated.tobacco with 15, hazard.smoke with 14 and regulated.drugs with
11. A rate over a handful is a number with no interval around it.

## The engine's own head, and what holding data back caught

A multi-label head was fitted on a frozen Apache-2.0 backbone over Open Images,
twelve categories of the seventeen declared, with a fifth of the set held back
and never trained on. The loss fell cleanly the whole way: 0.34, 0.15, 0.11,
0.087. The loss said nothing at all about which categories worked.

What it found on the pictures it never saw, at a threshold of a half:

| Category | Found | Positives trained on |
|---|---|---|
| regulated.alcohol | 0.968 | 8536 |
| weapon.handgun | 0.864 | 439 |
| weapon.ordnance | 0.776 | 318 |
| context.medical | 0.708 | 499 |
| weapon.knife | 0.598 | 1937 |
| hazard.fire | 0.472 | 571 |
| hazard.smoke | 0.432 | 735 |
| regulated.drugs | 0.340 | 1073 |
| danger.activity | 0.000 | 105 |
| regulated.tobacco | 0.000 | 188 |
| weapon.other | 0.000 | 312 |
| weapon.rifle | 0.000 | 139 |

Four categories found nothing. The binding maps the eight that found something
and leaves those four unmapped, because a category that never fires is worse
than one declared absent: a consumer reads a covered category as one the engine
can see.

And the positives floor was the wrong instrument. It was set at a hundred, and
all four failures were above it, while a category with a thousand positives
reached only 0.340. Count does not predict whether a category learns. The
held-back measurement does, so that is the rule rather than a threshold on a
number.

These are rates at one arbitrary threshold on one corpus. They are not a
curve, so none of them is a calibration row, and the head's readings are raw.

The rest of this document is how the remaining capabilities join it.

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

## Measuring a category

`zig build corpus-score` runs a labelled corpus through the engine's own
classifier, in the engine's own inference runtime, and writes one score per
category per image. Measuring a copy of the model somewhere else answers a
question about that copy; this answers the question about what ships.

```
python3 tools/models/openimages_set.py --split validation --fetch .models/measure-validation
zig build corpus-score -Dcorpus=.models/measure-validation
python3 tools/models/measure_calibration.py --data .models/measure-validation --scores zig-out/corpus-scores.json
```

The recipe prints the whole curve for every category that clears the floor,
names the corpus by digest, and says which categories it did not measure and
why. The rows it prints are the only rows that may be pasted into the
calibration list, and a category the scores do not carry stays unmeasured
rather than being written as a row of zeroes.

The recipes are in `tools/models/`: `openimages_set.py` builds a labelled set
from permissively licensed sources with each image's own attribution beside
it, `measure_calibration.py` turns a run over that set into rows, and `pin.py`
records a model by the digest it actually had rather than by a tag somebody
can move.

## A score becomes a verdict in one place

A model's own number says how it ordered what it saw. It says nothing about how
often that order is right, and nothing in a binding makes it say so. The engine
holds one rule: a reading may be compared to a threshold only where a
measurement backs it, and `goss_reading_decide` is where that comparison
happens. A reading nothing measured answers abstain, however confident the
number looks.

Three consequences a consumer can rely on:

- A presence built from raw readings reports no verdict. Counting raw scores
  past a threshold does not make them calibrated.
- An automatic edit uses a model's hints to order shots, never to decide one.
  Ordering is what a raw score is for.
- A category with no row in the calibration list cannot claim calibration, and
  a host declaring otherwise is refused.

## The interchange oracle

`zig build otio-oracle` writes a document from a plan and hands it to the
upstream OpenTimelineIO implementation at the pinned edition. It checks that
upstream reads the clips and the transition this engine wrote, that the media
reference arrives, and that upstream's own round trip of the document does not
change the track.

The lane skips loudly when upstream is not installed, and a skipped run is not
evidence. Upstream is a desktop development dependency: nothing in the engine,
on a device or in a client links it.

## The export probe on a device

`zig build android-export-sync` builds a probe that runs on an Android device
rather than a host: it pushes a reel's worth of the composite's own cpu pixels
through the platform encoder, feeds the matching audio through the same
recording, and then reads the written file back with the engine's own reader.

Run it with the binary pushed to the device:

```
adb push zig-out/android/probe/gosslens-export-sync /data/local/tmp/
adb shell /data/local/tmp/gosslens-export-sync /data/local/tmp/goss-export-sync.mp4
```

It reports every frame that went in and came out, the spacing between them, and
how far the audio track runs past the video. An encoder emits whole access units
and primes itself, so the audio legitimately runs past the video by a few of its
own units; the probe fails on anything wider, on a frame count that does not
match, and on frames spaced unevenly. A device that cannot start its binder
threads cannot reach the platform codecs at all, and the probe says so rather
than reporting a measurement it did not take.

## A package an independent consumer can read

`zig build package-interop` opens a packed package with the standard library's
own zip reader and JSON parser and nothing of this project's: the entries, the
manifest's required members and every template's edition line. A package only
this engine can open is not interoperable, however well it is specified.

The conformance suite goes further and activates a package authored outside
this engine, in `examples/third-party`, drawing its own look from a flat frame.
Nothing in the engine was changed for it.

## The benchmark slice on a device

`zig build android-slice` builds a probe that runs the benchmark slice through
the library a host links rather than through the engine's sources: it opens
libgosslens.so by name, resolves the ops it needs, builds the reel from stills,
reads it back as a project, paces an export and verifies the signed package
where one has been pushed beside it.

```
adb push zig-out/android/arm64-v8a/libgosslens.so zig-out/android/probe/gosslens-slice-device /data/local/tmp/
adb push zig-out/packages/paper-memories.glens zig-out/packages/paper-memories.key.pub zig-out/packages/paper-memories.glens.sig /data/local/tmp/
adb shell /data/local/tmp/gosslens-slice-device /data/local/tmp/libgosslens.so
```

It fails on a library that will not load, an op the library does not carry, a
reel that comes out empty, and a package that does not verify on the device.

## The editing benchmark

`zig build edit-bench` measures the four things an editor does, over the
templates this build ships rather than one written for the measurement:
importing stills, planning and editing, seeking, and walking an export's
cadence, plus writing the project as a document and reading it back. Each stage
carries a budget per operation and the run fails when one is over it.

The benchmark earned its place on its first run: an export walk cost most of
two milliseconds because every call derived the reel from the project's tracks
again. The project now works that out once and forgets it when an edit changes
the tracks, and the same walk costs a few microseconds.

## What a join does to colour and coverage

A join mixes in the encoding the frames carry rather than converting them
first: an upstream transition's contract is written against the samples a
texture gives, and converting underneath it would draw something its author did
not write. Moving between encodings is what the colour ops are for, and a host
that wants a join in another space converts its sources before the join.

Coverage is carried straight: each side's alpha is mixed as its own channel,
never multiplied into the colour. The renderer's drawing is checked against the
engine's own reference pixel for pixel with both sides carrying alpha, so the
two paths agree about coverage as well as colour.

## The professional colour profile

The Academy's own spaces sit beside the display ones: ACES2065-1 on the AP0
primaries for archival, ACEScg on AP1 for working, and ACEScct for grading,
whose toe gives the shadows somewhere to go. Both Academy spaces are defined
against a different white from the display spaces, so a conversion between them
adapts the white in the Bradford cone response rather than pretending the two
are the same; a test shows what an unadapted conversion would do instead.

The published AP0 and AP1 matrices are checked against matrices built from the
primaries, because a table is a number nobody can check.

## Subsampled colour and a frame's arrangement

A chroma plane written at half resolution and read back lands where the
standard says it should: BT.601 sites chroma on the first luma sample of a
pair, BT.709 and BT.2020 between the two, and the conformance suite checks that
the two readings differ and that the centred one stays closer to the plane it
came from. The eight arrangements a camera records each draw their frame and
undo themselves, including the quarter turns that swap the frame's own axes.
The device probe repeats both on pixels a device's own decoder produced.

## The decoder probe on a device

`zig build android-reel-decode` builds the playback side of the same question:
a reel of more media than the budget holds, walked end to end on the device,
with the scheduler deciding what is open.

```
adb push zig-out/android/probe/gosslens-reel-decode /data/local/tmp/
adb shell /data/local/tmp/gosslens-reel-decode /data/local/tmp
```

It writes its own clips through the platform encoder, then reports the opens,
the closes, what the budget could not hold, every frame decoded, and the worst
and mean cost of an open and of a seek and decode. It fails on a frame that
does not arrive, on a budget that grows past what it was given, and on a walk
that never had to let anything go, because a walk that evicts nothing has not
tested the bound.

## The editing slice on a device

`zig build android-slice` builds the benchmark slice as a host would run it:
the library is opened by name, the stills are imported, the reel is planned,
read back as a project and paced for export, and a signed package beside it is
verified by the device itself.

```
adb push zig-out/android/arm64-v8a/libgosslens.so /data/local/tmp/
adb push zig-out/android/probe/gosslens-slice-device /data/local/tmp/
adb shell /data/local/tmp/gosslens-slice-device /data/local/tmp/libgosslens.so
```

It reports each stage in microseconds and the most the process ever held, read
from the kernel rather than from an allocator, and it fails when a still, a
plan or a project open costs more than a frame, when an export walk costs more
than a millisecond, or when the reel comes out empty.

## The drawing on a device

`zig build android-render` draws on the device. A process with no screen is
given a window a reader consumes, the renderer is brought up on it, a join is
drawn at both endpoints and halfway, and every benchmark family draws from one
flat frame.

```
adb push zig-out/android/probe/gosslens-render-device /data/local/tmp/
adb shell /data/local/tmp/gosslens-render-device /data/local/tmp/libgosslens.so /data/local/tmp/lens-packages
```

It fails when the endpoints of a join read alike, when two families grade
alike, when a drawn frame costs more than its budget, or when the drawing holds
more than the memory a camera is given. A platform whose Vulkan swapchain
refuses the surface a screenless process can offer is named by
`GOSS_RENDER_BACKEND=gles`, which takes the declared GL path instead.

## The character catalogue

A character is a package of the published lens format: a sculpt from the
reshape bank, a face texture painted in canonical face-mesh UVs, the regions it
recolours named from the mask vocabulary, the build its family carries, and a
grade. No character needed a node type, an ABI op or an engine change that did
not already exist.

```
zig build character-catalogue   # write every package from the table
zig build character-check       # fail if the tree and the table disagree
zig build character-package     # package each one the way a client reads it
```

The suite activates every character over a tracked face with the multiclass
segmenter running, draws it, and digests the drawn frame. It fails when a
character will not activate, when one draws nothing, when the catalogue is
smaller than it offers, or when two characters draw the same frame, because a
catalogue of names that paints one face is one lens with many names.

Identity transformation that aims at a photograph rather than a character is
not claimed here: that needs its own model, its own measurement and its own
labelling rule, and until it has all three the catalogue is what it says it is.

## Worn geometry is lit and solid

A character's horns, ears, spectacles and chains are glTF meshes drawn where a
face, a hand or a skeleton puts them. Those meshes are single sided and solid,
as the format says: a back face is culled, the nearer surface wins a shared
pixel, and the lens's directional light shades what is left.

The suite activates a horned character over a tracked face, straight on and
turned, and reads the drawn silhouette. The mesh's own colour sums to a fixed
value across the three channels, so a flat unlit fill can never read above it.
The proof fails when the drawn mesh never rises over that fill, when its mean
sits at or above it, or when the turned pose darkens: each is a mesh drawn flat,
or one showing an inside-out surface where its front should be.

## A piece behind a turned head

A face carries more than the surface its landmarks cover: a skull sits behind
it, and a piece on the side turned away belongs behind both. The tracked face
and a head volume fitted to the canonical face go into the depth the anchored
meshes draw against, so what is behind the head is hidden by it rather than
painted over it.

The suite wears drops on both lobes, straight on and turned towards a profile,
and counts the separate pieces the frame carries. Two straight on and one once
the head turns is the pass; two after the turn is a piece drawing through the
head, and none is a piece lost with it.

## Hair in front of a worn piece

A drop under a curtain of hair is behind the hair, not over it. A worn piece
carries a pass keyed to the strand matte, which puts the camera's own hair back
over what the mesh drew.

The suite wears drops on both lobes, renders with no strand matte and then with
hair down one side, and counts the separate pieces and the pixels they cover.
Two pieces with no hair and one covering less than two thirds of the area with
it is the pass; two after the hair arrives is a piece drawing through it.

## A subject walking across the frame

What someone wears travels with them. A body-anchored piece is placed by the
tracked pose, so when the subject walks the piece walks with them rather than
holding still or running ahead of them.

The suite walks a tracked body across the frame in steps, settles at each one,
and reads where the piece drew. A step that loses the piece, and a step the
piece does not travel with, both fail.

## Footwear, bags and worn devices

A piece worn on a limb belongs on that limb's joint, not on the torso. A
body-anchored node names the body joint it rides, and a pair draws one piece at
each of the two joints it names.

The suite stands a tracked figure in the frame wearing a pair of trainers,
counts the separate pieces, and reads the row they drew on. Two pieces, down
where the ankles are, is the pass; one piece, or a piece up at the torso, is a
joint that was not read.

## A garment cut to the figure

An overlay garment is fitted rather than stamped: its width follows the
measured shoulders and its length the torso.

The suite dresses the same figure twice, once narrow across the shoulders and
once broad with the same torso, and measures how wide the garment drew. A
garment that does not widen with the shoulders fails, because it is riding one
uniform scale rather than following the body.

## Only the named part of the room replaced

Replacing a whole background is one thing a composite does; putting a new sky
over the same street is another. A composite can name the matte channel the
scene is allowed to replace.

The suite films a subject under a sky channel, composites with the sky named,
and reads two bands: the sky band has given way to the scene and the band
below it is still the camera's own frame.

## One person of several keyed into the scene

Two people in frame are two subjects, and a composite may want only one of
them. A matte pixel belongs to whoever stands nearest it, so naming a person
keeps them and lets the rest give way to the backdrop.

The suite composites two figures, once with everybody keyed and once with the
first of them named. The named figure holds its brightness and the other one
is replaced by the scene.

## A subject standing inside the scene, not in front of it

A composited person always drawn over the whole backdrop can only ever stand
in front of it. A scene can ship its own depth, and the composite says how
deep into it the subject stands; whatever is nearer draws over them.

The suite composites a bright figure into a dark scene whose right half is
nearer than the figure stands. The figure draws clear on the left and is
covered on the right.

## A scene that answers the person in it

A background that holds perfectly still while somebody walks across it reads
as a backdrop. A composite can slide its scene against where the subject
stands, so stepping one way opens the room the other way.

The suite stands the same figure on the left of the frame and then on the
right, and reads where the room's own stripe lands: it sits to the right when
the figure is left and to the left when the figure is right.

## A character that turns and speaks at once

The test a character is judged by is not a still: somebody wearing one turns
their head while they are talking, and both have to hold together.

The suite films a character facing the camera on a vowel and turned away on a
hiss: the worn geometry answers the turn, and the mouth lands on its own shape
for each sound.

## A whole look that holds its rate

A session that drifts gives itself away at the end rather than at the start.
The suite runs a whole look, a character over a replaced scene with a voice
running, for a long stretch and times every frame.

What the first stretch after warm-up costs is what the last stretch costs, so
nothing in the look is accumulating. The absolute numbers belong to this
host's own pacing and are not a device budget.

## A lens across a camera switch

Switching camera hands the engine another frame size and another shape. The
suite feeds one session a landscape frame, then a square one, then a tall one,
and reads what the lens drew on each.

Every switch is accepted and the lens keeps drawing its own work throughout.

## Audio and video that keep step over a long call

A mixer that loses a sample a minute is a mouth out of sync by the end of a
call. The suite runs half an hour of a call through the voice path, counting
the audio the engine took against the frames it was given.

The two clocks stay within half a frame of each other across the whole run.

## A voice changed mid-call, with the picture drawing

A crossfade that holds in a quiet session can still click when the engine is
busy. The suite runs a call with the frame path drawing every frame and
changes voice several times through it, watching the samples across each
change.

The worst step between samples stays far below the step a click makes.

## A voice converted by what it is made of

Pitch and formant move where a voice sits; they do not change what it is made
of. The envelope itself can be tilted bright or dark and pushed into the nasal
or the chest band, which is what tells two voices apart at one pitch.

The audio suite runs a harmonic buzz through the shaper and reads the balance
of low against high energy: a bright tilt moves it up the spectrum, a chesty
one moves it down, with the pitch left where it was.

## A voice the engine learned to speak in

Shaping a voice is not carrying one. The engine carries a model trained here
from openly licensed speech, twenty-one speakers of it, which reads the
spectral envelope of whoever is talking and writes the envelope the chosen
voice would have.

What it is worth is measured on recordings it never heard, every fifth
recording of every speaker being held back whole: a converted envelope sits
0.7243 from the target voice where the unconverted one sits 1.4388, which is
1.99 times nearer. In the suite the engine speaks 0.26995 away from the voice
that went in, two of the voices it learned sit 0.01175 apart, and one voice
against itself is nothing at all.

```
zig build voice-train      # the model, from the speech under /private/tmp/speech/wav
zig build conformance -- --only voice
```

## Every voice in the catalogue, and no two alike

A catalogue of names over one setting is not a catalogue. Every voice is run
over the same glide of a spoken-range tone, and what comes back is measured
rather than read off the package.

The suite activates each voice in turn, pushes the glide through it and keeps
the processed signal: each one moves the signal away from what went in, and
no two of them leave it the same.

## A simulated sheet shaded by its own folds

Cloth drawn as one flat colour gives a silhouette and nothing inside it, so
the folds the solver makes are invisible. A sheet now carries a normal per
vertex taken from its own grid and draws through the lit path.

The suite drapes a cape on a tracked figure and reads the drawn cloth: it
spans a wide range between its darkest and brightest, with relief across it,
where a flat fill would give neither.

## A replaced garment through lost tracking

A lens that replaces what somebody is wearing must not uncover them the
moment tracking blinks, and must not leave clothes hanging in the air once
they have gone. A worn piece keeps its last placement for a short hold and
then lets go, and the frame passes through untouched after that.

The suite dresses a tracked figure, drops the body for a blink and then for
good: the garment is still drawn through the blink and nothing of it is left
once the body has long gone.

## A fit that is measured or refused

A size read off pixels is a guess, and a guess sold as a fit is worse than no
fit. The engine states how long the part a piece rides measures only where a
submitted focal length and a depth at both ends justify it, and carries the
sigma of that measurement with it.

The suite asks for a fit with nothing calibrated and is told the engine does
not know; it then submits a focal length and a depth and gets a positive size
with a sigma beside it. It then reads what a catalogue piece states about its
own real width, and confirms a node nobody declared states nothing.

## Every try-on class, measured where it belongs

A piece that draws somewhere is not a piece that is worn. Each try-on class
has a representative package filmed on a tracked subject twice, with the
subject standing in two places.

Every class draws over the subject and carries with them when they step
across the frame: frames, earrings, neckwear, bands, watches, nails, hats,
makeup, clothing, footwear, bags and worn devices.

## Garments worn over one another

Two garments on one figure are an order, not a pile. A piece drawn later goes
over the piece drawn before it, and hair falling onto a shoulder covers the
coat under it.

The suite films a tee alone, a coat alone, and the two worn together, reading
the chest band each time: the tee is gone under the coat. It then films a coat
with and without long hair, and reads the shoulder band: the hair covers part
of the coat and the rest of it is untouched.

## A hand in front of what somebody is wearing

A garment drawn over the hand in front of it reads as a sticker. The tracked
hand goes into the depth the worn pieces test against, a tube down each finger
and one across the palm, so what is behind the hand stays behind it.

The suite dresses a tracked figure in a coat, captures it with nothing in
front, then holds a hand over the chest: the coat drawn in that band falls by
a fifth and the rest of it is untouched.

## Hair drawn at the density it was asked for

A solver that simulates a tenth of the strands and carries the rest is only
worth it if the carried ones are drawn. The engine reads the solver's render
strands rather than its simulated subset.

The physics suite asks for a clump and reads it back: what comes back is the
density that was asked for, not the fraction that was simulated.

## Hair strands that push apart

Strands that pass through one another collapse into a rope the moment a head
moves. The solver carries the hair's density toward the density it was built
with, so a strand that crowds its neighbour pushes it away, and a lens says
how hard.

The physics suite shakes the same clump twice, once with the strands allowed
to pass through one another and once pushing apart, and reads how wide the
clump is left: the clump that pushes keeps more of its own width.

## A worn face that says where it came from

A face somebody could take for a real person is the one change this engine
will not draw in silence. A swap declares its source and whether the change is
to be disclosed, the engine refuses one that declares neither, and the host
reads back what was declared.

The suite tries to activate a swap with no source and is refused, activates
one that names a consented likeness and reads it back, and confirms a lens
wearing no face claims nothing.

## An aged face that holds still

An ageing that wanders frame to frame reads as a face that cannot decide how
old it is. The suite films one still photograph over and over with the elder
look active and captures three times, a dozen frames apart.

Once the tracker has settled, the captures are the same picture: a couple of
pixels on a warp edge move and nothing else does.

## Figures with a person's own proportions

A figure eleven heads tall is a giant, and nothing in the catalogue should be
one. Every whole-figure avatar is read against published figure-drawing
proportions: how many heads tall it stands, how far its arm reaches, and how
much of it is leg.

The check runs with the rest of the suite, and it found the avatars standing
far too tall before they were brought back to a person's range.

## Skin that carries past the face

A blue face over natural hands is half a transformation. Every character now
carries its own skin colour onto the body and the hands as well as the face.

The suite films one character twice, once with nothing of the body in frame
and once with the chest and a tracked hand: the chest and the hand both move
toward the character's own skin, and the frame away from them does not.

## A transformed region that blends into the frame

A sculpt that stops abruptly draws a line across a face. The suite films the
same tracked face with no sculpt and with a strong one, finds the pixels where
one frame moved and the next did not, and reads the step across that boundary.

The sculpted frame steps where the frame itself already stepped, so the
transformation ends without a seam.

## A jaw that gives way to its own weight

Slimming a face is not ageing it. A separate control lets the jawline fall and
spread, and the suite draws it alongside the lid controls on a tracked face:
each setting changes its own pixels and no two settings draw the same frame.

## Ageing that reaches the neck and the hands

A face mesh stops at the chin, so ageing that only follows the face stops
there too and leaves a young neck under an old face. The engine derives the
neck from the jaw line carried down, and the hands from the tracked hand.

The suite ages the neck channel and reads the relief under the jaw against
the same frame without the lines, and against the brow the channel never
reaches; then it ages the hand channel with a submitted hand and reads the
relief on the hand against the frame clear of it.

## The lines a face creases into, and the grain beside them

Ageing a face by deepening what the frame already carries leaves smooth skin
smooth. An age retouch draws the creases its named region folds into, running
the way that region's own lines run and only inside the region.

The suite films flat skin with a tracked face, retouches the cheek fold once
without lines and once with them and the skin's own grain, and reads the fine
relief in each: the fold gains it and the rest of the frame does not.

## A rig's fingers following the hand in frame

A hand that moves as one block is a mitten. A rig whose joints are named for
fingers has each of those joints ride the matching joint of the tracked hand,
and a finger joint rotates toward the next one down its own finger.

The suite draws a palm and a finger rigged that way, moves only the tracked
index finger, and the finger moves while the palm the wrist places holds.

## Speech read into mouth shapes

A mouth that only opens and closes on loudness mimes rather than speaks. The
engine reads each window of audio into the mouth shape it was spoken in, from
the first two formants of the voiced part and the voiced-to-unvoiced split,
and a talking rig draws that shape.

The suite speaks vowels at their published formants and a hiss, and
reads back what the engine made of each: every one lands on its own shape at
full weight.

## A replaced background that moves

A still photograph behind a moving person reads as a sticker. A composite's
scene may be an animated clip, played on the lens clock at the rate the clip
itself asks for.

The suite composites a subject over a clip, captures, advances the lens clock
by three of the clip's frames and captures again. The scene behind the subject
has changed and the subject has not.

## A scene reflected on the subject standing in it

A person standing in a red room carries red down the side facing it. A
composite can say how far the scene behind the subject is thrown back onto
their edge, read from the scene's own pixels rather than guessed.

The suite composites a grey subject into a red scene twice, once asking for
no reflection and once for all of it. The subject's edge reads the room only
when the composite asked for it, and the subject's middle stays grey either
way, so the reflection lands on the edge rather than washing the figure.

## A composite that eases in with the matte

A composite that switches on at a confidence line flickers whenever the
reading wanders across it. The confidence is carried through instead: just
above the floor the composite draws proportionally.

The suite composites the same subject with three mattes, one certain, one just
over the floor and one under it, and reads how much of the scene each drew:
the borderline one lands between the other two.

## A colour match that knows what it is worth

A frame at the top of the sensor's range has lost the colour it was carrying,
so the average read off it is the clipping rather than the light. The reading
carries that: how much of the frame was neither crushed nor blown out is its
certainty, and the scene moves by that much.

The suite composites a cold scene into warm footage under a document that asks
to match the camera, and then into footage of the same room blown out. The
first takes the warmth; the second keeps the colour it was drawn with, read at
no certainty against full certainty for the exposed frame.

## A look that says what it costs

Deciding what runs live and what runs offline from a written table is deciding
from somebody's opinion. The host already tells the engine what each frame
cost; the engine now tells it back, as the middle frame, the worst and the
count over the budget the session was made with.

The suite reports a run of frames inside a sixtieth of a second and reads the
answer back, then reports a heavier run and reads the middle frame over the
budget with every frame counted. A session that has been told nothing claims
no cost at all.

## The acceptance path, through the published operations alone

A developer who has to change engine source has not been handed an engine. The
suite walks the acceptance path with nothing but the published operations: an
editable timeline in and back out carrying its own clip, a material graph read
and written as a lens carries it, motion graphics drawn at two different frames
and differing between them, and subtitles written out starting with the word
the contract starts them with and carrying the line that was spoken.

## A pixel that belongs to the right person

Keying by one point per person hands a tall person's head to whoever is standing
nearest that point. Each person is carried as the line their own body runs
along, shoulders to hips and up past the shoulders for the head, and a pixel
goes to whoever that line runs nearest.

The suite stands a tall person beside somebody stooping whose middle is level
with the tall one's head, keys the tall one, and reads both: the head is kept
whole and the person who was not keyed has given way to the scene.

## Ageing that holds on somebody who moves

A look measured on a still photograph proves it does not flicker. It does not
prove it stays with a person who moves, or that it is still there half a minute
later.

The suite runs an elder look over nine hundred frames, the subject crossing the
frame and moving toward and away from the camera the whole way, and reads the
relief the ageing draws early and at the end: it holds. Mid-session the subject
is held off to one side, and the relief is on them rather than where they had
been, against none at all across the frame from them.

## An effect written by somebody else, run by this engine

A professional effect is a plugin on a published contract, and a host that
cannot run one is not interoperable. The engine answers that contract: a
plugin asks for the property, image effect and memory suites by name, defines
its clips, and is driven through describe, describe in context, create,
render and destroy. The frame it renders into is the engine's own; a plugin is
an effect the engine calls, never a second renderer.

The proof runs a plugin written to the published contract and compiled beside
the engine: it inverts colour and leaves alpha, and the suite checks every
channel of every pixel against that, rather than checking that a call
returned. What is still owed on this line is third-party plugins with rights
to run them, which this machine does not have.

## A matte that learned which person is which

Keying by the line a person's body runs along is geometry: it cannot see that
an arm reaching across belongs to the person beside them. The engine now
carries a matte trained here instead, from Open Images person masks: it reads
the subject matte with a channel holding how near each cell is to the keyed
person's own body line, and answers how much of each cell is theirs.

The model reads its window as a picture rather than as a flat list: a stack of
three-by-three layers whose reach doubles at each step, so a cell is answered
from the whole window around it.

What it is worth is measured rather than claimed, on pictures it never saw
rather than patches of pictures it learned from: the model keeps 0.8848 of the
person at an overlap of 0.8396, with an absolute error of 0.0538 on the alpha,
a squared error of 0.0212, a gradient error of 0.0279 along the edges, and it
takes 0.0239 of what belongs to whoever else is in the window. It also answers
0.7758 of the cells that are the person's own and that the line they stand
along puts somewhere else, which is the measure the arm reached across is made
of. Leakage is read apart for the windows carrying such an arm, 0.0183, and
for the rest, 0.0288: a model that recovered an arm by taking its neighbour
would read well on one number and badly on these two.

How sure the model says it is, is checked rather than asserted. Its answers on
pictures it never saw are read back in ten bands, and each band's claim is
compared with how much of those cells really belonged to the person: the
bottom band says 0.0095 and means 0.0099, the top says 0.9711 and means
0.9840, and over every cell the claim sits 0.0155 from the truth, running
slightly under rather than over. The engine publishes that same quantity, the
chance a cell is on the side it was put, so a host reading confidence reads
something measured. On the suite's own frame that comes back as 0.964. The trainer reads its own file back through the engine's reader and checks
that the engine answers what was taught to the last digit.

In the engine the model refines the body line rather than replacing it: what
the line kept stands, and what the line gave away the model may claim where it
is confidently for it. So a composite keying through the model is never worse
than one keying by the line alone, which the suite reads as the same 0.984 of
the keyed person kept and the same 0.000 of the other person through.

The case the model is built for is the one it now answers: a person's arm
reaching across somebody else, which belongs to them by the picture and to the
other person by any line drawn between the two. The suite composites the same
frame twice, once keying by the line and once through the model, and reads the
arm as light rather than as a count over a threshold, because a matte answers
in alpha: the line draws the arm at 0.050 of a full keep, which is the scene
behind it and nothing else, and the model draws it at 0.072. The suite also
reads the alpha the composite was handed rather than only the light that came
out, because the two are not the same thing: the matte carries 0.385 over the
arm where the line carries 0.000, which is the model's own answer reaching the
frame rather than a step made out of it. The fixture is a
real picture for this: two people drawn with bodies, heads and legs in a room
with its own fall of light, their poses the ones a tracker would report and
neither carrying the reached arm, which is the landmark a tracker drops first.
The model still does not get to overrule the line anywhere the line is right,
and the learned matte stays opt-in.

How sure the matte is comes back through one operation a host reads whichever
matte it is keying by, and the suite reads it the same way: the learned matte
reports itself 0.999 sure on that frame against the line's 1.000, the
difference being the arm it draws partly rather than wholly. What the model is
unsure of composes proportionally, and a pass with a confidence floor refuses
it exactly as it refuses any other matte. A claim also settles over a few
frames rather than appearing and vanishing between them, and starts from
nothing whenever the keyed person changes or the feed skips.

## A face the engine's own model draws

A swap that pastes a photograph carries no identity of its own. The engine now
carries a model trained here: a face is read into a code of what that person
looks like, and the face drawn back out of that code is what is worn. The picture is read and drawn in
colour at 128 cells square, through layers that halve and double it rather
than one flat list of numbers, because a face drawn from a flat list reads as
a smudge. On faces it was never shown, a face is redrawn 0.1549 away on a unit
scale while two people's codes sit 0.4907 apart, and the same face under a
different light and a small shift sits 0.1018 from its own code: nearly five
times nearer itself than anybody else, which is what it means for a code to
carry the person rather than the picture. The faces it learns from are cut by
the engine's own tool from openly licensed pictures, each with its licence and
author recorded beside it.

In the suite a lens names the model on its swap and the worn face moves 2.614
levels away from the same donor worn as a picture. Because the drawing is a
function of the code alone, a run three times as long differs by 0.0004 levels:
the face holds while the tracked mesh under it settles. The declaration rule
still stands over all of it, so a face this model draws still says where it
came from.

## A voice converted rather than shifted

Pitch and formant knobs move a voice; they do not make it another person's.
The engine now carries a conversion trained here: every speaker's frames are
sorted into one shared book of sounds, each speaker's own average of each sound
is what they sound like saying it, and a small net learns to move any envelope
onto any of those voices. The net ships as ONNX, the engine reads its weights
back, and the voice path runs it over the envelope while the pitch and timing
are left alone.

The training reports what it is for: converted frames sit nearly twice as near
the target voice as the frames that went in. In the suite a lens names the model
and a voice, and the sound that comes out is measurably away from the voice that
went in, different again between two of the learned voices, and bit for bit the
same when the same voice is asked for twice.

## The engine on a physical iPhone

Everything else here is measured on this host. This is measured on the hardware:
the Swift SDK's demo is built for iOS, installed on a physical iPhone over
CoreDevice, launched in its conformance mode, and the device's own console
reports the render it made and the digest of it, bit for bit the same as the
one the suite expects.

`sdk/swift/demo/prove-device.sh` is the run. It builds the engine's iOS slice,
builds and installs the app, launches it and reads the result back, so the pass
is repeatable rather than a one-off.

## An arm that hides what is worn under it

Monocular tracking gives an arm the same depth as the chest it is folded over,
so a garment drew straight across the forearm. An arm whose far joint lands
inside the box the shoulders and hips make is folded over the body rather than
hanging beside it, and it is placed forward of what it covers.

The suite folds a forearm across a coat and reads how much of the coat is drawn
in that band: the coat loses the pixels the arm now covers, and keeps them with
the arm down.

## Shoulders that roll without the back leaning

A stoop leans the whole upper body. Shoulders rolling forward over the chest is
a different posture: the shoulder line narrows and its ends drop while the back
and the hips stay where they are.

The suite sculpts a figure with the roll at full and reads how much of the
shoulder band moves against how much of the hip band does: the shoulders move
and the hips do not move at all.

## A mouth between two sounds

A mouth moving from one sound to the next passes through the shapes between
them. The weight a vowel carries is spread across the mouth shapes by how close
the sound sits to each in formant space, rather than going whole to whichever
shape wins.

The suite speaks a tone placed between two of the published vowel references
and reads both of their shapes carrying real weight, and speaks one squarely on
a reference and reads that shape well ahead of its neighbour.

## A build read off the person

A build stated by a document is a build for everybody. The engine reads the
person instead: at the chest, the waist and the hip it takes the widest run of
their own matte across that row and turns it into metres with the submitted
depth and lens. The sigma carries both the depth's quantisation and the width
of one mask cell, and nothing is answered unless the matte, the depth and the
lens are all there.

The suite writes a figure into the matte that is narrower at the waist than at
the chest or the hip, and reads the three back: each within its own sigma of
the width it was given, and in the order the figure was cut.

## An avatar with the wearer's own build

A rigged avatar is posed onto the tracked joints rather than placed over them,
so the figure drawn has the proportions of the person wearing it and not only
those of the package.

The suite wears one avatar over two people of the same height, one carrying it
in the legs and one in the torso, and reads how much of the drawn figure sits
below the hip line: the long-legged person is drawn long-legged. What a package
still states on its own is girth, which the eleven continuous build axes move.

## A finish taken from the material, not the family

A roughness assigned to a whole family makes a wool scarf and a pearl strand
answer a room the same way. Each material carries its own published figures
instead, metalness at one end or the other because that is how a metal behaves,
and the catalogue page names what every piece is made of.

The suite reads three pieces of one family: the scarf scatters more of the room
than the pearls, the chain is the only one of the three that answers as a metal,
and a polished piece still carries more of the room than a woollen one when both
are worn and measured.

## A depth of field read off the footage

A document stating how shallow a composite's depth of field is states it for
every piece of footage the lens ever runs on. The engine reads it instead: the
detail where a subject stands against the detail at the frame's edges says how
wide open the lens that shot it was.

The suite composites the same scene, under a document that states no focus at
all, over two pieces of footage: one with a sharp middle in a soft room and one
sharp throughout. The scene keeps half of its near detail far away over the
first and nearly all of it over the second, and the measurement is taken as the
far half against the near half so the softening the look adds cancels out.

## A scene that takes the footage's own tone

A room shot in daylight composited into lamplit footage is the wrong colour
for it. The engine reads the average colour of both and carries the scene
toward the footage.

The suite composites a cold blue room into warm footage: unmatched the drawn
room reads cold, matched it reads as warm as the room around it.

## A scene that smears with the camera

A backdrop that stays sharp while the camera pans reads as a sticker on the
lens. The engine measures how far the picture moved since the last frame and
which way, and a composite asking for the camera's look smears its scene the
same way.

The suite films a still camera and then a panning one, and reads how much
edge the drawn scene keeps: the panning capture keeps less.

## A scene drawn to the camera's own look

Footage from a phone is never perfectly sharp, and a scene pasted into it at
full resolution reads as the one crisp thing in the frame. The engine measures
how sharp the submitted footage is and how much grain rides on it, and a
composite asking for the camera's look is softened and grained to match.

The suite films the same scene into soft footage and into sharp footage. The
scene softened to the soft footage keeps less shape than the scene left alone,
and the scene drawn into sharp footage keeps all of it.

## A subject lit by the scene it stands in

A cut-out keeps the light it was filmed under, which is why it reads as pasted
on. The engine reads the scene's own light once from the picture: which way it
is brighter, how pronounced that is, and how warm it is. A composite says how
far that reading may shape the subject, and a flat scene with no direction
leaves the subject alone.

The suite composites the same subject into a scene bright on the left and then
one bright on the right, and compares the subject's own halves. A subject that
leans the same way in both is one the scene's light never reached.

## A shadow thrown by the scene's light

A subject dropped on a backdrop with its shadow always straight down reads as
a sticker in any scene lit from the side. A composite says where its shadow
falls, how far it reaches and how dark it lands, so the ground under a subject
matches the light in the picture behind them.

The suite composites the same subject twice, with the shadow thrown one way
and then the other, and counts the ground each darkened. A shadow that lands
in the same place either way is one that is not following the light.

## A scene placed by the camera

A replaced background drawn as a flat picture ignores the camera it is
standing in for. A composite can ask to be placed by that camera instead: the
submitted focal length says how much of the scene fits in frame, and gravity
says where its horizon sits.

The suite composites the same scene three times, with a wide lens, a long one,
and the long one on a tilted phone, and compares the frames. A focal length
that changes nothing is a scene that is not placed, and a horizon that does
not move with the phone is a scene that is not standing in the room.

## Several people in one composite

A composite that merges two people into one subject has lost both of them. The
matte carries everybody in frame, and each person has to come through with
their own edges and the backdrop between them.

The suite composites a two-subject matte over a backdrop and reads across the
middle of the frame: two separate runs of kept camera, with backdrop in the
gap. One run means the two were merged, and three means an edge broke.

## A room that stays hidden

Failing closed means different things to different people. Somebody using a
backdrop for privacy is not helped by a composite that hands their room back
when the matte goes soft, so the node says which way it fails: hold the camera
frame, or cover it with the backdrop.

The suite composites over a decisive matte and then a halfway one with the
covering policy, and counts how much of the camera frame survives. With a sure
matte the subject comes through; with an unsure one the room does not.

## A composite that fails closed

A matte the segmenter is unsure of is a matte that should not be cut along. A
composite node can state the confidence it refuses to draw below, and then
holds the camera frame instead.

The suite composites the same scene twice, once over a decisive matte and once
over one that is halfway everywhere, and counts how much of the camera frame
survives. A cut where the matte was sure and a whole frame where it was not is
the pass.

## A composite that holds through motion

A cut that is right in one frame and wrong in the next reads worse than a cut
that is slightly loose in both. The subject has to keep its own area while it
moves and while the camera's exposure changes under it.

The suite slides a subject across the frame step by step with the camera's
brightness swinging as it goes, and reads how much of the frame the subject
keeps at each step. A share that wanders as the light changes fails, because
the composite is following the exposure rather than the matte.

## Fangs, a beard and a head of hair

Teeth, facial hair and a hairstyle are geometry on the tracked head, each
coloured as what it is: a fang and a horn take the character's own mark, a
beard and a head of hair take its hair colour.

The suite tracks a real face from the corpus, draws each character twice (once
whole, once with the worn node taken out), and reads what changed and where. A
fang and a beard have to land below the face's own middle; hair has to reach
past it. Nothing drawn, or drawn in the wrong half, fails.

## A mouth that follows the voice

A talking avatar does more than open its jaw. The voiced and unvoiced bands
the engine already measures drive the mouth's shape: a vowel rounds it through
the funnel viseme, a fricative widens it through the stretch visemes.

The suite drives one mesh with a low voiced tone and then with a high
fricative hiss, both loud enough to open the jaw, and measures how wide the
drawn mouth is. A mouth that is the same width under both is one that only
opens.

## A part behind the body

A body is a solid too. The tracked figure's own limbs go into the depth that
anchored geometry draws against, so a wing on the shoulder that turns away is
hidden by the body rather than drawn over it.

The suite draws a winged character square on and then with the shoulders
turned away from the camera, and counts what is left. Keeping nearly all of it
through the turn is a part drawing through the body; losing all of it is a
part that went with the wrong shoulder.

## Running only what a change touches

The suite is large, so a change is proven against the groups it touches rather
than behind everything:

```
zig build conformance -- --only anatomy,hair     # several groups at once
zig build conformance -- --only garment*         # a family of groups
zig build conformance                            # everything, for a release
```

A focused run skips the reference-lens replay and the pinned baseline, which
are the `reference` group and cost minutes; name that group to include them.
Groups are named in the suite beside the proofs they hold: `anatomy`, `hair`,
`age`, `voice`, `garment`, `scene`, `wardrobe`, `composite`, `auto-edit`,
`creative-engine` and the rest. The whole suite still runs before a release,
and nothing is proven by a focused run that the whole run does not also prove.

## Wings, a tail and claws

A character is more than a face. Wings ride the shoulders, a tail the hip and
claws the fingertips, each on the joint it names, and the ones that hang carry
a spring so they trail a movement instead of snapping to it.

The suite draws a winged character over a tracked figure, steps the figure
sideways, and reads where the drawn geometry is at rest, two frames after the
step, and once it has settled. Geometry that has already arrived two frames in
is riding rather than hanging, and geometry that never arrives is not following
the figure at all.

## The generated reference assets

Some reference lenses carry assets that are generated rather than captured: a
morph quad, animation clips, a skinned body, a shadow ground, a backdrop, an
environment map, a gif sprite and a font with no licence to carry.

```
zig build reference-assets         # write every one of them
zig build reference-assets-check   # fail if one no longer matches its builder
```

The check reads each committed asset and compares it with what its builder
produces now, so an asset and the code that made it cannot drift apart.

## Faces across tones and shapes

A catalogue that covers one kind of face is not a catalogue. The human set
crosses two axes: skin tone from the published Monk Skin Tone scale, ten
swatches from the lightest to the deepest, and face shape as a parameter space
of nose width and bridge, lip fullness, upper-lid fold, hooded and deep-set
eyes, cheekbone, jaw, brow and face proportion. The tones map onto the
Fitzpatrick I to VI bands the dermatology literature uses, and no package
carries an ethnic label: a tone is a tone and a shape is a shape.

The reshape bank gained the lid controls that space needs, because a bank that
cannot sculpt an upper lid cannot carry the faces people have. The suite
measures each control changing its own region, and reads a patch of cheek
across all ten tones to check the scale really darkens step by step rather
than offering one tone under ten names.

## Handing a voice back

A character's voice and a character's face are chosen apart. The bypass turns
the lens's voice transform off without touching anything it draws, and the
change is carried over about ten milliseconds so a switch mid-word is a slide
rather than a click.

The suite speaks a steady tone through a pitch-and-formant lens, turns the
bypass on halfway, and reads three things: that the transform was doing
something before the switch, that the microphone comes back untouched after
it, and that no two samples across the switch jump further than a tone's own
slope.

## A garment that drapes

An overlay garment holds its shape; a draping one does not. A cloth node with
a body anchor is pinned on the tracked figure, simulated with gravity, and
drawn against the figure's own limbs in depth, so a cape or a skirt settles
and swings rather than riding rigidly.

The suite hangs a cape on a tracked figure, lets it settle, steps the figure
sideways and reads where the sheet is. A sheet that draws nothing is not
hanging, and one that stays put when the figure moves is not worn.

The wearer is in the solver too, as spheres down the torso and the thighs
carried onto the tracked figure at every step, so the sheet meets a body rather
than empty air. What the suite shows of that today is that the drape still
hangs, travels and answers the walk with the body present; a reading that
separates a sheet resting on a body from one hanging wide of it is still owed.

A worn sheet is cut to whoever is wearing it. The package states its size for
a figure of ordinary build, and the engine builds the sheet at the tracked
shoulder span, hung so its pinned row starts on the shoulders rather than being
dragged there. The suite reads the sheet's own extent rather than a fixed band,
because a garment cut to a person is not the same size from one person to the
next.

The walk reaches the cloth through the solver. The sheet's pinned row is
placed on the tracked shoulders before each step, in the world the solver works
in, and the sheet is then drawn where the solver put it rather than moved into
place by a transform afterwards. The suite hangs a cape, walks the figure three
pixels a frame and reads the sheet mid-walk: the distance between where its
shoulders are drawn and where its hem is changes while it walks, which a sheet
moved as a picture cannot do.

Layers rest on each other rather than ordering alone. A sheet that states a
thickness carries a surface of its own, moved onto its own vertices at every
step, so a sheet draped over it lands on it: the solver collides cloth with
shapes rather than with cloth, and this is what the layer below brings with it.
The suite drops one sheet onto another twice, once with that thickness and once
without, and the layered one settles measurably higher.

## Ageing and rejuvenation

An age is a look a host dials on whoever is in frame: the sculpt that moves
with the years, the skin filter that deepens what a face already carries or
evens it away, and how far the hair has gone grey. The retouch pass carries
the two skin directions, so ageing and rejuvenation are the same control at
either end.

The suite tracks a real face and draws the series from child to elder, reading
how much fine detail the face itself carries at each step. The oldest has to
carry more than the youngest, and the series has to run in order rather than
wander.

## Two people, two identities

With several people in frame, a host may hand them over in any order. The
engine matches each face to the person it belongs to and keeps the smoothing
with that person, so a reorder changes nothing on screen.

The suite holds two still faces and reverses the submitted order halfway
through. The identities have to stay with the people rather than the slots,
and a still face must not move when the order changes, which is what happens
when a filter is keyed by slot and inherits somebody else's history.

## A whole figure that follows the skeleton

An avatar is a skinned humanoid whose joints carry the names a retarget reads,
so each lands on the tracked landmark it belongs to: hips, spine, neck, head,
the arms and forearms and hands, the legs and lower legs and feet. The figure
is generated from its own proportions, so a slim, a broad and a child-sized
figure are the same rig at different measurements.

The suite submits one standing figure, draws the avatar, raises the tracked
arms and draws it again, and counts what sits above the shoulder line in each.
A rig that follows the skeleton puts more of itself up there with the arms
raised; a mesh pinned to the torso puts the same amount either way.

## Body builds

A build is a shape a host applies to whoever is in frame, written as the
reshape.body bank's own amounts: slender, athletic, full, curvy, stocky, lean,
tall, short, broad and narrow shouldered, long limbed and pear. One build
applies to any character, so a build and a face are chosen apart.

The suite submits a known standing figure over a gradient frame, draws every
build, and measures what each moved. A build that moves nothing is not a build,
and two builds that draw the same figure are one build under two names.

## Hair that meets a shoulder, shaded strand by strand

Hair that passes through a shoulder reads as paint. A face-worn piece is
ordered against the tracked body as well as the head, so a raised shoulder
takes the hair behind it away, and each strand is lit, so a head of hair
carries a range of tone rather than one flat colour.

The suite drops long hair on a tracked head and raises a shoulder into its
path, requiring the drawn hair to lose ground; and reads a coily style's own
pixels for the distance between its darkest and brightest, which a flat fill
cannot have.

## The hairstyle catalogue

A hairstyle is grown rather than painted: strands leave a scalp ring above the
face, each with its own length, curl, kink, thickness and volume, and the cut
says whether they fall loose or are gathered into a bun, a ponytail, locs or
braids. The table covers straight, wavy, curly and coily textures and the
styles built from them, so a catalogue is not one texture with new names.

```
zig build wardrobe-catalogue   # write every style with the rest of the wardrobe
zig build wardrobe-package     # package each one the way a client reads it
```

The suite tracks a real face, draws every style on it, and digests each drawn
frame. It fails when a style will not activate, when one draws almost nothing,
when two draw the same frame, or when a style puts most of itself over the
face it should be framing.

## The wardrobe catalogue

A worn piece is something a person tries on rather than becomes: eyewear,
earrings, hats, watches, bands, rings and nails, each a package of the published
lens format with its geometry built in the space of whatever tracks it, plus
recolours that change what somebody already wears inside the mask that names it.

```
zig build wardrobe-catalogue   # write every piece from the table
zig build wardrobe-check       # fail if the tree and the table disagree
zig build wardrobe-package     # package each one the way a client reads it
```

The suite draws every piece over a tracked subject and measures where it drew,
not how much: a piece that rides a hand joint must move with the hand across the
frame, and one that draws in the same place after the hand crossed the frame
fails, whatever its size. No piece claims a measured fit: a scale read from a
single camera is not a size, and nothing here is an optical, medical or garment
sizing claim.

## The environment catalogue

A scene is a backdrop a subject is composited onto, drawn rather than
photographed: a highway has lanes, kerbs and a guardrail running to its
vanishing point, a city has towers with windows standing on a street, a stadium
has stands and pitch markings, a forest has trunks on a littered floor. None of
them is a photograph of a real place and none says it is.

```
zig build environment-catalogue   # draw every scene from the table
zig build environment-check       # fail if the tree and the table disagree
zig build environment-package     # package each one the way a client reads it
```

The suite composites the same subject onto every scene and fails when the frame
behind the subject survives the join, when a scene draws no subject, or when two
scenes composite to the same frame.

## The whole look at once

An ensemble is one package carrying a character, the geometry it wears, a piece
on its hand, its clothes recoloured, the scene behind it and its own voice. The
suite draws each one over a tracked face with a tracked hand, waits for the
scene to arrive behind the subject, and mixes audio through the same session, so
the look is measured as one experience rather than as five parts.

```
zig build ensemble-catalogue      # write every look from the table
zig build ensemble-check          # fail if the tree and the table disagree
zig build ensemble-package        # package each one the way a client reads it
```

## A session that switches lens after lens

A host that changes lens for an hour must still be able to draw the next one, so
the suite switches every character package on one session and then asks the
composite to draw. A resource that leaks once per activation shows up here
first, as a draw that silently stops working.

## The editing path in a real browser

`zig build web-edit-prove` bundles the page and drives headless Chrome over the
DevTools protocol: the page opens the engine on the wasm core, imports stills,
plans a reel, opens it as a project, paces an export and writes the project out
as a document and reads it back. The page title carries the result and the
proof fails on anything but a pass.

```
zig build wasm-emscripten    # the core the page loads, copied in beside it
zig build web-edit-prove
```

It needs a Chrome on the machine and the emscripten vendors synced. The numbers
it prints are the same ones the device slice reports, which is the point: one
project behaves the same on a phone and in a browser.

## The preview in every browser engine

`sdk/ts/demo/prove-browsers.ts` drives chromium, firefox and webkit through
Playwright against the demo page and reads the proof the page writes into its
own title: the camera frames it drew, the rate it held and the centre pixel it
wrote. Each engine is handed a camera the way it accepts one, the drawn one for
the engine that ships no fake device, and the page's path is the same in all
three.

```
bun run sdk/ts/demo/prove-browsers.ts http://localhost:8932/index.html
```

The tracking module is built with plain simd only, because one engine refuses a
module that asks for relaxed simd and so could not load the module at all, and
the page holds a camera whose playback was refused until the first touch or key
rather than ending the preview.

## The whole pipeline on a device

`zig build android-pipeline` builds the probe that measures what a live session
really costs: a photograph decoded on a host (`zig build frame-dump`) and
carried over as rows, fed at camera cadence through face tracking,
segmentation, the active look's own draw and the audio mix, frame by frame.

```
adb push zig-out/device-frame.rgba .models/face_landmarker.task \
        .models/selfie_multiclass.tflite /data/local/tmp/
adb push zig-out/android/probe/gosslens-pipeline-device /data/local/tmp/
adb shell GOSS_RENDER_BACKEND=gles /data/local/tmp/gosslens-pipeline-device \
        /data/local/tmp/libgosslens.so /data/local/tmp/lens-packages/<a look> 150
```

It reports each stage at the middle and at both tails, the most the process ever
held, and whether a face was tracked, and it fails when the whole pipeline costs
more than a thirtieth of a second at the ninety-fifth frame or more than a frame
and a half at the ninety-ninth. A frame count past a few hundred is how a
session's own endurance is measured: the run must end clean and its tails must
not drift.

## The working space

Every stage that touches colour works in one space, written down rather than
assumed: linear light on Rec.2020 primaries at D65, with diffuse white at 203
candela per square metre where BT.2408 puts it, and a peak of 1000.

A signal arriving is brought into that space and a signal leaving is taken from
it. Two rules follow, and both are tested:

- Coming down to a dimmer peak tone maps the highlights, so a round trip
  through a brighter profile is not an identity. It keeps its order and stays
  in range, which is what a tone map promises.
- Moving between two high dynamic range profiles does not tone map, because the
  highlights have somewhere to go.

## Somebody else's plugin, through this host

The effect host is proved by running an effect this project did not write. The
published contract's own repository is pinned by commit, its headers are
translated once into the engine, and its Invert example is compiled from that
tree unmodified and driven through the host end to end.

What the run exercises: the plugin's own identifier read back from its
structure, the suites it asks for by name and version, load, describe, describe
in context, create instance, a bound source and output image, render over a
window, and the inverse written into all four channels. A second effect,
written here against the same headers, adds two sources, a parameter read at the
time being rendered, a region of definition and an identity answer.

Translating the published headers rather than transcribing them is what the run
is for. A transcription had eight entries where the property suite publishes
eighteen, in a different order, and every suite function a plugin called
arrived at the wrong one. Nothing short of a real plugin shows that.

What the contract defines and this host does not yet answer:
- Interacts, custom parameter drawing and keyboard or pointer events.
- Progress, timeline and message suites past their stubs.
- Pixel depths other than eight bit per channel, and the clip preferences
  negotiation that would choose between them.
- Sequence render, per frame fetching across a sequence, and tiled render
  requests larger than the bound image.
