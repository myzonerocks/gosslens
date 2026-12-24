# Standards

What this engine implements, which edition of it, and what the claim rests on.

The machine-readable companion is `standards-register.json`. It is the source
the build checks; this page explains how to read it.

The inventory, [INVENTORY.md](INVENTORY.md), is the other half of this page:
every subsystem and every adapter the engine carries, what each is for, and the
entries here that govern it. It is written by `zig build inventory`, which
walks the tree, so a part nobody described fails that step.

## What a status means

| Status | Meaning |
|---|---|
| `intent` | The specification is chosen. Nothing implements it yet. |
| `partial` | Some of the profile is implemented. The gaps are listed on the entry. |
| `qualified` | The declared profile is implemented and tests name the evidence. |
| `unsupported` | Examined and deliberately not adopted, with the reason recorded. |

A `qualified` entry must name at least one test and must pin an edition. The
build refuses a register that claims otherwise, so an entry cannot say more than
its evidence supports.

## What an entry carries

Every entry names the specification, its publisher, the exact edition, a stable
URL, the adoption class, the status, the scope adopted, the tests that prove it,
the deviations, and the licensing position. An entry without those fields fails
the build.

Adoption classes separate what is promised from what is merely reachable: a
normative profile is a contract, an interchange adapter reports its losses, a
runtime interface meets an existing ecosystem, a mathematical reference takes
selected semantics rather than a whole platform, and prior art is studied rather
than adopted.

## The engine's own formats

The edit template, the lens and the perception record are specified here, not
described after the fact. Each edition lives under [../spec/](../spec/) with its
normative text and its test vectors, and the implementation that claims to read
it runs every vector in the build. Where an edition and an implementation
disagree, the implementation is the defect. A published edition is immutable: a
change to what conforms is a new edition.

## What this page is not

A listed specification is not a conformance certificate. An entry at `intent`
means the choice is made and the work is not. Where an edition reads `unpinned`,
no edition has been fixed yet and no conformance claim may rest on it.
