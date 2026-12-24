# Goss Edit Template, edition get-1.0

## Abstract

A Goss Edit Template (GET) is one JSON document describing how an automatic cut
is paced, what joins its cuts, how a still photograph moves while it is on
screen, and what music the template was written for. It carries no media and no
code. A template, a set of pictures and a track are an edit, and those three
inputs produce the same cut on every platform.

## Status and scope

This edition is normative for documents whose `get` member names the `1` line.
It defines the document syntax, the value space of each member, and what a
conforming reader MUST accept and MUST refuse. It does not define how a planner
chooses between conforming templates, nor how a cut is rendered.

The key words in this document are to be interpreted as described in
[../../README.md](../../README.md).

## Normative references

- RFC 8259, The JavaScript Object Notation (JSON) Data Interchange Format.
- BCP 14 (RFC 2119, RFC 8174), key words for requirement levels.
- RFC 3986, Uniform Resource Identifier (URI): Generic Syntax, for `id` form.
- Goss Transition Registry, edition `transition-1.0`, for transition names.

## Document

A template MUST be a single JSON object. A reader MUST refuse any other
top-level value. A reader MUST refuse a document that is not well-formed JSON.

A member whose name this edition does not define MUST be refused. A reader MUST
NOT ignore an unknown member: an author who misspells a member has written a
template that does not say what they meant, and accepting it silently produces
a cut nobody asked for.

A reader MUST refuse a document in which any object holds the same member name
twice. The two values cannot both be the author's intent.

Numbers MUST be finite. A reader MUST refuse an infinity or a NaN wherever a
number is expected, including inside an array.

Where this edition states a range, the range is inclusive at both ends, and a
value outside it MUST be refused rather than clamped. Where this edition states
a count, a document holding more than that count MUST be refused rather than
truncated: a template read short is not the template that was written.

A template that is refused for any reason MUST be refused whole. A reader MUST
NOT expose a partially read template.

## Members

| Member | Required | Type | Value space |
|---|---|---|---|
| `get` | yes | string | `1.` followed by a revision, for example `1.0`. A reader of this edition MUST refuse any other line. |
| `id` | yes | string | 1 to 47 bytes of UTF-8, reverse-DNS by convention. |
| `version` | no | string | 1 to 15 bytes, decimal digits and `.` only. Compared as numbers per section Versions. Default empty. |
| `display_name` | no | string | 1 to 47 bytes of UTF-8. Defaults to `id`. |
| `cadence` | yes | array of number | 1 to 16 entries, each `0.25` to `32`. |
| `transitions` | no | array of object | 0 to 8 entries. Each has `kind`, a registered transition name, and OPTIONAL `beats`, `0` to `8`. |
| `palette` | no | array of string | 0 to 8 registered transition names. |
| `order` | no | string | `given` or `build`. Default `given`. |
| `clips` | no | object | `min` and `max`, each a whole number `1` to `4096`, with `min` not above `max`. |
| `photo_motion` | no | string | `none`, `auto`, `zoom_in`, `zoom_out`, `pan_left`, `pan_right`. Default `auto`. |
| `motion_amount` | no | number | `0` to `0.5`, as a fraction of the frame. Default `0.12`. |
| `speed` | no | number | `0.25` to `4`. Default `1`. |
| `start` | no | string | `downbeat`, `beat` or `section`, the first bar line, the next beat, or the first passage change after the intro. Default `downbeat`. |
| `music` | no | object | `tempo_min` and `tempo_max` in beats per minute, `0` to `400`; `energy_min` and `energy_max`, `0` to `1`. A maximum below its minimum MUST be refused. |

## Cadence

Entries are used in order and repeated once the list runs out, so a template
with three entries paces the fourth cut by the first entry. Cuts accumulate in
beats, not in time, so a fractional cadence does not drift off the grid.

## Transitions

A transition names what joins two cuts. Names come from the transition
registry, not from this document, and a reader MUST refuse a name the registry
does not carry. `beats` is how long the join lasts; a transition that does not
overlap its neighbours MUST ignore `beats`.

`palette` is the set a planner may draw from, chosen on the pair of shots and
the beat a cut lands on. An empty palette means the `transitions` sequence is
walked in order.

## Versions

A `version` is compared by its numbers, not by its text: each run of digits
between dots is a number, a missing part counts as zero, and `1.10.0` is later
than `1.9.0`.

Identity is `id`. A registry holding a template under an `id` MUST replace it
only with a later `version`. It MUST accept the same `version` only when the
document is the same template, compared over its parsed content rather than its
bytes, so reformatting is not a change. It MUST refuse an earlier `version`.

## Conformance

A conforming reader accepts every vector in `vectors.json` marked `accept`,
reads back the field values that vector states, and refuses every vector marked
`refuse`. The reason text in a refusal vector is informative; the refusal is
normative.

## Errata

None.

SPDX-License-Identifier: Apache-2.0
