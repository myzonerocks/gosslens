# Goss Lens Format, edition glf-1.0

## Abstract

A Goss Lens Format (GLF) document declares, as data, what a lens needs, what it
draws and what makes it move. No code ships in a lens. The same document runs
byte-identically on every platform the engine targets.

## Status and scope

This edition is normative for documents whose `glf` member names the `1` line.
It defines the document syntax, the required members, the capability contract,
the document limits, and what a conforming reader MUST accept and MUST refuse.
Node and trigger semantics beyond their declared shape are the subject of the
node registry; this edition defines how a reader treats a node it does not
implement.

The key words in this document are to be interpreted as described in
[../../README.md](../../README.md).

## Normative references

- RFC 8259, The JavaScript Object Notation (JSON) Data Interchange Format.
- BCP 14 (RFC 2119, RFC 8174), key words for requirement levels.
- Semantic Versioning 2.0.0, for the form of `version` and `engine_compat`.

## Document

A lens MUST be a single JSON object. A reader MUST refuse any other top-level
value, and MUST refuse a document that is not well-formed JSON.

A document MUST NOT exceed 262144 bytes, and MUST NOT nest deeper than 32
levels. A reader MUST refuse either, and the refusal MUST name the limit.

A reader MUST refuse an incomplete or ill-typed document with one or more
diagnostics, each carrying a JSON Pointer to the member at fault. A reader MUST
NOT return a partially read manifest, MUST NOT read outside the document, and
MUST NOT exhaust the stack on nesting. These hold for arbitrary input: a lens is
untrusted.

## Required members

| Member | Required | Type | Value space |
|---|---|---|---|
| `glf` | yes | string | `1.` followed by a minor. A reader of this edition reads any `1` minor and MUST refuse another line. |
| `id` | yes | string | Reverse-DNS by convention, non-empty. |
| `version` | yes | string | The lens's own version. |
| `display_name` | yes | string | Non-empty. |
| `engine_compat` | yes | string | An engine version range, for example `">=0.5"`. A reader MUST refuse a lens whose range excludes the running engine, and MUST refuse a lens that states no range: a lens that names no engine has not been run against one. |
| `capabilities` | no | array of string | Each MUST be a capability this edition defines. |
| `parameters` | no | array of object | At most 256. |
| `nodes` | no | array of object | At most 128. |
| `triggers` | no | array of object | At most 256. |

A member this edition does not define is informative: a reader MAY ignore it, so
a lens authored against a later minor still runs. A capability, parameter type,
trigger action or node type that is named but not defined is not informative,
and the rules below say what happens to each.

## Capabilities

`capabilities` is a declared surface, not a hint. A lens MUST NOT observe an
input it did not declare, and a reader MUST enforce that rather than trust the
lens. A reader MUST refuse a capability name this edition does not define: an
unknown capability is an input the lens believes it has.

## Parameters

A parameter MUST carry a `name`, a `type`, and a `default` of that type.
Numeric types MUST carry `min` and `max`, and a reader MUST hold values within
them. Parameters are the only mutable state a lens carries.

## Nodes

A node MUST carry an `id` unique within the document and a `type`. An `inputs`
member naming a node id the document does not declare MUST be refused.

The node types this edition defines are listed in
[nodes.json](nodes.json), by the name a document carries and the identifier the
engine knows it as. An implementation's own registry MUST agree with that
catalogue; this one is checked against it in the build.

A node member this edition defines is read; a document of this minor that
carries a member it does not define MUST be refused, naming the member, because
a misspelled anchor or weight drew nothing and said nothing. A document naming a
later minor keeps the forward compatibility the document rules give it: its
extra node members are informative and MAY be ignored.

A model node names what it rides with `anchor`: `face`, `body`, `hand`, `pet`,
`skeleton` or `world`. A hand-anchored node also carries `hand_joint`, the
tracked hand's own landmark index, and draws once per tracked hand at that
joint, turned by the joint's own bone, so a ring sits on a finger and a watch on
a wrist. A body-anchored node MAY carry `body_joint`, the tracked body's own
landmark index: it is then drawn at that joint, turned by the bone that reaches
it, rather than at the torso the body anchor places by default, so a shoe rides
an ankle and a bag a shoulder. A `body_joint` outside the tracked body's
landmark range MUST be refused. A body-anchored node MAY instead carry `fit`:
it is then placed by the figure's measured shoulders and torso rather than by
one uniform torso scale, so a garment is cut to the person wearing it.

An anchored model MAY carry `sway`, a spring with `stiffness`, `damping` and
`reach`: the node is then drawn where it has trailed to rather than on its
anchor, and it MUST NOT trail further than `reach` from it.

A node whose `type` is outside the catalogue MUST NOT draw. Activation reports
that node and the reason, and fails unless the node declared
`"optional": true`, in which case the rest of the lens draws and activation
succeeds. A reader MUST NOT silently drop such a node.

## Determinism

Screen-space values are normalized `0` to `1` with the origin at the top left.
Given the same document, the same inputs and the same frame timings, a
conforming engine MUST produce the same bytes on every platform. A difference is
a defect, not a tolerance.

## Conformance

A conforming reader accepts every vector in `vectors.json` marked `accept`,
reads back the field values that vector states, and refuses every vector marked
`refuse`. The reason text in a refusal vector is informative; the refusal is
normative.

A `blend.pass` node's scene is the asset named by its stem. An implementation
MUST accept a still picture there, and MAY accept an animated clip, which it
then plays on the lens's own clock so a replaced background moves rather than
standing still. The scene's light is read from the clip's first frame.

A `blend.pass` node MAY carry `blend` with a `min_confidence`: the share of the
subject matte that must be decisive rather than halfway before the composite
draws. Below it the node MUST take its stated `fallback` rather than compose a
cut it cannot support, and an implementation MUST carry that confidence
through rather than switch at the line: a reading just above the floor
composes proportionally, so a matte wandering across it does not flicker, because a guessed edge through a person is worse than no
cut at all. The fallback is `frame`, which keeps the frame the node was given,
or `cover`, which draws the backdrop whole: a document whose point is to hide a
room MUST be able to say that holding the frame is the wrong answer. A node MAY
also carry `match`: `camera` places its scene by the camera that is filming,
reading the submitted focal length for how much of the scene fits and the
submitted gravity for where its horizon sits. A `shadow` block states the
direction, reach and strength of the subject's contact shadow, so a scene lit
from one side throws the shadow to the other. A `relight` amount states how
far the scene's own light may shape the subject in front of it; an
implementation MUST derive that light from the scene itself and MUST carry a
confidence, so a scene that reads no direction leaves the subject untouched.
A `region` names the matte channel the scene may replace, so a document can
put a new sky behind a street and leave the street as the camera saw it. A
document that names none replaces everything the subject is not, and a name
the edition does not carry MUST be refused.
A `person` index states which tracked person the composite keys, counted from
zero in submission order, with everybody keyed when the document says nothing.
An implementation MUST give a matte pixel to whoever stands nearest it, so the
people the document did not key give way to the scene.
A `stand_at` depth states where the subject stands in the scene's own depth,
one at the front and zero at the back. A scene MAY ship a depth picture beside
it, and an implementation that reads one MUST draw whatever stands nearer than
`stand_at` over the subject, so a person walks behind what is in the room.
A `parallax` amount states how far the scene answers the person standing in
it: an implementation MUST slide the scene against the subject's own place
across the frame, so stepping one way opens the room the other way.
A `reflect` amount states how far the scene behind the subject is thrown
back onto the side of them facing it; an implementation MUST read that colour
from the scene itself rather than from a guess, and MUST confine it to the
subject's own edge. A `look` amount states how far the scene is drawn to the camera that is
filming: an implementation MUST read the softness and grain of the submitted
footage and MUST carry them into the scene, so a scene pasted into soft
footage does not read as the one sharp thing in the frame. An implementation
MUST also carry the footage's own average colour into the scene, so a room shot
under one light is not composited into footage shot under another at the colour
it was shot, and MUST weigh that colour by how much of the frame was neither
crushed nor blown out, so an average the sensor invented moves nothing. It MAY also carry the footage's own motion into the scene, so a backdrop smears
the way the camera filming it does, and its own depth of field, read as the
detail where a subject stands against the detail at the frame's edges, so a
scene behind a subject shot wide open is as soft as the room behind them was.

A `face.swap` node wears a face a viewer could take for a real person. Such a
node MUST say where that face came from: `synthetic`, `original`, or
`consented`. A document that wears a face and names none MUST be refused
rather than drawn, and an implementation MUST publish what it was told so a
host can disclose it. `disclose` is true unless the document says otherwise.

## Errata

- An unknown node member is refused for a document of this minor, and the
  anchors a model node may name are written down, including the hand joint a
  worn accessory rides and the sway a hanging one trails by.
- A body-anchored model node may name the body joint it rides, so a piece worn
  on a limb is placed by that joint rather than by the torso, and may ask to be
  fitted to the figure's own measurements.
- A worn model node may state how wide the real piece is, in millimetres, and
  an implementation MUST publish that statement rather than infer a size.
- A composite may state the matte confidence it refuses to draw below, which
  way it fails, and whether its scene is placed by the camera filming it.
- A face a document wears says where it came from, and a document that wears
  one and says nothing is refused.
- A composite's scene may be an animated clip rather than a still picture, may
  answer the subject's own place across the frame, may carry a depth the
  subject stands inside rather than always in front of, and may key one named
  person out of several in frame, and may replace one named region of the room
  rather than all of it.
- A composite may state how far its scene is relit by the scene's own light,
  how far that scene reflects back onto the subject's edge, and how far it is
  drawn to the filming camera's softness, grain and depth of field.

SPDX-License-Identifier: Apache-2.0
