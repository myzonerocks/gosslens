# The blinded evaluation kit

What a measurement cannot tell you: whether a converted voice sounds like a
person, or whether a drawn face looks like one. People tell you that, and only
if they are not told which system made which sample.

This kit is one page that runs from a file. It needs no server, no account and
no network: a participant opens `listen.html` in a browser, hears or sees pairs
in a random order with the systems concealed, scores each on the scales the
published methods use, and sends back one file. Nothing is uploaded.

## Running one round

1. Build the samples the kit plays. `zig build voice-samples` writes held-back
   recordings beside the same words carried onto another voice; `zig build
   face-samples` writes held-back faces beside what the model drew from them.
   Each writes `samples.json`, which the page reads, and a listing naming where
   every sample came from and under what licence.
2. Copy `listen.html` next to those files.
3. Send the folder to a participant, or open it yourself only to check that it
   plays; a person who built the models is not an independent participant.
4. The participant presses *Save answers*, which writes a JSON file.
5. Collect those files and read them with `zig build evaluation-report`.

## The scales

Speech follows the scales the published subjective methods use: a five point
scale per question, one question per thing being judged, and the systems
hidden behind labels that change every round.

| Question | What it asks |
|---|---|
| Naturalness | Does this sound like a person talking |
| Intelligibility | Could you write down what was said |
| Consistency | Does it stay the same voice throughout |
| Freedom from artefacts | Anything buzzing, clicking or smearing |

Pictures ask the same way: likeness, detail, edges, steadiness, and whether
anything about it looks wrong.

## What makes a result worth having

- At least twelve participants for a pilot, thirty or more before any claim.
- Nobody who worked on the models.
- Every participant hears every system, in a different order.
- Repeated samples inside a round, to see whether answers are consistent.
- A reference sample nobody is told is the reference.
- The report states how many people, how many samples, which were excluded and
  why, and the spread around every average.

A score with none of that is a number, not a measurement. This kit produces
the numbers; the participation is what makes them evidence, and until people
have actually sat down with it there is no result to report.
