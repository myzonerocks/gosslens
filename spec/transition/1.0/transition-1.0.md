# Goss Transition Registry, edition transition-1.0

## Abstract

A transition is how one shot gives way to the next. This edition defines the
registry a document names a transition from, and the sampling contract a
conforming engine draws it by, so that two engines drawing the same named
transition draw the same join.

## Status and scope

This edition defines transition identity, the endpoint rule, and the per-pixel
sampling contract for the transitions it registers. It does not define how a
planner chooses a transition, nor the shader dialect an implementation compiles
to.

The key words in this document are to be interpreted as described in
[../../README.md](../../README.md).

## Normative references

- BCP 14 (RFC 2119, RFC 8174), key words for requirement levels.
- GL Transitions community specification, for the progress and sampling
  contract this edition adopts.
- SMPTE transition types as carried by OpenTimelineIO, for document
  interchange.

## Identity

A transition is named, not numbered. The name is the identity a document, a
template and a package all carry, and it MUST NOT change once published. An
index into the registry is an implementation detail and MUST NOT appear in an
interchange document.

A document that names a transition the registry does not carry MUST be refused.

## How a transition is described

A transition is a name and a recipe. The recipe names the behaviour the
transition draws and the parameters that behaviour reads: the angle a wipe or a
slide sweeps along, as turns of a full circle; the reach a zoom pushes, as a
fraction of the frame; the colour a flash throws.

| Behaviour | What it draws |
|---|---|
| `cut` | The frame either has changed or has not; no point is ever a blend. |
| `mix` | Both frames in place, blended by progress. |
| `wipe` | A hard edge sweeping along the angle; a point belongs wholly to one frame. |
| `slide` | Both frames moving along the angle, the incoming one pushing the outgoing one off. |
| `zoom` | Both frames scaling about the centre by the reach. |
| `flash` | The colour thrown over the swap, peaking halfway. |

An implementation MUST allow a transition to be registered by name and recipe
at run time, and a registration MUST NOT require a change to its binary
interface or to any of its bindings. A name already registered MUST be refused
rather than shadowed.

## Registered transitions

| Name | Overlaps | OTIO type |
|---|---|---|
| `cut` | no | `SMPTE_Cut` |
| `crossfade` | yes | `SMPTE_Dissolve` |
| `wipe` | yes | `Custom` |
| `slide` | yes | `Custom` |
| `flash` | yes | `Custom` |
| `zoom` | yes | `Custom` |

`overlaps` says whether the two shots either side share time. A `cut` does not:
a plan that treats every transition as an overlap loses time from the reel.

## Sampling

A transition is evaluated at a point and an instant. The point is `uv`, with
both axes normalized `0` to `1` and the origin at the top left. The instant is
`progress`, from `0` to `1`. An implementation MUST clamp a progress outside
that range rather than extrapolate.

An evaluation yields four values: `from_uv`, where the outgoing frame is read;
`to_uv`, where the incoming frame is read; `mix`, how much of the incoming
frame shows; and `flash`, how much white is thrown over the blended result.
The result at a point is

```
rgb = mix(from(from_uv), to(to_uv), mix)
rgb = mix(rgb, white, flash)
```

### Endpoints

At `progress = 0` an evaluation MUST yield the outgoing frame untouched:
`from_uv = uv`, `mix = 0`, `flash = 0`. At `progress = 1` it MUST yield the
incoming frame untouched: `to_uv = uv`, `mix = 1`, `flash = 0`. A transition
that fails either endpoint shows a seam at a join, and MUST NOT be registered.
The frame that is not shown at an endpoint MAY be sampled anywhere, since
`mix` hides it.

### What each transition does

Each registered transition MUST be distinguishable from every other by its
evaluation. A transition drawn as an opacity ramp regardless of its name does
not conform. Two transitions MAY share a behaviour when their parameters
differ: a wipe sweeping down is not the wipe sweeping across.

- `cut`: neither frame moves and no pixel is ever a blend of both. `mix` is `0`
  or `1`.
- `crossfade`: neither frame moves. `mix` is `progress` at every point.
- `wipe`: neither frame moves. A hard edge sweeps from `uv.x = 0` to `1`, and a
  point belongs wholly to one frame: `mix` is `1` where `uv.x <= progress` and
  `progress` is past `0`, so the endpoint rule holds at the left edge.
- `slide`: both frames move along `x` by `progress`, the incoming frame
  entering from the right and pushing the outgoing frame off to the left. A
  point belongs wholly to one frame: `mix` is `1` where the incoming frame's
  left edge has passed it and `progress` is past `0`.
- `flash`: no pixel is a blend of the two frames. `flash` rises to `1` at
  `progress = 0.5` and falls back to `0`, and the swap happens behind it.
- `zoom`: both frames scale about the centre of the frame. The outgoing frame
  pushes in as the incoming frame settles out of being too close, and `mix` is
  `progress`.

## Importing a shader written to the upstream contract

A file written to the GL Transition contract is read before it is imported,
and the read decides. A file MUST carry a licence line to be importable. Its
body MUST stay inside the subset an implementation compiles: the frame reads
`getFromColor` and `getToColor`, `progress` and `ratio`, the listed built-in
calls, functions the file itself defines, and loops counted to a literal
bound. A sampler the implementation binds no texture for, a loop that waits on
a value, and a call to a function nothing defines are each refused by name
rather than translated and hoped about.

A library is qualified file by file: every file is read, classified, and
reported with its author, its licence, its declared parameters, and the first
reason it cannot be imported where that is the answer. `library/` beside this
text carries files written to the contract covering the shapes the upstream
library takes, and the conformance suite qualifies each of them. An importable
file MUST yield a pass source; a refused file MUST yield none.

## Conformance

A conforming implementation yields, for every vector in `vectors.json`, the
values that vector states, within the stated tolerance. Each registered
transition MUST satisfy the endpoint rule, and MUST differ from every other
registered transition at some point and instant. Every file in `library/` MUST
qualify as this text says, and a refusal MUST name which rule it broke.

## Errata

None.

SPDX-License-Identifier: Apache-2.0
