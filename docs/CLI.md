# The gosslens command

`zig build` installs `zig-out/bin/gosslens`, the headless creator workflow: a
terminal or an agent takes a lens from an empty directory to a signed archive
and a rendered preview without opening an editor. It runs the same validator
and the same manifest parser the engine activates with, so what it accepts is
what the engine runs.

```
gosslens new <dir> [--id <reverse.dns.id>] [--name <display name>]
gosslens inspect <bundle>
gosslens validate <bundle> [--package <out-dir>]
gosslens pack <bundle> <out-dir>
gosslens keygen <key-file>
gosslens sign <file> <key-file>
gosslens verify <file> <pub-file>
gosslens preview <bundle> <out.png>
gosslens test <bundle>
```

`new` scaffolds a bundle that validates as it stands: a manifest with one
parameter, one grade pass and one trigger, and empty `assets/`, `shaders/` and
`sounds/` directories.

`inspect` prints what the bundle declares, read back through the engine's own
parser after composing any components: identity, capabilities, parameters with
their ranges and host bindings, nodes with their wiring and draw order, triggers,
and scenes.

`validate` runs the validator over the bundle: layout, sizes and file types,
the manifest, cross references, shaders compiled for every profile, assets,
models and any edit templates under `templates/`, each read through the
engine's own parser so a package cannot carry one the engine would refuse at
registration. With `--package` it also writes the compiled package directory the
engine activates.

`pack` validates and packages, then writes `<out>/<name>.glens`, a zip of the
package with sorted entries, stored bytes and a fixed timestamp, so the same
bundle packs to the same bytes everywhere, and `<out>/<name>.json` with the
archive's sha256 and byte count for a client to check before unpacking.

`keygen`, `sign` and `verify` put an Ed25519 signature beside an archive:
`keygen` writes a secret key and its `.pub`, `sign` writes `<file>.sig` over the
file's bytes, and `verify` exits 0 only when the signature holds for the file
and the public key. A registry or a host checks the sidecar digest and the
signature before it trusts a package.

`preview` renders the bundle over the engine's pinned portrait frame and writes
the settled frame as a PNG; `test` validates the bundle and renders it twice on
fresh sessions, exiting 0 only when the two frames are byte-identical, the
determinism every reference lens is held to. Both drive the built conformance
binary (`zig build conformance`), the same engine the proofs run.

`zig build cli-proof` runs the command's own self test: new, inspect, validate,
pack twice (byte-identical), keygen, sign, verify, and a tampered archive
refused. It is part of `zig build ci`.

## Publishing the catalogues

`zig build catalogue-zip` packages the wardrobe, character, ensemble,
environment and voice catalogues the way a client fetches a lens: one zip per
lens under `zig-out/catalogue/<family>/`, each with the sidecar `pack` writes,
and one `zig-out/catalogue/catalogue-<family>.json` listing every lens in the
shape an api serves to its clients: `id`, `name`, `family`, `url`, `sha256`
and `bytes`. The url is `<catalogue-url>/catalogue-<family>-<catalogue-edition>/<id>.zip`,
so a family's zips are the assets of one release named for it, and a new
edition is a new release rather than a changed file under a pinned digest.
A release holds a thousand assets at most, so a family past that spans parts
of 999 lenses in name order, the later parts under the same name with `-p2`,
`-p3` appended; `parts.txt` beside the zips says which part each is in.
`-Dcatalogue-url` and `-Dcatalogue-edition` move both.
