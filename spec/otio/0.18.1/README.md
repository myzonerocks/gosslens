# OpenTimelineIO fixtures, edition 0.18.1

These documents were written by the upstream implementation at the edition this
engine pins, not by this engine. They are read in the build, so interchange is
checked against documents nobody here wrote.

Regenerating them needs upstream OpenTimelineIO 0.18.1. A fixture is replaced
only when the edition moves; a fixture changed to make a test pass is a fixture
that proves nothing.

| Fixture | What it holds |
|---|---|
| `ranges-24.otio` | Clips and a gap at 24, with source ranges. |
| `transition-24.otio` | A dissolve between two clips. |
| `missing-media.otio` | A clip whose media reference is absent. |
| `mixed-rates.otio` | A 30000/1001 video track beside a 48000 audio track. |
| `metadata.otio` | Metadata on the timeline and on a clip. |
| `nested.otio` | A stack inside a track. |
| `effects-and-markers.otio` | A time warp and a marker on a clip. |
