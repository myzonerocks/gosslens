# The MCP server

An MCP server over the engine's C ABI. It exposes the session as tools a model
can call: feed it a frame or a room, read what the engine sees, read what the
frame says, search the memory plane, ask where a thing fits, and draw back into
the frame. It acts too: run a lens, write the values a lens reads, turn a
tracker on, cut an edit to a track, and run an age check over the face in view.

One static binary speaking JSON-RPC on stdin and stdout. It implements the
protocol directly rather than through an SDK, so there is no runtime to install
and nothing between the tools and the ABI.

```sh
zig build            # builds zig-out/bin/gosslens-mcp
zig build mcp        # runs it on stdio
```

Point a client at the binary:

```json
{
  "mcpServers": {
    "gosslens": { "command": "/path/to/zig-out/bin/gosslens-mcp" }
  }
}
```

## The tools

| tool | what it is for |
| --- | --- |
| `open_clip` | Opens a video file as a source. The graph cannot tell a clip from a camera, so everything below works on it. |
| `submit_image` | Submits a PNG as the session's frame, so everything that reads a frame has one. This is how a model with no camera reaches the engine. |
| `submit_world` | Submits the room: planes with their pose, extents and kind, and anchors with their pose. |
| `submit_world_mesh` | Submits scanned geometry as xyz triples and triangle indices. |
| `floor_plane` | Which submitted surface the session would call the floor: the lowest one a thing can rest on. |
| `place_on` | Where a footprint fits, best surface first, each answer carrying how much of that surface stays free. |
| `measure_between` | Point to point in metres with the uncertainty each end's accuracy implies, and a plain answer when nobody vouched. |
| `path_across_world` | A walkable route over the submitted mesh, so content moves across scanned ground rather than through it. |
| `align_shared` | The transform from another device's origin into this one, over the landmarks both recognise. |
| `open_screen` | Opens a display or a window as a source. Where permission has not been granted it says no surface is available rather than failing. |
| `screen_point` | Where a normalized point lands on the captured surface: logical points, backing pixels, and the desktop. |
| `read_perception` | What the engine sees, as one record: the frame, the faces, hands and bodies, what it says, and the engine's own state. |
| `read_text` | Every recognised region, with its quadrilateral, its confidence and a track id that survives a frame. |
| `annotate` | Draw back into the frame. Addressed by id, so moving one every frame leaks nothing, and carrying a lifetime. |
| `remember` | Put an embedding into the memory plane. The same id replaces rather than duplicating. |
| `search_memory` | The nearest remembered embeddings, fewer than asked on a smaller memory rather than padded. |
| `open_screen` | Opens a shared screen or window as a source, and answers its logical size, scale and desktop origin. |
| `screen_point` | Where a point in the frame lands: in the surface's logical coordinates, in its pixels, and on the desktop. |
| `list_templates` | The edit templates this engine cuts with: id, name, the beats each cut lasts, the clip range, the tempo it suits. |
| `open_edit` | Opens an automatic edit. What goes in is measured once and kept, so planning again with another template costs nothing. |
| `add_photo` | Adds a PNG to the edit, measured as it arrives, and answers the item index a cut will name. |
| `add_clip` | Adds a video file, decoded through the engine's own clip path, split into shots and scored. |
| `add_sound` | Offers a WAVE file as a track, measured into a beat grid and a feel, answering the tempo it read. |
| `generate_sound` | Composes a short track from a prompt and offers it, for a cut that needs music and has none. |
| `plan_edit` | Cuts the media to a track on the beat; the engine chooses the template and the track when none is named. |
| `read_cuts` | Every cut of the last plan: item, source range, timeline position, transition, speed, and the move. |
| `close_edit` | Frees the edit and everything it measured. |
| `activate_lens` | Runs a lens on the session from a manifest file or a bundle directory, naming the status if a node did not reach ready. |
| `set_info` | Writes a host info value a lens parameter with that `info_source` reads on the next tick. |
| `read_parameter` | The live value of a parameter on the active lens. |
| `enable_tracking` | Turns the face, hand or body tracker on from the models this checkout has installed. |
| `analyse_text` | Reads text and reports what a pattern can honestly say about it: the shape of a scam, a way to reach a person, something that looks like a secret. The text is folded first, because obfuscated text is how a filter is walked past. |
| `normalise_text` | The folded form of a text, so a caller judges the sentence the engine would read rather than the one somebody obfuscated. |
| `read_safety_findings` | What the open content-analysis run holds now, each category with its presence, its mean and peak, and whether the number is calibrated or raw. |
| `read_safety_calibration` | Whether a reading may call itself calibrated, and the measurement behind the answer. Nothing is, so an agent is told rather than left to assume. |
| `read_safety_taxonomy` | Every category the engine can report about content, with the modality it is observed in and whether it says what the content holds or how it is framed. |
| `begin_assurance` | Starts an age-assurance run over the tracked face: thresholds in years, challenges in order, and the pinned age model attached when asked for. |
| `read_assurance` | Where the run stands and what it has concluded: the phase, the challenge to prompt for, an outcome and a probability per threshold, the estimate, liveness with its reason, whether it is final, and the models that produced it. |
| `end_assurance` | Ends the run and frees everything it held. |
| `model_support` | Which operators a model needs that this build lacks, so a failure is a list rather than the word unsupported. |
| `engine_report` | The renderer backend, the pool high-water marks, frames drawn, how far the engine has degraded, and what a model rail costs: the bytes it reuses each frame and how often it had to grow. |

## What it does not do

Nothing here sends a frame anywhere. Every tool runs on this device, against the
same C ABI the Swift, Kotlin and TypeScript SDKs use, and a session's
[scope](API.md) governs what it will answer. A read out of scope is dropped from
the record. The acting tools check the session's scope before the engine does
anything: a clip needs the `open_clip` verb, a lens the `activate_lens` verb,
a tracker the `enable_tracking` verb, and a tool refused by scope says so by
the verb's name. A verb out of scope answers `out_of_scope`, which names a permission a
host can grant, rather than `unsupported`, which names a capability no amount of
asking will produce: an agent reading the first knows to ask, and reading the
second knows to stop. The verbs cover the acting surface, each one checked at
every op it gates, each one nameable, and a session's scope only ever narrows.

The engine and its session are made on the first call that needs them, so a
client that only lists tools brings up no renderer. A tool whose precondition is
missing says which one it is, rather than returning an empty answer a model would
read as a fact: no surface has been granted, no frame has been submitted, the
text rail is not enabled on this session.

## Taking an edit out

An agent that cut an edit takes it out through four tools, which are the same
operations a host uses:

- `export_timeline` writes the interchange document another tool reads, and
  says how much the subset could not carry.
- `export_captions` writes the captions as WebVTT.
- `frame_at` says what the reel shows at a time, given as a value over a rate,
  and answers the same however the time was reached.
- `export_walk` says how many frames and audio samples an export covers at an
  exact cadence, so a rate like 30000/1001 stays itself.
