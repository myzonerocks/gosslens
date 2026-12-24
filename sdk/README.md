# Gosslens SDKs

Four ways into the same engine. Every operation lives once, in the core, behind
the C ABI at [`include/gosslens.h`](../include/gosslens.h); each SDK is a thin
wrapper that keeps the same names, the same argument order and the same errors,
so a capability that is implemented reaches all four in the same change.

| SDK | Use it from | Reads |
|---|---|---|
| [C](c/README.md) | Any language with a C FFI | The ABI header itself, linked as a library |
| [Swift](swift/README.md) | iOS, iPadOS, macOS | `GossEngine`, `GossSession`, `Gosslens` |
| [Kotlin](kotlin/README.md) | Android | The same three names, over JNI |
| [TypeScript](ts/README.md) | Browsers | The same three names, over the `wasm32` core |

## What they share

- **One vocabulary.** `GossEngine` owns the process-wide resources, a
  `GossSession` owns one camera's pipeline, and `Gosslens` reports what this
  build can do before a caller feeds it anything.
- **One contract.** The ABI version and revision are checked on the first call;
  a caller built against another revision is refused rather than half-served.
- **One set of capabilities.** A build that compiled a capability real reports
  it; a build that did not answers the same question honestly, so a host can
  prompt instead of reading an error.
- **Everything on device.** No SDK requires an account, a key, a network call
  or a cloud model to run what it offers.

## Where to start

Read [the engine's README](../README.md) for what gosslens is and how to build
it, then [docs/API.md](../docs/API.md) for every operation the ABI carries.
Each SDK's own page covers installing it, opening a session, feeding frames and
drawing, in that platform's own idiom.
