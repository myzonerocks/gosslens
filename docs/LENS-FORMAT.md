# The lens format

A gosslens lens is a single JSON document, the GLF (Goss Lens Format). It
declares what a lens needs, what it draws, and what makes it move, and nothing
else: no code ships in a lens, only data the engine interprets. The same
document runs byte-identically on every platform the engine targets, because the
runtime that reads it is the same Zig core everywhere.

The format is defined by its published edition,
[spec/glf/1.0/glf-1.0.md](../spec/glf/1.0/glf-1.0.md), and the test vectors
beside it. Where the edition and an implementation disagree, the implementation
is the defect. This document is the guide to writing a lens; the edition is what
a reader must obey. The reference reader is
[core/lens/manifest.zig](../core/lens/manifest.zig), and it runs every vector
the edition carries. The
format is versioned so a lens authored today keeps working, and it is meant to be
forked: nothing here depends on a hosted service.

## Shape

A lens is one JSON object with these top-level fields.

| Field | Required | Meaning |
|---|---|---|
| `glf` | yes | Format version, `"1.x"`. This runtime reads the `1` line; a newer minor degrades rather than failing. |
| `id` | yes | Stable reverse-DNS identifier, e.g. `com.example.mylens`. |
| `version` | yes | The lens's own semantic version. |
| `display_name` | yes | Human-facing name. |
| `engine_compat` | no | An engine version range, e.g. `">=0.5"`, refused if the running engine falls outside it. |
| `capabilities` | no | The inputs the lens is allowed to touch (see below). A lens reaches nothing it did not ask for. |
| `parameters` | no | Named, typed, bounded values the lens exposes for the host and its own triggers to drive. |
| `nodes` | no | The render and effect graph. |
| `triggers` | no | What reads signals and drives parameters or actions over time. |
| `volume`, `gestures`, `hdr`, `antialias`, `light` | no | Optional scene declarations: an interaction volume, custom hand gestures, a request for the high-dynamic-range compositing chain, and a scene light. |

## Capabilities

`capabilities` is the lens's declared surface: `face`, `hands`, `segmentation`,
`world`, `audio_level`, and the others the parser enumerates. It is an opt-in
list, not a hint. A lens that does not declare `face` never sees a face landmark,
so a reviewer reads one array to know what a lens can observe, and the engine
enforces it rather than trusting the lens.

## Parameters

Each parameter has a `name`, a `type`, a `default`, and, for the numeric types, a
`min` and `max` the engine clamps into. The types are the small closed set the
parser accepts (`float`, `int`, `color`, and the rest). A parameter is the only
mutable state a lens carries: the host sets it, a trigger ramps it, a script
writes it, and the renderer reads it. Nothing else about a running lens changes.

## Nodes

`nodes` is the effect graph. Every node has a `type` and an `id`, and each type
adds its own fields. The types group into a few families:

- **Content**: a glTF model (`model.gltf`), a 2D sprite (`sprite.2d`, from a
  bundled image or from a host source by name, drawn through a `crop` whose
  edges parameters can move), 2D text (`text.2d`, in the built-in font or any
  TrueType font the bundle ships), a vector shape (`shape.2d`, a path of lines
  and curves filled and stroked), a video texture (`video.texture`), an audio
  meter (`meter.2d`, spectrum bars, a waveform or a level bar painted from the
  submitted audio) - the things a lens draws.
- **Image passes**: colour, blur, bloom, grade, relight, stylize, inpaint, and
  the rest of the `*.pass` family - full-frame effects composited in order.
- **Model slots**: `ml.infer` and the ONNX/TFLite variants - a bring-your-own
  model whose output binds to a parameter, a mask, a stylized image, or the
  scene depth. The engine runs the model; the lens names the file and the
  binding, and any model that fits the slot plugs in. The slot's input is one
  square three-channel RGB image, and the ml block's `input_range`, `input_mean`
  and `input_std` declare an export's own preprocessing so its numbers arrive as
  trained. `input_range` takes `unit` for zero to one, the default, `symmetric` for
  minus one to one, and `byte` for zero to two hundred and fifty five, which is what
  a detector exported from TensorFlow with a float placeholder wants: give one of
  those the wrong range and it runs, finds nothing, and reads as working; `input_bgr`
  hands the planes over blue first for a net exported from a Caffe-style toolchain. A `detect`
  block names which tensors hold the boxes, scores, classes and count, and the engine
  then reads what is in frame into the record's `detections` section and publishes a
  detection arriving, leaving, or changing what it is.
- **Logic**: `logic.graph` and the scripting node - deterministic per-tick
  computation with no ambient authority.

A content node says what it rides with `anchor`: `face` puts it on the tracked
face, `body` on the tracked figure, `skeleton` once per bone, `pet` on a tracked
pet's head, `world` on the tracked world, and `hand` on one joint of every
tracked hand. A hand-anchored model also carries `hand_joint`, the index of the
joint in the tracked hand's own landmark order, and draws there turned by that
joint's own bone: a ring sits on its finger, a watch on the wrist, a nail on a
fingertip. A body-anchored model may also carry `body_joint`, the index of the
joint in the tracked body's own landmark order: it then rides that joint, turned
by the bone that reaches it, so a shoe sits on an ankle, a bag on a shoulder and
a brace on a knee. A body-anchored model may instead carry `fit`, which places
it by the figure's measured shoulders and torso, so a garment is as wide as the
person it is worn by. A model with no anchor draws where its own pose puts it.

A `reshape.bank` node sculpts the upper lid as well as the rest of the face:
`eye_fold` runs from a smooth lid to a deep crease, `eye_hood` draws the outer
lid down over the lash line, and `eye_depth` sets the eye deep or prominent.
`jaw_slack` lets the jawline give way to its own weight, the corners and chin
falling and spreading, which is the part of ageing slimming cannot stand in
for.

A `voice.transform` node carries `pitch`, `formant` and `robot`, and past
those a timbre: `tilt` runs the voice bright or dark across its whole
envelope, `nasal` and `chest` move what sits in those two bands. A voice at
the same pitch with another timbre is another voice.

A worn `model.gltf` node may carry `size_mm`: how wide the real piece is
across the part it is sized by, a frame's lens width or a watch case. The
engine publishes what the document stated and measures the body part the piece
rides separately, so a host has both halves of a fit and the engine invents
neither.

A `face.swap` node says whose face it wears: `identity` is `synthetic`,
`original` or `consented`, and `disclose` says whether the change should be
shown to whoever sees it. A swap that names no identity is refused, and a host
reads back what the lens declared.

A `retouch.pass` node carries four modes: `blemish` evens small spots inside
its mask, `shine` mattes a highlight, `age` deepens what the skin already
carries, and `youth` evens it further and lifts it, so ageing and rejuvenation
are one control at either end, and both reach the `neck` under the jaw as
well as the face above it. An `age` retouch also takes `lines`: how deeply
it draws the creases the named region folds into, running the way that
region's own lines run, and `texture`: how much of the skin's own fine grain
it carries, drawn from each pixel's place so it holds still rather than
crawling frame to frame.

A `blend.pass` node's scene may also ship `assets/<stem>-depth.png`, a
greyscale depth where white is nearest; `stand_at` then says how deep into it
the subject stands, and anything nearer draws over them. A node's scene is
`assets/<stem>.png`, or `assets/<stem>.gif` for a scene that moves: the clip plays on the lens clock at its own rate, so a
replaced background is a place rather than a photograph of one.

A `blend.pass` node may carry `blend` with a `min_confidence`: how much of the
subject matte has to be decisive before the composite draws. A reading just above it composes
proportionally rather than snapping on, so a matte wandering across the floor
does not flicker the frame. Below it the pass takes its `fallback`, which is `frame` to keep the camera frame or `cover` to
draw the backdrop whole, so a room somebody is hiding stays hidden when the
matte goes soft. It may also carry `match`: `camera` places the scene by the
submitted focal length and gravity, so a long lens sees less of it and a tilted
phone moves its horizon, while `none` draws it as the flat picture it is. A
`shadow` block says where the subject's contact shadow falls: a `direction`,
how far it `reach`es and how dark it lands, so the ground under a subject
matches the light in the scene behind them.
A `region` names the matte channel the scene replaces, `sky` or `ground` or
any other channel, leaving the rest of the frame as filmed. A `person` index keys one of several people in frame, counted from zero in
submission order: a matte pixel belongs to whoever stands nearest it, and
everybody else gives way to the scene. A `relight` amount lets the scene's own light shape the subject in front of
it, a `reflect` amount throws the scene's colour back onto the side of the
subject facing it, a `parallax` amount slides the scene against where the
subject stands so the room answers them, and a `look` amount draws the scene to the softness, grain, motion, tone and
depth of field the engine reads off the submitted footage, so a composite
belongs to one camera. A `focus` states a depth of field of its own, and the
scene takes whichever of the two leaves more of the room soft. The tone match
carries the reading's own certainty: footage at the top or bottom of the
sensor's range has lost the colour it held, and the scene moves by what the
average is worth rather than by all of it.

An anchored model that hangs rather than rides carries `sway`: a spring with a
`stiffness`, a `damping` and a `reach`, so an earring trails the head, catches
up when it stops, and never leaves the body it hangs from.

A node member this edition does not define is refused, naming the member: a
misspelled anchor used to draw nothing and say nothing.

Every node takes `"optional": true` to declare itself best effort: a resource it
cannot draw without then degrades that node, and activation still answers that the
lens is ready. Without it a node that loses its shader, asset or model makes
activation answer `GOSS_LENS_NODE_FAILED`, with the node and the reason readable
from the node reports. The lens decides which of its nodes it can live without;
the engine no longer assumes all of them.

The node types are listed in
[spec/glf/1.0/nodes.json](../spec/glf/1.0/nodes.json), and the fields each
type's own settings object carries are in
[spec/glf/1.0/node-fields.json](../spec/glf/1.0/node-fields.json): the name,
the kind, whether a document must carry it and the default it takes otherwise.
Both are checked against the engine's own registry and structs in the build,
and the field schema is written from those structs by `zig build node-fields`
rather than kept by hand. This document names the families and what their
fields mean. A node whose type is outside the catalogue never draws:
activation names that node and the reason, and fails unless the node declared
itself optional.

## Triggers

A trigger is a `when` and an `action`. The `when` is a signal expression over the
capabilities the lens declared - a face blendshape crossing a threshold, a hand
gesture, a beat, a tap, a geofence, the lens clock. The `action` is one of the
closed set the parser accepts: ramp a parameter, set a parameter, play a sound,
activate content, and so on. Triggers are how a lens moves without carrying code:
the engine evaluates the expression each frame and applies the action.

The signals a lens can read include what the frame says, which is how a lens
reacts to a sign rather than to a face:

| Signal | Reads |
|---|---|
| `text.present` | whether the frame says anything at all |
| `text.matches('exit')` | whether the reading contains a phrase, lowered on both sides so the case a sign is painted in does not matter |
| `text.changed` | whether what the frame says differs from last tick, so a lens acts on a change rather than on every frame of the same sign |

And how sure the engine is of what it tracks, so an effect fades with its
subject instead of cutting out on one dropped frame:

| Signal | Reads |
|---|---|
| `face.confidence`, `hands.confidence`, `body.confidence` | the presence score behind each stream, 0..1, decaying through the engine's hold window after the subject is lost |
| `face.emotion('happy')` | a 0..1 score for one expression class (neutral, happy, sad, surprised, angry) blended from the blendshapes that carry it |
| `audio.band('bass')`, `audio.spectrum(i)` | one of eight spectrum bands as a 0..1 level, by name from `sub` to `air` or by index, so any parameter can ride any part of the sound |
| `input.x`, `input.y` | the axis a joystick pad sprite's drag produces, -1..1, for a game lens whose character a `model.gltf` controller walks |
| `scene.active('menu')` | which named scene a `switch_scene` action last showed |

A lens imports other lenses as `components`: each entry names a bundle under
the parent's `components/` directory and an id its names are prefixed with,
and maps the component's parameters onto the parent's, so a reusable effect
(a glow, a frame, a game widget) composes into any lens without copying it.

A lens with several arrangements declares `scenes`, named groups of node ids
with an `initial_scene`, and flips between them with a `switch_scene` action;
a `z_order` on a content node draws it over or under its neighbours whatever
the declared order; and a parameter with an `info_source` takes the host's
latest value for that key each tick, so a score or a gift count the app feeds
drives any effect with no script.

## Coordinates and determinism

Screen-space values are normalized `0..1` with the origin at the top-left. World
content is placed in the submitted world pose. Given the same lens, the same
inputs, and the same frame timings, the engine produces the same bytes out on
every platform; the conformance harness pins this for the generative and tracking
paths, and any drift is a conformance failure, not a tolerance.

## What a package carries

A bundle is `manifest.json` beside `shaders/`, `assets/`, `sounds/`,
`components/` and `templates/`. A template under `templates/` is an edit
template in the format
[spec/get/1.0/get-1.0.md](../spec/get/1.0/get-1.0.md) describes, so one package
can carry both the look a lens draws and the way an edit is paced.
[lenses/reference/paper-memories](../lenses/reference/paper-memories) is the
reference: a paper grade, grain and a vignette beside the template that paces
the reel they grade.

## Trust boundary

A lens is untrusted input. The parser fails closed: a malformed document yields a
manifest or typed diagnostics, never a crash, an out-of-bounds read, or a native
stack overflow. That property is fuzzed - a valid manifest is mutated
deterministically thousands of times and re-parsed under a leak-checking
allocator, and the run is part of the same conformance suite - so forking the
format does not mean forking a security review from scratch.

## Authoring

A lens is plain JSON, so it is writable by hand, by a tool, or by the engine's own
`goss_compile_prompt`, which turns a text prompt into a GLF document on device
with no assets. Whatever writes it, the result is the same inspectable document
this file describes, and it runs through the one ABI the SDKs are built on
([API.md](API.md)).
