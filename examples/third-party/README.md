# A third party's own experience

`aurora-nights` is written the way an outside developer writes one: a lens and
a template in the published formats, in a directory of their own, authored with
no change to this engine and no account anywhere.

```
zig build                                  # installs the gosslens cli
zig-out/bin/gosslens validate examples/third-party/aurora-nights
zig-out/bin/gosslens pack examples/third-party/aurora-nights zig-out/packages
zig-out/bin/gosslens keygen zig-out/packages/aurora.key
zig-out/bin/gosslens sign zig-out/packages/aurora-nights.glens zig-out/packages/aurora.key
zig-out/bin/gosslens verify zig-out/packages/aurora-nights.glens zig-out/packages/aurora.key.pub
```

The archive is an ordinary zip: any tool that reads one reads this, and the
documents inside it are JSON in the published editions. The conformance suite
opens this package with the engine's own reader, draws it, and checks that what
it drew is this experience rather than the engine's own look.
