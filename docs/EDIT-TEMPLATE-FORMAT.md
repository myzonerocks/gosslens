# The edit template format

An edit template is a single JSON document, the GET (Goss Edit Template). It
says how an automatic cut is paced, what it cuts with, how a still photo moves
while it is on screen, and what music it was written for. It carries no media
and no code: a template plus a set of pictures plus a track is an edit, and the
same three inputs always produce the same cut on every platform the engine
targets.

The format is defined by its published edition,
[spec/get/1.0/get-1.0.md](../spec/get/1.0/get-1.0.md), and the test vectors
beside it. Where the edition and an implementation disagree, the implementation
is the defect. This document is the guide to writing one; the edition is what a
reader must obey. The reference reader is
[core/edit/template.zig](../core/edit/template.zig), and it runs every vector
the edition carries. The
templates the engine ships are in
[core/edit/templates/](../core/edit/templates/) and are themselves the
format's worked examples. Nothing here depends on a hosted service, and a
template is meant to be forked.

## Shape

A template is one JSON object with these top-level fields.

| Field | Required | Meaning |
|---|---|---|
| `get` | yes | Format version, `"1.x"`. This runtime reads the `1` line. |
| `id` | yes | Stable reverse-DNS identifier, e.g. `com.example.punchy`. Up to 48 bytes. |
| `version` | no | The template's own version, dotted digits up to 15 bytes. It is read as numbers, so `1.10.0` is past `1.9.0`. |
| `display_name` | no | Human-facing name, up to 48 bytes. Defaults to the id. |
| `cadence` | yes | How many beats each cut lasts, as a list that repeats. |
| `transitions` | no | How each cut opens, as a list that repeats alongside the cadence. |
| `palette` | no | Transitions the template permits, chosen on the shots either side and the beat, rather than walked in order. |
| `order` | no | How the chosen media is laid out along the reel: `given` or `build`. |
| `clips` | no | The media count the template was written for. |
| `photo_motion` | no | How a still moves while it is on screen. |
| `motion_amount` | no | How far it moves, as a fraction of the frame. |
| `speed` | no | The playback rate a clip runs at. |
| `start` | no | Where in the track the first cut lands. |
| `music` | no | The tempo and energy the template suits, which is how a track is chosen for it. |

A member the format does not define is refused, so a misspelling is a refusal
rather than a silent default. A member repeated inside one object is refused. A
list longer than the format carries is refused rather than shortened, and a
number outside its range is refused rather than clamped. A template that fails
to parse is refused whole: no half-read template ever reaches the planner.

## Cadence

```jsonc
"cadence": [1, 1, 2]
```

A list of beat counts, each from `0.25` to `32`, used in order and repeated
once it runs out. The list above holds the first shot for one beat, the second
for one, the third for two, then starts again. Cuts accumulate in beats rather
than in time, so a fractional cadence never drifts off the grid over a long
reel.

Up to 16 entries.

## Transitions

```jsonc
"transitions": [{"kind": "cut"}, {"kind": "crossfade", "beats": 0.5}]
```

One entry per cut, repeating the same way the cadence does. `kind` is a transition this build draws, by name. Ask the engine which
names it knows rather than writing an index down: the names are the contract
and the numbers are not. `beats` is how long the
transition takes, from `0` to `8`, defaulting to `0`.

Two rules the planner enforces rather than the author:

- The first cut always opens on a hard cut. There is nothing to come from.
- A transition never takes more than half the cut it opens.

Up to 8 entries. A template with no transitions cuts hard throughout.

## Palette

```jsonc
"palette": ["cut", "crossfade", "zoom"]
```

A palette says what a template permits rather than what it walks in order. Give
one and the planner chooses from it on the pair of shots either side of the cut
and the beat it lands on: a hard cut on a hard-struck beat, a push where a close
shot follows a close shot, a crossfade pulling out to a wide one or landing on a
soft beat. It never draws a transition the palette does not hold, and a template
with no palette keeps walking `transitions` in order.

Up to 8 names, from the same set `transitions` takes.

## Order

```jsonc
"order": "build"
```

How the chosen media is laid out along the reel.

- `given`, the default, keeps the caller's order. A hand-picked set usually
  means something by its order, and this leaves it alone.
- `build` opens on an establishing shot, holds the strongest back for the first
  section change, and climbs into it.

Either way near-identical neighbours are penalised rather than barred, so twenty
photographs of one thing still cut. Similarity is measured on the embedding a
learned pass or a host's own tagger filled; where none was filled, nothing is
called alike.

## Clips

```jsonc
"clips": {"min": 3, "max": 16}
```

The media count the template was written for. When a selection holds more than
`max`, the weakest are shed and the rest keep the order they were given in,
because a selection's own order usually means something. When it holds fewer
than `min` the template still cuts; the count is a preference, not a gate, and
what really bounds the reel is how much music is left.

## Photo motion

```jsonc
"photo_motion": "auto",
"motion_amount": 0.12
```

`photo_motion` is one of:

| Value | What it does |
|---|---|
| `none` | The frame is held still. |
| `auto` | Zooms in and out by turns, toward the busiest part of the picture. |
| `zoom_in` | Opens wide and closes on the subject. |
| `zoom_out` | Opens on the subject and pulls back. |
| `pan_left` | Slides across toward the left. |
| `pan_right` | Slides across toward the right. |

`motion_amount` is how far it moves, `0` to `0.5` of the frame, defaulting to
`0.12`. Every rectangle the planner emits stays inside the frame, so a move
toward a subject in the corner stops at the edge rather than reading off it.

The planner reports the move as two normalized source rectangles, the one the
cut starts on and the one it ends on. A host interpolates between them however
it likes; the engine makes no claim about the easing.

## Speed

```jsonc
"speed": 1.0
```

The rate a clip plays at, `0.25` to `4`. A clip with less material than its cut
wants slows down to fill it, to half speed at the slowest, and the planner
reports the speed it settled on per cut.

## Start

```jsonc
"start": "downbeat"
```

Where the first cut lands:

| Value | Where |
|---|---|
| `downbeat` | The track's first bar line, which is what a listener hears as the beginning. |
| `beat` | The first beat, bar line or not. |
| `section` | The first passage change after the opening, so a reel starts on the drop. Falls back to the downbeat when the track has no change. |

## Music

```jsonc
"music": {"tempo_min": 105, "tempo_max": 190, "energy_min": 0.45, "energy_max": 1.0}
```

What the template was written for. A template that names no range takes
anything. When the caller lets the engine choose a track, a track inside the
range wins a clear margin over one that merely feels similar, so a slow song
never lands under a fast cut.

`energy` is the first axis of the cross-modal descriptor described below.

## How a track is chosen

Every track is reduced once to a small descriptor: a beat grid and four axes.
The axes are the same for a picture and for a piece of music, each from 0 to 1,
and each pairs the two senses rather than inventing a correspondence:

| Axis | For a picture | For a track |
|---|---|---|
| `energy` | contrast times colourfulness | loudness times how hard it is struck |
| `pace` | a video's motion, or a still's edge density | tempo across the range a montage can cut to |
| `brightness` | mean luma | spectral centroid |
| `warmth` | red against blue | low band against high |

A set of pictures averages to one descriptor, and the track nearest it wins,
with the template's own music range weighing in. The whole descriptor is about
eighty bytes, so a catalogue measures each track once at ingest and ships the
descriptor beside it: choosing a song on a phone then needs no audio at all.

## What the engine will not decide

A template says how to cut. It does not name a track, own a catalogue, or carry
licensing. Those belong to whoever ships the music.

## Worked example

```jsonc
{
  "get": "1.0",
  "id": "goss.alpha.beat-sync-pop",
  "version": "1.0.0",
  "display_name": "Punch",
  "cadence": [1, 1, 2],
  "clips": {"min": 3, "max": 16},
  "transitions": [{"kind": "cut"}, {"kind": "cut"}, {"kind": "flash", "beats": 0.25}],
  "photo_motion": "zoom_in",
  "motion_amount": 0.16,
  "speed": 1.0,
  "start": "downbeat",
  "music": {"tempo_min": 105, "tempo_max": 190, "energy_min": 0.45, "energy_max": 1.0}
}
```

## Limits

| Limit | Value |
|---|---|
| Template document | 16 KiB |
| JSON nesting depth | 8 |
| `id` and `display_name` | 48 bytes each |
| `cadence` entries | 16 |
| `transitions` entries | 8 |
| Cuts in one plan | 64 |

## Registering one

A host hands the JSON to `goss_engine_template_register` and the engine returns
the index it took. The built-ins are already registered, and
`goss_engine_template_count` with `goss_engine_template_at` is how a host draws
the row a viewer picks from. See [API.md](API.md) for the calls.

## Registration

An id is the identity a template keeps; the index an engine hands back is that
engine's alone and moves as templates arrive. Ask for a template by id when the
answer has to survive a restart.

Registering an id the engine already holds is governed by the version. A later
version replaces the one held, at the same index, so a host that ships an
update does not leave two templates answering one name. The same version is
accepted only when it is the same template: a digest is taken over the template
as parsed, not as written, so reformatting changes nothing and a changed value
is refused. An earlier version is refused.
