# Goss Perception Record, edition gsp-1.0

## Abstract

A Goss Perception Record (GSP) is what the engine saw, as bytes a consumer reads
without linking the engine: one record per snapshot, a header followed by
tagged sections. No code travels in a record, only data.

## Status and scope

This edition is normative for records whose magic is `GSP1` and whose schema is
`1`. It defines the byte layout of the header and of a section frame, the
compatibility rule for unknown sections, and what a conforming reader MUST
refuse. The payload layout of each section is given by the section registry
pinned in `vectors.json` and held still by the engine's schema baseline.

The key words in this document are to be interpreted as described in
[../../README.md](../../README.md).

## Normative references

- BCP 14 (RFC 2119, RFC 8174), key words for requirement levels.
- IEEE 754-2019, for `f32` and `f64` fields.

## Byte order

All multi-byte fields are little-endian. A field of eight bytes MUST be aligned
to eight within its payload.

## Header

The header is 20 bytes.

| Offset | Field | Type | Value |
|---|---|---|---|
| 0 | magic | `[4]u8` | `GSP1`. A reader MUST refuse any other value. |
| 4 | schema | `u16` | `1` for this edition. |
| 6 | reserved | `u16` | `0`. A reader MUST ignore its value. |
| 8 | total | `u32` | The whole record in bytes, header included. |
| 12 | snapshot_us | `i64` | When the engine took this, in the clock the frames carry. |

A reader MUST refuse a buffer shorter than the header, a `total` below 20, and a
`total` greater than the buffer it was given. A reader MUST NOT read past
`total`, even when handed a longer buffer.

## Sections

A section is an 8-byte frame followed by its payload.

| Offset | Field | Type | Value |
|---|---|---|---|
| 0 | tag | `u16` | Which section. |
| 2 | version | `u16` | That section's own version, which moves without the schema's. |
| 4 | length | `u32` | Payload bytes. |
| 8 | payload | `[length]u8` | The section's own fields. |

A reader MUST refuse a section frame that does not fit inside `total`, and a
section whose payload extends past `total`.

A reader MUST step over a tag it does not define, using `length`, and MUST NOT
refuse the record for it. That is the whole compatibility rule: an older
consumer reads a newer record by skipping what it cannot name, and a newer
consumer reads an older record with sections absent.

A section whose count is zero MUST still be written when it was asked for:
absent and empty are different facts. Absent means nothing looked; empty means
something looked and saw nothing.

## Sections defined by this edition

| Tag | Name |
|---|---|
| 1 | `frame` |
| 2 | `faces` |
| 3 | `hands` |
| 4 | `bodies` |
| 5 | `segmentation` |
| 6 | `world` |
| 7 | `depth` |
| 8 | `scene` |
| 9 | `text` |
| 10 | `audio` |
| 11 | `lens` |
| 12 | `engine` |
| 13 | `embedding` |
| 14 | `detections` |

## What a number in a record rests on

A record carries numbers of different standing, and conflating them is how a
raw score becomes a claim nobody measured. The frame's own geometry, its counts
and its identifiers measure the record itself and carry no claim about the
world. A
reading of the world, which this edition's `score` and `confidence` fields are,
orders what a model saw and says nothing about how often that order is right.

A reading MUST be reported as raw unless a measurement backs it: a category, a
corpus digest, a threshold, and both halves of the result at that threshold. A
reader MUST NOT treat a raw reading as a probability, and a writer MUST NOT
mark one calibrated without that measurement. Every reading this edition
defines is raw.

## Conformance

A conforming reader accepts every vector in `vectors.json` marked `accept`,
reads back the header fields and the section tags that vector states in the
order it states them, refuses every vector marked `refuse`, and reports every
reading as raw until a measurement backs it. Vector records
are hexadecimal, two characters per byte.

## Errata

None.

SPDX-License-Identifier: Apache-2.0
