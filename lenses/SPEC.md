# The goss lens format (GLF)

GLF is the bundle format for a lens: a declarative package of parameters,
triggers, shaders, and assets that the engine's lens runtime splices
into a session's frame graph. This document is the format's spec, versioned
independently of the engine itself. The engine's lens runtime is one
conforming implementation; the validator (`lenses/validator`) is the reference
implementation of validation. Anything a conforming runtime does with a
`.glens` bundle, this document defines. If the runtime's behavior and this
document disagree, this document is right and the runtime has a bug.

Format version: GLF 1.0. Versions are `major.minor`. A runtime built against
major version N refuses any bundle declaring a different major version. A
minor version bump is additive only: new optional fields, new trigger
actions, new capability names. A runtime built against minor version M
accepts a bundle declaring any minor version ≤ M, and tolerates unknown
fields in a bundle declaring minor version > M (accept-and-ignore, not
reject) so old runtimes keep working against slightly newer content within
the same major version.

## 1. Bundle layout

A `.glens` bundle is a directory (or a zip archive of the same layout; the
runtime treats both identically, reading through a virtual file interface):

```
mylens.glens/
  manifest.json          required, described below
  shaders/                *.glsl source, plus *.<profile>.bin next to each
                          one once packaged (section 7) - metal/spirv/essl
  assets/                 *.gltf, *.glb, *.png, *.gif clips, LUTs, by relative path
  sounds/                 *.wav, *.mp3, *.flac, *.ogg, played by a play_sound trigger
```

No other file types are permitted inside a bundle. No file may reference a
path outside the bundle root (no `..` segments, no absolute paths, no
symlinks followed outside the root). The loader rejects any reference that
would escape, closed, before opening the file.

### 1.1 Size and depth limits

These bound the cost of loading and validating untrusted content; they are
part of the format, not an implementation detail:

- Bundle: 64 MiB total, uncompressed, all files combined.
- `manifest.json`: 256 KiB, parsed with a JSON depth limit of 32 (a
  manifest cannot recursively describe an unbounded trigger or parameter
  tree).
- Any single shader source file: 256 KiB.
- Any single asset file: 32 MiB.
- Parameters: 256 per lens. Triggers: 256 per lens. Nodes in the subgraph:
  128. Each of these is a flat count, not a nesting depth. The graph and
  trigger list are arrays, not trees, so there is no recursive case to
  bound separately.

A bundle exceeding any limit fails validation closed with a diagnostic
naming the limit and the measured value. The runtime never partially loads
an over-limit bundle.

## 2. manifest.json

Top level, all fields required unless marked optional:

```jsonc
{
  "glf": "1.0",                    // format version this manifest targets
  "id": "com.example.mylens",      // reverse-DNS style, stable identity
  "version": "1.2.0",              // semver, the lens's own version
  "display_name": "My Lens",
  "engine_compat": ">=0.5 <1.0",   // range against the engine's goss_abi_version
  "capabilities": ["face"],        // see 3
  "parameters": [ /* see 4 */ ],
  "nodes": [ /* see 5 */ ],
  "triggers": [ /* see 6 */ ]
}
```

`engine_compat` is a range expression over the ABI's `major.minor`
(`goss_abi_version`), checked at load time against the running engine; a
bundle whose range excludes the running engine fails validation closed
before any node, shader, or asset is touched.

An optional `"components"` array imports other lenses into this one. Each entry
is `{"id", "bundle", "params"}`: `bundle` names a directory under the parent's
`components/` holding an ordinary lens bundle (its own `manifest.json`,
`assets/`, `shaders/`, `sounds/`), `id` is the prefix every name the component
declares takes in the parent (`<id>.<name>` for node ids, parameters, counters,
timers, scenes and custom gestures), and `params` maps component parameters
onto parent ones (`{"strength": "intensity"}` drives the component's `strength`
from the parent's `intensity` and drops the component's own copy). Composition
rewrites the component's node wiring, `$param` bindings, `_param` fields, clip
and morph weight names, trigger expressions and action targets under the prefix
and splices its nodes, parameters, triggers, scenes, gestures and capabilities
into the parent; the component's assets are reached under the prefixed names
and its sounds from its own directory. A component may not itself declare
components. Composition happens when a bundle directory activates, and when an
inline manifest activates whose component manifests the host staged first as
`components/<bundle>/manifest.json`, each component's assets staged as
`<id>.<file>` and its shaders as `shaders/<id>.<file>`. The composed lens is
one ordinary manifest, so every limit and every proof that holds for a lens
holds for a composed one.

Optional fields group the nodes into scenes. `"scenes"` is an array of
`{"name", "nodes": [ids]}` (each id a declared node, an unknown one fails
validation), and `"initial_scene"` names the one shown at activation. A
`switch_scene` action (6.2) shows its scene's nodes and hides the nodes of
every other scene; nodes in no scene are untouched, so a lens keeps a
background or a HUD up across its scenes. `scene.active('name')` (6.1) reads
which scene is up. With no scenes every node shows, as before.

## 3. Capabilities

A lens declares the inputs it needs so the runtime can decide, before
splicing, whether it can run: `face` (landmarks + blendshapes), `hands`
(hand landmarks, handedness, and canned gesture classes), `segmentation`
(selfie or hair mask), `world` (pose, planes, anchors, light),
`audio_level` (input signal envelope, for audio-reactive triggers). A
capability the
running session cannot provide is a defined degradation, not a load
failure: the lens still splices, its triggers gated on that capability
simply never fire, and any node consuming that capability's data holds its
last-known or default state. A named mask channel without live data
(the capability absent, the running model lacking that class, or the
first result not yet produced) samples the zero mask - the masked effect
draws nothing, never everywhere. A lens whose *every* node depends on an
unavailable capability degrades to not rendering, which the host app is
told about (so it can hide the lens from its picker) rather than the
runtime silently producing a blank frame with no explanation.

## 4. Parameters

A parameter is a named, typed, bounded value the host app or a trigger can
drive:

```jsonc
{
  "name": "smooth_amount",
  "type": "float",           // float | bool | int | color
  "default": 0.5,
  "min": 0.0, "max": 1.0,    // required for float and int, ignored otherwise
  "info_source": "score"     // optional: a host info key that drives the value
}
```

A parameter changes at runtime four ways: a trigger ramp or set, a host
app write, a script node (section 5), or a host info binding: with
`info_source` set, the latest value the app wrote under that key through
`goss_session_set_info` is parsed as a number each tick and written into the
parameter (clamped like any write), so live data, a score, a gift count, a
sensor reading, drives any effect with no script; a value that is not a
number leaves the parameter where it was. A parameter's value flows into node
inputs and shader uniforms by name binding declared in the node's `params`
map (section 5). Out-of-range values from any of them are clamped, never
rejected at runtime (rejection is a load-time validation concern; a running
lens never errors on a parameter write, it clamps and continues).

## 5. Node subgraph

The `nodes` array is a flat list of graph node instances the runtime
splices into the session graph as one fragment, wired by `inputs` naming
other nodes in the same list by their `id`:

```jsonc
{
  "id": "reshape",
  "type": "beauty.reshape",      // one of the runtime's known node types
  "inputs": { "frame": "camera" },  // "camera" is the implicit capture input
  "params": { "thin_face": "$smooth_amount" }  // "$name" binds a parameter
}
```

The beauty node types run the engine's built-in landmark retouch and makeup.
A `beauty.face` node softens skin with a `smooth` param (0..1) and brightens
teeth with a `whiten` param (0..1). A `beauty.reshape` node reshapes the face
by landmark: `thin_face` (0..1) narrows the jaw, `big_eye` (0..1) enlarges the
eyes. A `beauty.lipstick` node tints the lips and a `beauty.blusher` node
warms the cheeks, each driven by a single `blend` param (0..1) that fades the
effect in. All four read the tracked face landmarks, so they declare the
`face` capability and pass the frame through untouched without a tracked face,
the standard capability degradation. They carry no mask field: the makeup
region comes from the landmarks, not a named channel, which is what separates
them from the mask-keyed `tint.pass` and `smooth.pass` passes below.

A makeup pass takes its strength from a live parameter when one is named:
`"opacity_param"` on a `tint.pass`, `"amount_param"` on a `smooth.pass` or a
`retouch.pass`. The host writes it with `goss_session_set_parameter`, so a
strength dial eases a lipstick, a hair colour or a skin smooth as it moves.

A `model.gltf` node may add `"anchor": "face"`, pinning the model to the
tracked head: the runtime fits the canonical face's metric geometry to
the live landmarks and poses the model with that transform, so model
space is the canonical face's centimeter space (origin between the eyes,
x toward the subject's left, y up, z out of the face). The runtime draws
one instance per submitted face, so a face-anchored model fans out across
every tracked head. A node may add `"face_index": n` to bind to just one of
them (`0` is the first submitted face), so a lens decorates two faces with
different models; the default, drawing on every face, is `-1`. Without a
tracked face the node draws nothing, the standard capability degradation.
`"anchor": "body"` pins the model to every tracked body: the runtime places
one instance at each submitted body's torso, scaled by torso length and
rolled by its tilt, so a body-anchored model fans out across a crowd (or
rides the single tracked figure when the host submits none). Without a
tracked body the node draws nothing. A body-anchored model that ships a glTF
skin poses instead of placing: each joint moves to its tracked landmark and
each limb bone rotates in the image plane toward the tracked joint below it,
so a rigged avatar mocaps the tracked body (a monocular, in-plane pose; the
single tracked figure drives it).
`"anchor": "skeleton"` draws the model once per bone of every tracked body,
each instance spanning the two joints of the bone (scaled to its length and
oriented along it), so the model tiles into a whole rig over the figure.
`"anchor": "pet"` pins the model to the tracked pet's head: the runtime places
it between the animal's eyes and nose, scaled by the eye distance and rolled
with the eye line, so ears, glasses or a hat ride a cat or dog the way a
face-anchored model rides a person. Without a tracked pet, or while its eyes
and nose are not all confident, the node draws nothing.
`"anchor": "world"` pins the model to the tracked world instead: model
space is world meters at the first submitted world anchor (or the world
origin without one), drawn from the platform camera's own pose and
projection; while tracking is anything but full, the node draws
nothing. `anchor` is rejected on every other node type, and `"face"`,
`"body"`, `"pet"`, `"skeleton"`, and `"world"` are the only anchors GLF 1.0
defines.

A lens may declare a top-level `"light"` to shade its `model.gltf` nodes with a
single directional light: `{"direction": [x, y, z], "color": [r, g, b],
"intensity": n, "ambient": a, "sky": [r,g,b], "ground": [r,g,b]}`. `direction`
is the world direction the light travels, `intensity` scales the diffuse term,
and `ambient` lifts the faces turned away from the light off pure black. `sky`
and `ground` tint that ambient by the surface normal's up-component (a
hemisphere image-based-lighting approximation: `ambient * mix(ground, sky, up)`);
both default to white, so the ambient stays a flat lift unless a lens sets them. With a light set, a static model
draws through the lit program (its per-vertex normals shade a Lambert diffuse
against the light); with none it stays flat unlit exactly as before, so lighting
is opt-in. A morphing or skinned mesh lights too: it recomputes its vertex
normals from the deformed positions each frame and re-uploads them with the
positions through a lit dynamic buffer, so the shading tracks the deformation.

The light casts shadows when the block sets `"shadow": true`: before the chain
draws, every lit static model draws its depth from the light's point of view into
one shadow map (`shadow_size` texels a side, 256..2048, default 1024), and every
lit model, static or skinned, then reads that map as it is shaded, so each
caster's shadow falls on every other lit model in the lens whatever order the
nodes are declared or drawn in. `shadow_bias` (default 0.004) is the depth slack that keeps a
surface from shadowing itself, `shadow_softness` (texels, default 1) the radius
of the filter that softens the edge, and `shadow_strength` (0..1, default 1) how
much of the direct light a shadowed surface loses; the ambient terms are never
shadowed. The map is cleared once per frame and lives with the lens.

The light lights from the lens's environment image when the block sets
`"ibl": true`: the `env.pass` node named by `"ibl_env"` (the first one when
unset) has its equirect image projected to nine spherical-harmonic irradiance
coefficients per channel and kept as a mip chain, and every lit model's ambient
term becomes that irradiance in the direction of its normal, with a reflection
of the environment added through a Fresnel term whose blur follows the
material's roughness. `"ibl_strength"` (0..4, default 1) scales both. Without
a loaded environment image the hemisphere ambient stays in charge.

The lit program reads the glTF material's PBR factors: the metallic factor
scales a Blinn-Phong specular highlight whose tightness follows the roughness
factor and whose tint runs from white (dielectric) toward the base color
(metal), and the emissive factor adds self-illumination on top, so a material
glows independent of the light. A material-less mesh takes the glTF defaults
(dielectric, fully rough, no emission), shading as a plain matte surface.

A `model.gltf` node may add `"clip_weights"`: an array of parameter names,
one per animation clip in the order the glTF declares them. Each frame the
runtime samples every clip at the node's playback time and blends their
poses by those parameters' live values, a weighted mean of translation and
scale and a weighted nlerp of rotation, so a lens crossfades between
animations by moving the weights. Ramp them with `param_ramp` (6.3) for an
eased transition. Each name must be a declared parameter, a clip past the
list weighs nothing, and with no `clip_weights` the node plays its first
clip unchanged. Driving these weights from one speed input builds a locomotion
controller: a `logic.graph` (or a script) smoothsteps a speed signal into a
normalized idle-walk-run crossfade, and the model blends the clips by it, so a
1D blend space is a matter of how the weights are wired, not a separate node.

A `model.gltf` node may add `"clip_range": [start, end]` (seconds) to split a
longer clip into a sub-range it plays and loops instead of the whole timeline,
the "animation clip" a lens carves out of an authored animation. The node's
playback time maps into the range (`start + (elapsed mod (end - start))`), so
the mesh cycles only that segment; with no `clip_range` it plays the full clip,
and a reversed or empty range is ignored. It applies to every clip the node
blends, so a split composes with `clip_weights`.

A `model.gltf` node may add `"path": {"points": [[x,y,z], ...], "duration",
"loop"}` to walk the model along a navigation path: over `duration` seconds it
moves from waypoint to waypoint at a constant time per segment, interpolating
linearly between them, then loops back to the start or holds at the last point.
The path translates the model's animated pose, so a walking clip can play while
the path drives where the model goes; fewer than two points leaves it in place.

A `model.gltf` node may add `"morph_weights"`: an array of parameter names,
one per morph target (blendshape) in the order the glTF declares them. Each
frame the runtime deforms the mesh by the weighted sum of those targets'
per-vertex deltas, the weights taken from the named parameters' live values,
so ramping a weight opens a blendshape (a smile, a blink). Each name must be
a declared parameter, a target past the list contributes nothing, and with
no `morph_weights` the mesh draws unmorphed. A skinned mesh morphs too: the
runtime deforms the rest pose by the morph weights first and then skins that
morphed rest by the body joints, so a body avatar's blendshapes move under its
skinning rather than being lost to the bind pose.

A face-anchored `model.gltf` node may add `"retarget": true` to turn the mesh
into an avatar of the user's face: each morph target whose glTF name matches an
ARKit blendshape (`jawOpen`, `eyeBlinkLeft`, and the rest) is driven each frame
by that live blendshape, and the head pose already rides the tracked face. A
target with no matching name still reads its `morph_weights` parameter, so a rig
can mix retargeted expression with authored morphs. With no tracked face the
mesh holds its rest shape. `retarget` is a `model.gltf` field only.

The driving performance need not be the local live face. A host that injects
faces through `goss_session_submit_faces` (blendshapes read off a source clip or
another camera) drives a retarget avatar from that performance instead, so one
selfie's avatar is reenacted by a separate source head.

A `model.gltf` node may add `"talk": true` to drive its `jawOpen` morph target
from the submitted audio, so the mesh mouths speech even with no tracked face: a
gated envelope of the voiced (low) audio band opens the jaw on vowels and closes
it on silence, overriding that one target's tracked or bound value. Combine
`retarget` and `talk` to lip-sync a tracked face's avatar to its own voice.
`talk` is a `model.gltf` field only.

A tracked avatar renders in any of the engine's art styles by drawing it and
adding a stylize node after it: a `stylize.pass` in `toon`, `sketch`, `emboss`
or `crosshatch` mode restyles the avatar, and a diffusion restyle masked to the
face channel repaints it, both while the avatar keeps tracking the driving
expression. Style and liveness compose, so a stylized avatar is still live.

Every node may carry `"z_order"`, a whole number from -1000 to 1000 (default
0). Among the content nodes (sprites, text, video and meter textures, models,
face meshes, lashes, face paint, face swap, the draw board and splat clouds) a
higher z draws later, over a lower one, whatever order the nodes are declared
in; the image passes keep their data-flow order and ignore it. Equal z keeps
the declared order, so a lens with no z draws exactly as before.

A `model.gltf` node may add `"controller": {"speed", "gravity", "jump_speed",
"jump_event", "floor", "bounds"}`, a character controller: the joystick axis
(`input.x`, `input.y`, from a sprite's `joystick` interaction) moves the model
at `speed` units a second in its own x and z, gravity (`gravity`, default 9.8)
pulls it to `floor` (default 0), a host or lens event named `jump_event`
launches it upward at `jump_speed` while it stands on the floor, and `bounds`
(default 5) keeps the walk within that distance of its rest point. The
translation applies in the model's local frame before any anchor places it.

A `model.gltf` node may add `"control": {"orbit", "dolly", "roll"}`, a
turntable the recognized gestures steer: `orbit` spins the model with a drag
(yaw from the horizontal, pitch from the vertical), `dolly` scales it with a
pinch, and `roll` turns it with a two-finger twist. The accumulated transform
multiplies onto the model's pose in its own local frame, before any anchor
places it, so a lens lets a viewer turn a character in the frame. The gestures
are the same `goss_session_touch` input the touch signals read, so a control
and a script can share one input stream.

A `model.gltf` node may instead carry `"physics"`: a rigid body whose
pose drives the model matrix once simulation starts. `body` is `box`,
`sphere`, `cylinder`, `capsule` (the last two axis vertical), `hull`, or
`mesh`, `size` is box half extents (a sphere reads its radius from the
first element; a cylinder or capsule reads radius from the first and half
height from the second), a `hull` instead lists `points` as at least
four `[x, y, z]` and its collider is their convex hull, a `mesh` lists
`points` and `indices` (three per triangle) for a concave collider and is
always static, `position` places the body at activation, an optional
`rotation` in euler degrees lays an elongated body on its side or tilts a
collider, optional `friction` (0 slippery, ~1 grippy) and `restitution`
(0 dead, 1 bouncy) set its surface material, `"planar": true` confines a
body to the z=0 plane (it moves in x and y and spins about z only) for a
2D world laid into the scene, and
`motion` is `dynamic`, `static`, or `kinematic` (the engine holds the
body, so chained content can hang off it). A body may add
`"chain": {"to": "<node id>", "length": <meters>}`, a distance
constraint hanging it off another node's body - earrings off a
kinematic anchor, a pendant off a bead. Adding `"joint": "point"` to
the chain links the two at a pivot the body swings freely about (a ball
joint) instead, `"joint": "fixed"` welds them rigidly so the body rides
the anchor, `"joint": "hinge"` lets it swing about a single axis like a
door or a pendulum, `"joint": "spring"` tethers them softly at `length`
so the body stretches and bobs, and `"joint": "distance"` (the default)
bounds their separation up to `length`. Adding
`"jiggle": {"segments": <n>, "stiffness": <hz>, "damping": <0..1>}` to
the chain instead builds the link from `n` soft springs through hidden
proxy bodies, so the content lags and sways after the anchor moves -
secondary motion for hair, jewelry, and tails. Simulation steps at a fixed
rate from frame timestamps, so the same frames replay the same motion;
on a session without physics support the node holds its initial pose.

A model.gltf node may instead carry a `"cloth": {"cols", "rows",
"width", "height"}` field: the node becomes a simulated cloth sheet
(a grid of the given resolution and world size, top edge pinned)
rather than a glb mesh, its deformed vertices drawn each frame. It
needs no glb asset.

A model.gltf node may instead carry a `"balloon": {"radius",
"subdivisions", "pressure"}` field: the node becomes a closed soft-body
shell (a sphere subdivided from an octahedron) that its internal
`pressure` inflates - a positive pressure puffs it out, zero leaves it
limp. `radius` is the rest size in metres, `subdivisions` (0 to 3) sets
the shell resolution, and `pinned` (default true) holds the top cap so it
hangs; set it false to drop the shell as a free soft body that collides
with rigid bodies and squishes on impact. All are optional with engine
defaults. Like cloth it needs no glb asset.

A model.gltf node may instead carry a `"hair": {"strands", "verts",
"length"}` field: the node becomes a set of simulated hair strands
driven by the tracked head pose and drawn as lines rather than a glb
mesh. `strands` (1 to 256) is how many strands, `verts` (2 to 64) is
the vertices along each, and `length` is how far they hang in meters;
all are optional with engine defaults. Like cloth it needs no glb
asset, and without a tracked head the strands hang from their initial
pose, the standard capability degradation.

A model.gltf node may instead carry a `"particles"` field: the node becomes
a particle system instead of a glb mesh, drawn over the frame. The sim is a
deterministic CPU integration - no clock, no randomness, every particle a
pure function of its index and elapsed steps - so the same field and frame
count produce the same picture, conformance bit-stable; it needs no glb
asset. A `"preset"` names a prebuilt effect from the VFX asset library -
`fire`, `smoke`, `magic`, or `sparks` - that fills in a curated config the
other fields then override, so `{"preset": "fire"}` is a finished flame and
`{"preset": "fire", "count": 400}` is a bigger one. `count` is how many
(1 to 4096); the rest of the field tunes emission, motion, and appearance:

- Emission `"pattern"`: `fountain` (default), `rain`, `burst`, `ring`,
  `cone`, `sphere`, `box`, `disc`, `hemisphere`, or `face` - the last spawns
  from the tracked face landmarks (sparkles off the face), degrading to
  nothing without a tracked subject.
- Motion: `"gravity"`, `"speed"` and `"lifetime"` (each with a 0..1
  `"speed_spread"` / `"lifetime_spread"` to vary it per particle), `"drag"`
  (air resistance), `"wind": [x, y, z]`, `"turbulence"` (swirl), `"curl"`
  (a divergence-free curl-noise swirl, the organic churn of smoke and fire),
  `"attract": [x, y, z]` with `"attract_strength"` (a gravity well),
  `"vortex"` (orbital swirl), `"floor"` (a height particles bounce off),
  `"bounce"` (0..1, how much speed a floor or collider bounce keeps),
  `"colliders": [[x, y, z, radius], ...]` (up to sixteen spheres particles
  bounce off, kept outside each; an `sph` fluid flows around these same
  spheres as circle obstacles in its plane), `"box_colliders": [[x, y, z, hx, hy, hz],
  ...]` (up to sixteen axis-aligned boxes they bounce off), `"plane_colliders":
  [[nx, ny, nz, d], ...]` (up to sixteen infinite planes - walls, ramps, slides
  - they bounce off), and `"oneshot"` (emit once and die out rather than
  looping).
- Appearance (with `"fade": true` each particle is a camera-facing sprite,
  otherwise a one-pixel point): `"size"` px at birth with an optional
  `"size_end"`, `"color": [r, g, b]` crossing to a `"cool"` colour over life,
  `"spin"` turns over life, `"stretch"` along the screen velocity (streaks),
  `"glow": true` for additive blending, a `"sprite": "<stem>"` textured with
  `assets/<stem>.png`, `"frames"` to flip-book through a square sprite sheet
  over life, `"trail"` to draw that many of each particle's recent
  positions as a fading ribbon of billboards behind it (a comet tail),
  `"ribbon": true` to draw that trail history as one solid connected strip
  instead (it needs `"trail"` set for the history), and `"mesh": true` to draw
  each particle as a small 3D shape sized by `"size"` rather than a flat
  billboard, its `"mesh_shape"` one of `"octahedron"` (default), `"cube"`, or
  `"tetra"`.
- Sub-emitter: `"sub_count"` (0 to 64) children each particle bursts into
  when it dies, on an even outward spray, with `"sub_speed"` and
  `"sub_lifetime"` for their launch and life - a firework shell opening into
  sparks. The children fade and fall on their own; pair with `"fade"` so
  spent sparks vanish.
- `"gpu": true` runs the fountain sim on the GPU compute path at crowd scale
  where the backend supports compute; elsewhere the identical CPU sim runs, so
  the same field draws the same picture either way.

A `"blur.pass"` node is a standalone post-effect: it softens whatever frame
reaches it with the engine's built-in separable box blur and passes the
result down the chain, the same primitive `beauty.face`'s smooth step uses,
here exposed as its own node so a lens can blur the full frame without a
beauty filter. It reads `shaders/*.glsl` nothing and ships no asset - the
program is kit-authored and fixed - so it is always ready and never
degrades. Place it anywhere in the chain; it blurs its input and hands the
softened frame to the next node.

A `"grade.pass"` node is a parametric color adjustment post-effect. It
carries a `"grade"` block and shifts whatever frame reaches it, then hands
the graded frame down the chain. The fields are `exposure` (stops),
`brightness` (additive lift), `contrast` and `saturation` (multipliers
around 1), `temperature` and `tint` (the warm/cool and green/magenta white
balance axes), `hue` (degrees of rotation), `grayscale` and `invert` (a
0..1 amount toward black and white or toward the complement), and
`posterize` (a level count, 0 to disable). They apply in that order. Every
field is optional and defaults to the identity, so a `grade.pass` with an
empty block leaves the frame untouched. Like `blur.pass` it ships no asset
and is always ready; it lets a lens warm, cool, brighten, desaturate,
posterize or invert without authoring a LUT.

A `grade` block may also name a `"mask"` channel (one of the segmentation mask
channels, such as `teeth`, `sclera`, or `face_skin`), scoping the grade to that
region: the graded result blends over the original by the channel's soft mask,
so a whitening grade lands on the teeth or a skin-tone lift on the face while the
rest of the frame is untouched. With no `mask` the whole frame is graded.

A lens may set a top-level `"hdr": true` to composite in high dynamic range.
The color chain's intermediate targets then carry half-float precision (16-bit
float where the backend can render it, 8-bit where it cannot, so the lens still
runs) and grade passes keep values above 1.0 through the chain instead of
clamping each pass, so a bright grade survives an intermediate and only the
final present clamps to the display. It is off by default because half-float
targets cost more bandwidth and memory every frame, a cost a lens opts into
only when it needs the range; a plain lens composites in 8-bit exactly as before.

A `"bloom.pass"` node is a glow post-effect. It carries a `"bloom":
{"threshold", "intensity"}` block: it extracts the frame's highlights - what
sits above `threshold` in luma - blurs them, and adds that blurred glow back
over the frame scaled by `intensity`, so bright areas bleed a soft halo.
Both fields are optional with engine defaults. Like `blur.pass` and
`grade.pass` it ships no asset and is always ready.

A `"dehaze.pass"` node is a single-pass dehaze post-effect. It carries a
`"dehaze": {"strength"}` block (0..1, default 1): a dark-channel-prior estimate
of the atmospheric veil on each pixel drives a transmission recovery that pulls
the scene radiance back out from under it, so a hazy frame gains contrast and
its washed highlights come down. Strength 0 leaves the frame untouched. Like
`grade.pass` it ships no asset and is always ready.

A `"relight.pass"` node is a parametric directional relight post-effect. It
carries a `"relight": {"preset", "strength", "angle"}` block: a soft key light
from `angle` (degrees, 0 lights from the right) brightens the frame on the light
side and shades the far side, scaled by `strength` (0..1, default 1). A named
`preset` (`rembrandt`, `butterfly`, `clamshell`, `loop`, `split`, `rim`) seeds
the angle and strength to a studio look, and an explicit `angle` or `strength`
overrides it. Strength 0 leaves the frame untouched. Like `grade.pass` it ships
no asset and is always ready.

A `"glare.pass"` node is a specular-highlight rolloff post-effect. It carries a
`"glare": {"strength", "threshold"}` block: a pixel whose luma sits above
`threshold` (0..1, default 0.8) is pulled back down toward it by `strength`
(0..1, default 1), so a blown-out specular recovers while the rest of the frame
holds. Strength 0 leaves the frame untouched. Like `grade.pass` it ships no
asset and is always ready.

A `"vignette.pass"` node is a radial luma-gain post-effect. It carries a
`"vignette": {"strength", "radius"}` block: the distance from the frame centre is
rolled in from `radius` (0..1 of the half-diagonal, default 0.5, inside which the
frame is untouched) out to the corner, and that falloff scales the gain
`strength` (-1..1, default 0.5). A positive strength lifts the darkened corners,
correcting a lens vignette; a negative strength sinks them for a stylistic one.
Strength 0 leaves the frame untouched. Like `grade.pass` it ships no asset and is
always ready.

A `"taa.pass"` node settles the frame over time: it keeps its own history of
what it last wrote and blends the new frame into it by `"taa": {"blend"}`
(0..0.98, default 0.9), with the history clamped to the current pixel's 3x3
neighbourhood colour range (`"clamp"`, default true) so a moving edge cannot
ghost. Animated grain, particle noise and shader flicker calm down after a few
frames while a still frame is unchanged. The history lives with the node and
resets when the lens activates or the frame size changes.

A lens may declare a top-level `"antialias": "msaa2" | "msaa4" | "msaa8"` to
multisample the chain's intermediate targets, so every model, mesh and sprite
edge drawn into them resolves smooth before the next pass reads it; full-screen
passes are unaffected and `"none"` (the default) keeps single-sampled targets.
The session's upscaler is the host's choice (`goss_session_set_upscaler`): when
the submitted frame is smaller than the output surface, the sharp mode resamples
the finished chain to the output with a 16-tap Catmull-Rom filter and a
contrast-adaptive sharpen instead of the plain bilinear stretch.

An `"fxaa.pass"` node anti-aliases the frame: a five-tap luma edge test leaves
flat pixels alone (below `threshold`, 0.01..0.5, default 0.0625, of contrast) and
blends an edge pixel toward its neighbours along the edge's direction by
`strength` (0..1, default 1), so a hard diagonal softens into a smooth one at the
cost of one pass. It carries an optional `"fxaa": {"strength", "threshold"}`
block and ships no asset.

A `"grain.pass"` node adds film grain: a hash over pixel cells of `size` pixels
(1..8, default 2) at `amount` (0..1, default 0.1), seeded by `seed` and, with
`animated` true (the default), stepped once per frame off the lens clock so the
grain crawls the way film does yet stays deterministic in time; weighted toward
the midtones where silver grain reads strongest. It carries an optional
`"grain": {"amount", "size", "seed", "animated"}` block.

A `"flare.pass"` node adds a lens flare from the frame's own bright spots: pixels
over the luma `threshold` (default 0.8) are mirrored through the frame centre as
up to six `ghosts` (default 4), each tinted warm to cool and fading toward the
edge, with a horizontal `streak` (0..1, default 0.5) smearing them sideways, all
added at `intensity` (default 0.6). A frame with nothing over the threshold is
untouched. It carries an optional `"flare": {"threshold", "intensity",
"ghosts", "streak"}` block.

A `"volume.pass"` node composites a procedural volume inside a rect: a fractal
noise field drifting upward at `speed` and shaped by `mode` (`smoke`, the
default, `fire`, or `fog`) is blended over the frame at `density` (0..1) in
`color` (fire takes its own gradient), inside `x`, `y`, `w`, `h` (normalized,
the whole frame by default), and the frame outside the rect is untouched. Time
is the lens clock, so the same lens draws the same frame on every platform. It
carries an optional `"volume": {"mode", "x", "y", "w", "h", "density",
"speed", "color"}` block.

A `"lowlight.pass"` node is a night-mode lift post-effect. It carries a
`"lowlight": {"strength", "denoise"}` block: a shadow-weighted blur of each
pixel's neighbourhood damps the noise that lives in dark regions by `denoise`
(0..1, default 0.5), then a gamma curve raises the shadows by `strength` (0..1,
default 0.6) while holding the highlights near white. With both 0 the frame is
untouched. Like `grade.pass` it ships no asset and is always ready.

An `"undistort.pass"` node is a lens-distortion correction post-effect. It
carries an `"undistort": {"strength"}` block (0..1, default 1) that blends toward
the corrected sample. The radial coefficients and principal point come from the
camera intrinsics the host submits through the ABI, not the manifest: for each
output pixel the sampler reads the input at the radius the true point sits at,
`r_d = r*(1 + k1 r^2 + k2 r^4)`, straightening a barrel or pincushion frame. With
no intrinsics submitted the node is inert. It ships no asset and is always ready.

An `"awb.pass"` node is a one-tap auto-enhance post-effect. It carries an `"awb":
{"strength"}` block (0..1, default 1) that blends in a correction estimated per
frame from a small downsample of the whole frame: gray-world per-channel gains
that pull the average color toward neutral, then an auto-levels stretch that maps
the luma black and white points to the full range. Nothing is authored; the
estimate adapts to the scene. Strength 0 leaves the frame untouched. It ships no
asset and is always ready.

A `"stabilize.pass"` node is an electronic image stabilization post-effect. It
carries a `"stabilize": {"strength"}` block (0..1, default 1) that blends in the
correction. Each frame the engine estimates the global motion since the previous
one, integrates it into the camera path, low-passes that into a smoothed path,
and crops and shifts the frame to hold on the smoothed path instead of the raw
jittery one. The smoothing level rides the recording policy's stabilization knob
(off, standard, cinematic); with it off the node is inert. It ships no asset and
is always ready.

A `"zoom.pass"` node is a digital region zoom post-effect. It carries a `"zoom":
{"factor", "cx", "cy"}` block: the region around the normalized centre (`cx`,
`cy`, default the frame centre) is magnified by `factor` (1..8, default 1) to fill
the frame, so a sub-region fills the output and reads sharper after an upscale
pass downstream. Factor 1 with a centred point is the identity. It ships no asset
and is always ready.

A `"dereflect.pass"` node is a localized specular attenuation post-effect. It
carries a `"dereflect": {"strength"}` block (0..1, default 1): a glass reflection
or glare sits as high-frequency detail over the bright regions of the frame, so
the pass pulls each pixel's detail (its difference from the neighbourhood mean)
back toward that mean, weighted by the pixel's brightness and by `strength`. Dark
regions and strength 0 are untouched. It ships no asset and is always ready.

A `"harmonize.pass"` node is a statistical color transfer between the person and
its background. It carries a `"harmonize": {"strength", "direction"}` block:
`strength` (0..1, default 1) blends the match in, and `direction` (0 or 1, default
0) picks which region is recolored, 0 matching the person to the background and 1
the reverse. It reads the person segmentation mask on the host thread, measures
each region's mean and spread of color from the frame, and applies a Reinhard
transfer (subtract the source mean, scale by the ratio of spreads, add the
destination mean) inside the chosen region, so an inserted subject takes on the
color cast of where it now sits. Without a person mask, or at strength 0, it holds
the frame through, the standard capability degradation. It ships no asset.

A `"inpaint.pass"` node is a content-aware fill. It carries an `"inpaint":
{"mask", "radius"}` block: `mask` names the channel that marks the region to
remove (an object, a blemish, a passerby), and `radius` (0..0.5 of the frame,
default 0.08) how far to search outward for the color that fills it. Each masked
pixel is replaced by the color of the nearest unmasked boundary, gathered along
rays cast outward and weighted by inverse distance, so the hole takes on the
surrounding content while the unmasked pixels hold. With no mask on the named
channel it holds the frame through, the standard capability degradation. It ships
no asset. A `"coherence"` (0..1, default 0) turns on temporal consistency for a
video inpaint: the fill blends toward the previous frame's fill inside the mask
by that amount, so it holds steady instead of flickering frame to frame; 0 is the
raw per-frame fill.

A `"rolling.pass"` node is a rolling-shutter correction. It carries a `"rolling":
{"strength", "readout"}` block: `strength` (0..1, default 1) scales the
correction, and `readout` (0..0.05s, default 0.02) is the sensor's frame readout
time the per-row skew scales by. A sensor reads its rows top-to-bottom over that
readout, so camera rotation during it skews each scanline; the engine derives the
image-plane motion from the orientation stream (submitted through
`goss_session_submit_orientation`) and this pass counter-shifts each row by its
readout offset from the centre. With no orientation submitted the motion is zero
and it holds the frame through. It ships no asset.

A `"parallax.pass"` node is a 3D-photo depth warp. It carries a `"parallax":
{"amount", "focus", "fill"}` block: `amount` (0..0.25, default 0.02) is the
largest shift a unit disparity gets, `focus` (0..1 in the submitted depth,
default 0.5) the plane that stays put, and `fill` the revealed-edge handling (0
clamp, 1 mirror). Each pixel reads its color from a source shifted by the
submitted depth's signed distance from the focus plane, so the layers nearer and
farther than focus sway opposite ways as the device tilts while the subject at
the focus plane holds, the living-photo look. The shift direction rides the
orientation stream (submitted through `goss_session_submit_orientation`), so with
no tilt it is an identity. It reads the depth the host submits; with no depth it
holds the frame through, the standard capability degradation. It ships no asset.

A `"dof.pass"` node is a depth-of-field post-effect. It carries a `"dof":
{"focus", "strength"}` block: `focus` is the plane it keeps sharp (0..1 in
the host's submitted depth near..far range) and `strength` how sharply the
frame softens with distance from it, so geometry nearer or farther than the
focus plane blurs while the plane reads crisp. It reads the depth the host
submits; with no depth it holds the frame through, the standard capability
degradation. Both fields are optional with engine defaults, and it ships no
asset.

A `"fog.pass"` node is a depth fog post-effect. It carries a `"fog":
{"color", "density"}` block: the frame fades toward `color` (three 0..1
numbers) by how far its submitted depth is, `density` scaling the falloff,
so distant geometry sinks into haze while near content stays clear. Like
`dof.pass` it reads the host's depth and holds the frame through when none
is submitted, ships no asset, and defaults its fields.

An `"outline.pass"` node is an edge outline post-effect. It carries an
`"outline": {"color", "threshold", "mask"}` block: where the submitted depth,
or a named `mask` channel's edge, jumps between neighboring pixels by more
than `threshold` it draws `color` (three 0..1 numbers) over the frame, so a
silhouette, crease, segmentation class, or face-part matte gets a toon
outline while flat regions stay untouched. With no `mask` it reads the host's
depth and holds the frame through when none is submitted. It ships no asset
and defaults its fields.

An `"occluder.pass"` node is a head occluder for 3D content. It carries an
`"occluder": {"mask", "expand", "softness"}` block: where a named `mask` channel
marks the subject (the `head` matte by default, from the face landmarks) it
reveals the camera frame back over the composited image, so model, particle,
and brush content drawn earlier in the chain reads as sitting behind the head
and is hidden by it, while content after the occluder sits in front and shows.
`expand` grows the revealed silhouette a little (0..0.2 in frame fractions) to
cover content peeking past the matte edge, and `softness` feathers that edge
(0..0.5). The pass adds no color of its own; it only reveals the frame. With no
face the head matte is the zero mask, so it holds the composited frame through.
The engine has no depth attachment on its composite targets and draws 3D
content without a depth test, so occlusion is this screen-space reveal keyed to
the landmark matte, ordered by the chain, rather than a depth-buffer cull.

A `"cutout.pass"` node isolates the face onto a plain background. It carries a
`"cutout": {"color", "mask", "softness"}` block: where a named `mask` channel
marks the subject (the `head` matte by default, from the face landmarks) it
keeps the camera frame through, and everywhere else it replaces the frame with
the flat `color` (three 0..1 numbers), so the face reads on a solid background
of the lens author's choosing. `softness` (0..0.5) feathers the matte edge so
the cut is not jagged. It is the face-matte sibling of `blend.pass`, which swaps
a background image behind the segmented person; a cutout swaps a flat color
behind the landmark face. With no face the matte is the zero mask, so the pass
is not ready and holds the frame through rather than flooding the flat color.

A `"tint.pass"` node is a masked color layer. It carries a `"tint": {"color",
"opacity", "opacity_param", "mask", "source", "blend", "finish"}` block: it folds `color` (three
0..1 numbers) into the region a named `mask` channel marks, scaled by the mask
and `opacity` (0..1), so a face-part matte or a segmentation class reads as soft
makeup. `blend` picks how the color folds in: `normal` (the default) blends
straight toward the color for flat makeup, `multiply` darkens through it for a
contour shadow, and `screen` lightens through it for a highlight, the two
folds keeping the skin texture a flat blend would wash out. With
`"source": "reference"` the color comes from the makeup reference set through
the ABI for that channel instead of the static rgb. The reference samples the
lips, eyes, brows, and a cheek-and-forehead skin patch, so a foundation over
`face_skin` matches the reference's skin tone. A tint naming no mask, or
a channel the running lens never fills, serves the zero mask and draws
nothing.

`finish` sets the surface the layer wears within the mask. A 2D camera makeup
has no per-pixel face normal, so the finish reads its light from the frame's own
highlights inside the region. `matte` (the default) is the flat blend above,
byte-for-byte the plain tint. `gloss` lifts the region's existing highlights
into a soft specular sheen, so a lit lip catches more light. `shimmer` adds a
stable, screen-locked micro-glint that sparkles the highlights, deterministic
across frames and runs with no runtime randomness. `metallic` drives a stronger
contrast and chroma boost with a harder specular follow for a metallic read.
Every finish scales with the mask, so it fades to nothing where the region does,
and `matte` leaves the flat layer untouched. `none` is accepted as a synonym for
`matte`.

The eye makeup keyed to `eyes` is eyeshadow, filling the whole lid. Eyeliner,
mascara, and false lashes instead key `lash_line`, the thin band each eye's
upper lid arc rises into just above the lash line, derived from the eye contour
landmarks. One band serves all three: they are the same masked tint at
increasing weight, an eyeliner a light dark line, mascara a heavier darkening,
false lashes the densest, so the band shape stays fixed and the tint color and
opacity set the look. The `eyeliner`, `mascara`, and `false-lashes` reference
lenses each multiply a near-black into that band. A denser 3D lash mesh pinned
to the eye landmarks is a separate mesh form, not this masked tint.

A `"smooth.pass"` node is a masked detail pass. It carries a `"smooth":
{"amount", "mask"}` block: it mixes the masked region toward a small neighbor
average by `amount`, so a positive amount blurs (skin smoothing) and a
negative one (down to -1) sharpens. It keys the same mask channels as
`tint.pass`; a smooth naming none is inert. Keyed to `body_skin` or `person` it
evens body skin without touching the background, the retouch companion to the
mask-gated body reshape above.

A `"retouch.pass"` node is a masked selective skin filter, a stronger companion
to `smooth.pass`. It carries a `"retouch": {"mode", "amount", "mask"}` block.
`mode` is `blemish`, a wider edge-aware average that evens small spots while a
real edge (a lid, a brow) keeps its own tone so skin texture survives, or
`shine`, which pulls pixels brighter than their local mean back toward it to
matte a specular highlight. `amount` (0..1) scales the effect. It keys the same
mask channels as `tint.pass`; a retouch naming none is inert. The retouch looks
pair it with the landmark regions below: blemish over `face_skin`, shine over
`t_zone`.

A `"paint.face"` node lays a lens image onto the tracked face. It ships its
texture as `assets/<id>.png` and warps it over the face through the canonical
face mesh UVs the way `mesh.face` does, so the image tracks and deforms with the
face. It carries a `"paint": {"mask", "opacity", "blend"}` block: `opacity`
(0..1) scales how strongly the image sits on the skin, `mask` names a face
channel the image is confined to within the mesh (`face_skin` for paint that
skips the eyes and lips, a face-part region like `contour` for a tighter decal),
and `blend` folds the image onto the skin the way `tint.pass` folds a color:
`normal` (the default) lays it straight over for face paint, `multiply` darkens
the skin through it for an ink tattoo, and `screen` lightens through it. With no
`mask` the image covers the whole face mesh, a full-face image projection. Where
the image's own alpha is zero the skin shows through, so a painted design or a
tattoo decal reads as sitting on the face rather than a flat overlay. Without a
tracked face the node draws nothing, the standard capability degradation; a
named region with no live data serves the zero mask, so the paint fades there.
The `face-projection`, `war-paint`, and `face-tattoo` reference lenses show the
whole-face projection, the skin-masked paint, and the region-masked ink.

A `"face.swap"` node warps a donor face onto the tracked face. It ships the
donor as `assets/<id>.png`, a face baked into the canonical face-mesh UV layout
the same way `paint.face` and `mesh.face` read their textures, so the donor
samples through the mesh and tracks and deforms with the live face. It carries a
`"swap": {"opacity", "feather", "mask"}` block: `opacity` (0..1) scales the swap
strength, `feather` (0.02..1) sets the seam softness, and `mask` optionally
names a face channel the swap is further confined to within the mesh. The engine
carries a per-vertex seam weight that is zero on the face silhouette and rises to
one in the interior; the fragment stage ramps the swap alpha over the `feather`
band of that weight, so the donor fades into the surrounding skin at the boundary
instead of ending on a hard mesh edge. With no `mask` the face mesh and its
feather define the region, and where the donor's own alpha is zero the live skin
shows through. Without a tracked face the node draws nothing, the standard
capability degradation. The `face-swap` reference lens shows the feathered swap
on a tracked face.

A `"mesh.lashes"` node rises a 3D lash strip off each eye's upper lid, the mesh
sibling of the flat mascara and false-lash tints. It ships no asset: the strip
is a thin ribbon whose base pins to the upper lash-line landmarks and whose tip
row is rebuilt from the tracked eye landmarks each frame, so the lashes track
and deform with the eye. It carries a `"lashes": {"color", "opacity", "length",
"curl"}` block: `color` (rgb, 0..1) and `opacity` (0..1) tint how the strands
blend over the frame, `length` (0..2) is how far each strand rises off the lid
and `curl` (-1..1) how far its tip sweeps toward the outer corner, both as
fractions of the eye's own height so the strip scales with the face. The
fragment stage combs the ribbon into individual strands that narrow to a point
at the tip. Without a tracked face the node draws nothing, the standard
capability degradation. The `lashes-3d` reference lens shows the strip on a
tracked face.

A `"matte.refine"` node refines a segmentation matte's edges against the
frame. It carries a `"matte": {"radius", "sensitivity", "strength", "mask"}`
block and runs a guided (joint-bilateral) filter: the frame luminance is the
edge guide, so where the frame has a strong luma edge the matte's alpha snaps
to it, and in flat regions the matte is smoothed. `radius` (0.5..6) sets the
neighborhood reach, `sensitivity` how hard a guide difference rejects a
neighbor across an edge, and `strength` (0..1) how far the output moves from
the input matte toward the refined one. `mask` picks the channel it refines -
`hair` lifts a coarse hair matte toward the crisp strand boundary the frame
carries; a node naming no channel refines the submitted depth instead. The
output is the refined matte as grayscale.

A `"matte.hair"` node is a dedicated high-resolution hair matte source. It draws
nothing itself and passes the frame through; each frame it refines the coarse
`hair` segmentation class against the camera luminance through the same guided
joint-bilateral filter `matte.refine` uses, then publishes the result as the
`hair_matte` channel. A hair effect keys `hair_matte` for a soft, strand-level
alpha with a feathered edge instead of the hard coarse `hair` bit. It carries a
`"hair_matte": {"radius", "sensitivity", "strength"}` block with the same
guided-filter meaning `matte.refine` gives them, all optional with engine
defaults. Without the coarse `hair` class (no segmentation, or a model without
the class) the published channel is the zero mask, so a hair pass keyed to it
fades to nothing, the standard capability degradation. The `hair-matte` reference
lens recolors hair through the refined channel.

A `"stylize.pass"` node is a single-pass artistic filter over the whole
frame. It carries a `"stylize": {"mode", "strength", "threshold", "levels"}`
block: `mode` is `sketch` (a pencil edge over pale paper), `toon` (color
quantized to `levels` with edges past `threshold` knocked to black), `emboss`
(a mid-gray relief), or `crosshatch` (ink hatching keyed by luminance).
`strength` scales the edge or emboss response. It reads no host input, ships
no asset, and is always ready.

An `"edge.pass"` node is an edge-detection post-effect over the whole frame. It
carries an `"edge": {"mode", "low_threshold", "high_threshold", "blur_radius",
"strength", "invert"}` block. `mode` is `sobel` (a single-pass 3x3 gradient
magnitude, its brightness scaled by `strength`) or `canny` (a blur, a
directional sobel, non-maximum suppression and weak-pixel hysteresis chained
into thin binary edges). `low_threshold` and `high_threshold` are canny's
hysteresis band and `blur_radius` its pre-blur width in texels; sobel ignores
all three. `invert` draws dark edges on a light field instead of light on dark.
It reads no host input, ships no asset, and is always ready.

A `"warp.pass"` node is a geometric distortion over the whole frame, radial
around a center within a radius. It carries a `"warp": {"mode", "center_x",
"center_y", "radius", "strength", "refractive_index", "aspect_auto", "symmetry",
"symmetry_x", "points", "mask"}` block. `mode` is `glass_sphere` (a glass lens that
refracts the frame through a sphere and lets the surround through),
`sphere_refraction` (the same refraction but the classic crystal ball, black
outside the sphere), `bulge` (magnify toward the center), `pinch` (pull the
image inward), `swirl` (twist about the center), `liquify` (freeform
multi-point push/pull), `face_scale` (scale the whole tracked face about its
own center), `roll_lock` (counter-rotate the frame to level the horizon),
`gaze_correct` (redirect the eyes back toward the lens), or `auto_frame` (steer
the tracked face to a target anchor and size). `center_x` and
`center_y` place the distortion, `radius` sizes it, and `strength` scales how
hard it pushes, with zero an identity.

`face_scale` is a landmark-anchored transform: it ignores the static center and
radius and takes both from the tracked face each frame, then scales the face
region about its own centroid. `strength` reads as a signed scale here, so a
positive value enlarges the face (a stretch) and a negative one shrinks it (an
inset), easing to identity by the region's rim so the surround is untouched. It
needs a tracked face like `reshape.bank`; with no face it holds the frame
through. The `face-inset`, `face-stretch`, and `face-cutout` reference lenses
show the three landmark-anchored face transforms.

`roll_lock` levels the horizon: it reads the device roll from the orientation
stream (submitted through `goss_session_submit_orientation`, falling back to the
tracked head's roll), and rotates the whole frame about its center by that angle
so a tilted horizon comes level. `strength` scales the correction and zero is an
identity; with no orientation and no tracked face it reads no roll and holds the
frame through.

`gaze_correct` redirects the eyes toward the lens: it reads the gaze from the
tracked face's eyeLook blendshapes and pushes each pupil, at its iris centroid,
opposite the measured gaze, the same summed liquify displacement confined to a
per-eye `radius`. `strength` scales the redirection and zero is an identity. It
needs a tracked face; with none it holds the frame through.

`auto_frame` keeps the subject framed: it reads the tracked face's center and
covering size each frame, eased by a running mean so a moving subject tracks
without snapping, then applies a whole-frame affine that moves the face to the
target anchor (`center_x`, `center_y`) and scales it toward the target covering
fraction (`strength`). It needs a tracked face; with none it holds the frame
through.
`refractive_index` is the glass index the two sphere modes bend the view ray by;
the displacement modes ignore it. `aspect_auto` keeps the region circular on
screen by correcting for the frame's aspect.

`symmetry` mirrors the displacement across the vertical axis at `symmetry_x`, so
an off-center warp reshapes both sides at once; it applies to the bulge, pinch,
swirl and liquify modes, not the sphere refractions. `liquify` reads a `points`
array of up to eight push points, each `{"x", "y", "dx", "dy", "radius"}`: `x`
and `y` place it, `dx` and `dy` are the push direction scaled by magnitude, and
`radius` is the falloff the push fades to zero at. The pushes sum with a smooth
falloff, so several local points reshape freeform rather than around one radial
center. It reads no host input, ships no asset, and is always ready.

`mask` names a segmentation class the displacement is confined to. Only pixels
the mask marks move; the rest stay exactly where they were, so a body-slim (a
`person` or `body_skin` pinch over the torso) narrows the subject and leaves the
background behind them undistorted. Named but with no live class the warp moves
nothing; omitted, it warps the whole frame, byte for byte as before. It keys the
same channels as the masked color and retouch passes below.

A `"reshape.bank"` node is a landmark-driven face sculpt: sixty-six per-region
deformations that warp the frame around the tracked face and decay to identity
away from each region, so one bank never bleeds into another. It carries a
`"reshape"` block whose fields each take a value in `[-1,1]` with `0` the
identity, grouped by region: nose (`nose_width`, `nose_bridge_width`,
`nose_bridge_height`, `nose_tip_size`, `nose_tip_height`, `nose_length`,
`nostril_size`, `nose_scale`), jaw (`jaw_width`, `jaw_slim`, `jaw_left`,
`jaw_right`, `jaw_angle`, `jaw_height`, `jaw_v_line`), chin (`chin_length`,
`chin_width`, `chin_point`, `chin_height`, `chin_forward`, `chin_size`), lip
(`lip_size`, `lip_width`, `lip_height`, `lip_upper`, `lip_lower`,
`mouth_position`, `mouth_corner`, `cupid_bow`, `philtrum_length`), cheek
(`cheek_fullness_l`, `cheek_fullness_r`, `cheek_slim_l`, `cheek_slim_r`,
`cheekbone_height`, `cheekbone_width`, `cheek_lower_slim`, `cheek_scale`), brow
(`brow_height_l`, `brow_height_r`, `brow_tilt`, `brow_thickness`,
`brow_distance`, `brow_peak`), forehead (`forehead_height`, `forehead_width`,
`forehead_round`, `forehead_size`), eye (`eye_size_l`, `eye_size_r`,
`eye_width`, `eye_height`, `eye_distance`, `eye_tilt`, `eye_inner_corner`,
`eye_outer_corner`, `eye_lower`, `eye_scale`) and whole face (`face_slim`,
`face_width`, `face_length`, `face_v_shape`, `temple_width`, `face_scale`,
`face_symmetry`, `face_overall`). Every field is optional and defaults to zero.
It reads the tracked face landmarks, so it declares the `face` capability and
holds the frame through untouched without a tracked face, and it ships no asset.

A `"trail.pass"` node is a motion-trail post-effect. It carries a `"trail":
{"amount"}` block: `amount` (0..1) is how much of the previous frame the
current one keeps, so moving subjects smear a fading echo behind them while a
still frame is left untouched. It needs no host input - the frame it echoes is
the one it drew last, seeded from the current frame the first time so the first
frame shows no echo - so it is always ready. `amount` is optional with an
engine default, and it ships no asset.

An `"ssr.pass"` node is a screen-space reflection post-effect. It carries an
`"ssr": {"strength", "plane"}` block: `plane` (0..1 down the frame) is the
horizon below which the scene mirrors into a reflective floor, and `strength`
(0..1) how strongly the reflection shows. It reads the host's submitted depth
to scale the reflection by how near the floor is, so a near floor wets while a
far one stays dry, holding the frame through when no depth is submitted. Both
fields are optional with engine defaults, and it ships no asset.

An `"env.pass"` node draws the environment behind the segmented foreground.
It carries an `"env": {"top", "bottom", "intensity"}` block: a gradient from
`bottom` to `top` (each three 0..1 numbers) scaled by `intensity`, with a sun
glow, standing in for the environment behind the subject. It composites over
the segmentation mask the way `blend.pass` does, so the environment fills the
background and the subject stays put; the submitted camera pose pans it as the
device turns. If the node ships an equirect image at `assets/<id>.png` it
samples that panorama by the pose-turned view ray instead of the gradient,
upgrading in place once the image loads. With no segmentation the mask defaults
to all-foreground and the environment stays hidden. The color fields are
optional with engine defaults, the image is optional, and it declares the
`"segmentation"` capability.

A `"draw.board"` node draws the session's brush board at its own place in the
chain: the frame passes through, then every committed stroke draws over it, neon
strokes additively and the rest on alpha. It ships no asset, carries no params,
and is always ready, since the strokes come from the host's draw input, not the
bundle. Without a `draw.board` node the board still draws as a final overlay; the
node only lets a lens place it earlier so later passes act on the drawing too.

A `"sprite.2d"` node draws a 2D image over the frame at its own place in the
chain. It ships its image as `assets/<id>.png` and carries a `"sprite":
{"x", "y", "w", "h", "opacity"}` block: a rect in normalized frame
coordinates (origin top-left, 0..1 across the frame) and a draw opacity,
all optional and defaulting to the full frame at full opacity. The image
alpha-composites within the rect over whatever the chain has drawn so far,
so a sprite reads as a sticker or badge pinned to the frame. An
`"opacity_param"` names a parameter whose live value overrides the opacity
each frame, so a param_ramp fades the sprite or a beat trigger pulses it.
`"x_param"`, `"y_param"`, `"w_param"`, and `"h_param"` do the same for the
rect: each names a parameter whose live value overrides that axis each frame,
so a value flowing into it moves and sizes the sprite. An unbound axis keeps
its static value. A `"source"` names a host-submitted source, the name
`goss_session_define_source` took, and the sprite then draws that source's
latest frame instead of a bundled image, holding the frame through until one
has landed; this is how a lens draws media the host decoded, a photo reel, a
guest's camera, a clip. A `"crop": {"x", "y", "w", "h", "x_param", "y_param",
"w_param", "h_param"}` block is the sub-rectangle of the image the sprite
reads, normalized with the origin top-left and the whole image by default;
the four `_param` names bind each axis to a parameter the way the rect's do,
so a ramp pushes in on a still or pans across it without moving the quad it
draws to. Width and height never read past the image: the crop is held
inside it each frame. This is how a lens anchors a sprite to something a model
found: an `ml.infer` node writes a detected box's center or a tracked
keypoint's position into a parameter, and the sprite bound to it follows.
An `"anchor_face"` gives the sprite a face-mesh landmark index (0..477): the
sprite pins its center to that point on the tracked face each frame, so a
sticker rides the head with no model in the lens - glasses on the eyes, a hat
over the brow. The authored size holds; a negative index (the default) leaves
the sprite at its screen rect, and the sprite falls back to that rect when no
face is tracked.
A `"frames"` count above one makes the sprite animated: it loads
`assets/<id>_0.png` through `assets/<id>_(frames-1).png` and cycles them at
`"fps"` off the lens clock. A `"play"` retimes the cycle: `"loop"` (the default)
runs forward, `"reverse"` runs backward, and `"boomerang"` ping-pongs forward
then back, so `fps` sets the speed and `play` the slow-mo/reverse/boomerang edit.
Shipping the image as an animated GIF at
`assets/<id>.gif` instead plays the clip as a video texture: the engine
decodes its frames and cycles them at the clip's own frame timing, so a
sticker animates without a param or a frame count. Until its image decodes
(all frames, for an animated sprite) the node holds the frame through, never
blocking the chain.

A `"cutout"` turns the sprite into an auto-subject sticker maker: instead of a
bundled image, it lifts the live subject from the camera frame keyed by a
segmentation channel into a transparent-background texture drawn at the sprite
rect, so the segmented person (or any masked class) becomes a movable, scalable
sticker. The block is `{"mask": "<channel>", "softness": <0.001..0.5>}`; `mask`
names the channel (`person` for the whole subject) and `softness` feathers the
matte edge. A cutout sprite ships no image asset and composites by its matte
alpha, so its clear regions show the frame; it takes the same `interaction` and
`anchor_face`, so the cut subject drags, scales, and can ride the face. With no
live mask it draws nothing, the standard capability degradation. A cutout block
with no `mask` (`"cutout": {}`) draws the whole camera frame at the rect, a frame
inset: a full-frame generative sprite behind it and the inset camera on top
expands the frame with generated surroundings (outpaint).

A `"mask"` names a segmentation channel and keys the sprite full-frame against
the region it marks, composited the way `blend.pass` swaps a background. A
`"mask_mode"` picks the side: `"behind"` (the default) fills the sprite where
the channel is off and shows the camera where it is on, a greenscreen behind the
subject; `"over"` fills the sprite where the channel is on and shows the camera
where it is off, a restyle of that region. It keys any sprite source the same
way, so a bundled image, a video, or a generative texture (a diffusion or
`ml.infer` style node targeting the sprite) becomes the replaced content:
`"mask": "person"` restyles the room behind a selfie, and `"mask": "face_skin",
"mask_mode": "over"` lays a generative restyle onto the face and nowhere else.
With no live segmentation the sprite stays hidden and the camera holds through,
either way. A sprite with no `mask` draws over the frame at its rect as usual.

In `over` mode a `"mask_strength"` (0 to 1, default 1) mixes the restyle onto its
region: 1 is the full restyle, 0 holds the camera, and a value between is a
partial blend, so a de-age, beauty, or harmonization restyle dials in by degree.
`"mask_strength_param"` binds it to a live parameter for a slider. `behind` mode
ignores it and keys at full strength (a greenscreen is not a partial blend).

A sprite carries an optional `"interaction"` block so a finger can move it:
`{"drag", "pinch", "rotate", "tap_event"}`. With `"drag"` a single finger that
goes down on the sprite slides it, with `"pinch"` two fingers scale it about
its centre, with `"rotate"` two fingers turn it, and `"tap_event"` names an
event the engine fires when a tap lands on the sprite, delivered to
`event('name')` triggers and the script's `onEvent` the same tick, so a lens
reacts to the object being tapped. The recognized gestures come from
`goss_session_touch`; a sprite names only what it wants.

The same block composes screen UI. A tap event makes the sprite a button. With
`"slider_param"` the sprite becomes a slider handle: a drag runs it along a
track from `"slider_min"` to `"slider_max"` (normalized, `"slider_vertical"`
for a vertical track) and writes its 0..1 position to that parameter each tick.
With `"joystick": true` the sprite is a virtual joystick pad: a drag that starts
on it reads as a 2D axis, the finger's offset from the pad's centre over its half
size clamped to -1..1 (x right, y down), published as the `input.x` and `input.y`
signals and fed to any `model.gltf` controller; lifting the finger centres the
stick at zero. The pad itself does not move.

With `"carousel_param"` and `"carousel_count"` a swipe steps an index parameter
over the item count, so a swipe left advances and a swipe right goes back. The
parameters drive the rest of the lens, so a slider fades an effect or a
carousel selects a look with no script.

A `"text.2d"` node draws a line of text over the frame. It carries a `"text":
{"content", "x", "y", "w", "h", "opacity", "color"}` block: the string to
draw, the same normalized rect and opacity a sprite takes, and an rgb color
(three 0..1 numbers) for the glyphs. The engine rasterizes the string with a
built-in font, so a text node ships no asset, and composites it into the rect
like a sprite; it takes the same `"opacity_param"` for a parameter-driven
fade. A `"font"` names a TrueType font the bundle ships as
`assets/<font>.ttf` and `"size"` (6..512, default 48) its pixel size per em:
the engine reads the font's glyph outlines (simple and composite glyphs, cmap
formats 4 and 12, horizontal metrics), lays the string out by its advances
with a newline starting a new line, and fills the outlines through its own
anti-aliased scanline rasterizer, so a lens carries any typeface it has the
right to ship and a live `content_source` re-rasterizes in it each change.
Fonts are read once at activation; a missing or unreadable font leaves the
node without a texture, the standard capability degradation. A newline in the `content` starts a new line, so a multi-line caption
fits the rect as several rows. The font covers space, digits, upper- and
lowercase letters, and common punctuation; any other character draws blank.
The text block also styles the glyphs: `"gradient"` (an rgb the glyphs fade
toward at their base, the top staying the main color), `"shadow"` (a soft
drop shadow), `"stroke"` (an rgb outline), and `"depth"` (a value above zero
extrudes the glyphs into a rotated 3D block mesh rather than flat sprite text).
A `"wrap"` (a column count above zero) word-wraps long `content` onto several
lines to that many monospace columns before rasterizing, breaking at spaces
where a word fits and hard-breaking a word longer than a line, so a caption
flows to the rect's proportions instead of stretching thin; the author's own
newlines are kept, and no `wrap` leaves the content as written. A `"bend"` (a
value in -1 to 1) bows the baseline along an arc: the middle glyphs lift above
the ends for a positive value and drop below for a negative one, so a lens
curves a banner; 0 keeps the baseline straight. Like a sprite, a text node
takes an `"anchor_face"` face-mesh landmark index (0..477): the caption pins
its center to that point on the tracked face each frame, so a name tag or a
label rides the head. A negative index (the default) leaves the text at its
screen rect, and it falls back to that rect when no face is tracked. A
`"content_source"` turns the node into an info sticker whose text updates each
frame instead of the static `content`: `"clock.elapsed"` shows the time since
the lens started and `"countdown"` the remaining `"countdown_seconds"`, both
formatted mm:ss (hh:mm:ss past an hour) off the lens clock; any other name is a
host key the app feeds through `goss_session_set_info` (a time, a place, a
sensor reading), and the node shows the latest value fed, or blank until one
arrives. The node re-rasterizes only when its value changes, so a still frame
does no work.

A `"video.texture"` node plays an MP4 clip over the frame like a sprite. It
ships its clip as `assets/<source>.mp4` and carries a `"video": {"source",
"x", "y", "w", "h", "opacity", "fps", "loop"}` block: the asset stem, the same
normalized rect and opacity a sprite takes, the playback rate the clip advances
at off the frame clock, and whether it loops. The engine decodes the clip off
the platform's hardware decoder, streaming the next frame onto the sprite one
frame at a time, so playback stays O(1) per frame rather than reopening the
file. `"fps": 0` holds the first frame; `"loop": false` holds the last frame at
the end instead of rewinding. Targets without a hardware decoder play a
deterministic synthetic clip so the node still runs.

A `"shape.2d"` node draws vector graphics over the frame like a sprite. It
carries a `"shape": {"path", "fill", "stroke", "stroke_width", "even_odd",
"resolution", "x", "y", "w", "h", "opacity", "opacity_param", "rotation",
"rotation_param"}` block. `path` is a string of absolute commands in the
node's unit square (0..1, origin top-left): `M x y` moves, `L x y` lines,
`Q cx cy x y` draws a quadratic curve, `C c1x c1y c2x c2y x y` a cubic, and
`Z` closes the contour; several contours make one path, and `even_odd`
(default false, non-zero winding) decides whether an inner contour is a hole.
`fill` and `stroke` are rgba (four 0..1 numbers; a zero alpha skips that
layer) and `stroke_width` (0..0.5 of the unit square) the band each contour is
stroked with. The path rasterizes once at activation, anti-aliased, into a
square texture of `resolution` pixels (16..1024, default 256) and draws at the
sprite rect with the sprite's opacity, rotation and parameter overrides, so a
lens ships icons, frames, badges and diagrams as resolution-independent paths
with no image asset.

A `"meter.2d"` node draws the engine's audio analysis over the frame like a
sprite. It carries a `"meter": {"mode", "x", "y", "w", "h", "opacity",
"opacity_param", "r", "g", "b", "bars"}` block: `mode` is `bars` (the spectrum
as upright bars, `bars` of them from 1 to 64 resampled over the eight bands),
`wave` (the recent signal as a waveform polyline) or `level` (one horizontal
bar at the overall level); the rect, opacity and `opacity_param` are a sprite's,
and `r`, `g`, `b` is the drawing colour. The display is painted every frame from
the audio the host submits through `goss_session_submit_audio`, into one dynamic
texture the node owns, so a lens shows its listener what it hears with no asset
and no model; with no audio submitted it draws nothing.

A `"splat.cloud"` node draws 3D geometry a bundled model lifts from a frame.
It carries a `"splat": {"model", "source", "draw", "point", "r", "g", "b",
"colored", "placement", "portal"}` block: `model` names the net under `assets/`,
whose output is a flat list of xyz positions (its length a multiple of three).
With `"colored"` the model emits rgb after xyz per point (its length a multiple
of six) and each splat draws in its own color instead of the node `r`, `g`, `b`,
so a photoreal selfie avatar carries the photo's color per point. `"source"`
picks the input: `"camera"` (the default) lifts the live frame each tick;
`"selfie"` runs the model once over a still submitted through
`goss_session_submit_avatar_source` and then holds the result, so a photoreal
avatar is generated from one photo and stays put off the live camera;
`"reconstruction"` carries no model and draws the session's guided-capture
reconstruction (the gaussians `goss_session_capture_view` back-projects from the
scanned depth) live, so a captured scene renders as a gaussian cloud. `"draw"`
picks the form: `"points"` (the default) draws camera-facing billboards, a splat
cloud, sized by `"point"` (pixels); `"mesh"` reads the output as a square grid and
draws it as a connected 3D surface, one quad per grid cell; `"gaussian"` reads the
output at stride fourteen (xyz, a three-axis scale, a rotation quaternion, an
opacity, and rgb per splat) and draws real anisotropic gaussian splats: each
splat's covariance is projected to an oriented screen ellipse, the cloud is sorted
back-to-front, and the ellipses composite with a premultiplied over-blend weighted
by opacity, so a splat avatar or scene reads as a soft continuous volume rather
than loose points. `r`, `g`, `b` are the color. For a gaussian cloud, `"placement"`
picks where it composites: `"overlay"` (the default) over the frame; `"background"`
behind the segmented subject, so the splats form a 3D backdrop and the subject
stays in front (it reads the same subject mask the blend and beauty passes do);
`"portal"` confines the cloud to the `"portal"` rect (`[x, y, w, h]` in normalized
frame coordinates), a window into the splat world while the frame passes through
outside it. The model runs on the inference rail like any author model, off the frame
thread; the engine reads its latest points and draws them in a perspective view,
so the submitted camera pose orbits the geometry. Until the model produces its
first points the node holds the frame through, the standard capability
degradation. This is the text-to-3D and selfie-avatar path: an image-to-geometry
net turns a frame or a photo into a splat cloud or a mesh surface the lens
composites like any other draw.

A `"layout.composite"` node lets a lens drive the head composite instead of the
host: it carries a `"layout": {"arrangement", "key", "chroma", "similarity",
"opacity"}` block where arrangement is one of `custom`, `side_by_side`,
`top_bottom`, `pip`, `grid`, `overlay`, and key is `none`, `matte`, or `chroma`
for the camera base's blend. The app still supplies the source media; the lens
only arranges it. The node configures the composite at the head of the chain, so
it never draws as a chain pass, and the arrangement clears when the lens changes.

A `"script"` node carries JavaScript that defines a global `update(lens)`
function, either inline as a `"source"` string or, for a script too large to
sit in the manifest comfortably, as `"file": "<name>.js"` naming a bundled
`assets/<name>.js` the host loads and compiles at activation. The two forms
are mutually exclusive and produce the same lens; a node needs exactly one. It
draws nothing and never joins
the composite chain; instead the host runs it once per tick, before triggers
and ramps, exposing the current signals as `lens.signals.<name>` (read) and
the lens parameters as `lens.params.<name>` (read and write). The signal
surface is the live signals (`face_present`, `hands_present`, `audio_level`,
`audio_beat`, `world_tracking_state`, `tap`), the screen gestures
(`touch_double_tap`, `touch_long_press`, `touch_swipe`, `touch_drag`,
`touch_pinch`, `touch_rotate`, `pointer_x`, `pointer_y`), and every ARKit
blendshape by name (`lens.signals.jawOpen`, `mouthSmileLeft`, and the rest),
so a script reacts to an expression the way a trigger reads `jawOpen.blendshape`. Whatever it
writes to a parameter flows into that tick like any other parameter change.
The runtime is sandboxed and deterministic: no filesystem, network, wall
clock, or randomness is in scope (`Date` and `Math.random` are removed), and
each tick is bounded by a fuel limit, so a script can neither reach outside
the lens nor hang the frame. The same inputs always produce the same writes,
which is what lets a scripted lens be conformance bit-stable.

The script's own top-level state persists across ticks, since the context
lives for the life of the lens. A script keeps counters, ring buffers of past
values, or entity-and-component tables in ordinary globals and carries them
frame to frame, so persistent local state and an ECS-style organization are a
matter of how the script is written, not a separate engine feature. A no-code
lens reaches for the counter actions and `counter('name')` instead.

A `logic.graph` node is visual scripting over the same runtime: a small graph
of value nodes that reads the signals and writes a parameter each tick, with no
code. It carries a `"graph": {"nodes", "output", "output_param"}` block. Each
node has an `"id"` and an `"op"`: a leaf reads the world with `signal` (its
`"signal"` is any trigger signal expression, `pointer.x` or `counter('score')`)
or `param` (its `"param"` names a parameter), or is a `const` with a `"value"`.
The rest combine earlier nodes: `add`, `sub`, `mul`, `div`, `min`, `max`,
`clamp`, `lerp`, `gt`, `lt`, `eq`, `and`, `or`, `not`, and `select` (a ? b : c).
The math-transform and vector nodes extend that set: `neg`, `abs`, `floor`,
`ceil`, `round`, `trunc`, `frac`, `sign`, and `sqrt` transform a single input;
`mod` is `a - b*floor(a/b)` like the shader `mod`; `hypot` is the magnitude
`sqrt(a*a + b*b)` of a two-component vector; `step` yields 1 when `b >= a`; and
`smoothstep` ramps 0..1 across the edges `a`..`b` at `c`. Each is built from
exact operations so a logic graph stays bit-identical across platforms, the
same determinism guarantee a trigger or a script gives. An input `"a"`, `"b"`
or `"c"` is either a number literal or the id of an earlier node, so a graph
reads only what comes before it. `"output"` names the
node whose value flows to `"output_param"` each tick, evaluated before the
triggers so they read its fresh value. The graph is pure and deterministic, so
a logic-driven lens stays conformance bit-stable like a trigger or a script.

Alongside `update`, a script may define event handlers the engine calls when
a moment happens: `onInit` and `onTurnOn` once when the lens activates,
`onTurnOff` when it deactivates, `onTap`, `onDoubleTap`, `onLongPress`,
`onSwipe`, `onPinch` and `onRotate` when the matching screen gesture is
recognized, and `onEvent(lens, name)` for each host event fired that tick
(the same names `event('name')` triggers read). Every handler receives the
same `lens` with its signals and params, and a handler the script omits is
simply not called, so a lens wires only the moments it cares about.

An `ml.infer` node runs a model the lens ships and turns its output into lens
state. Like `script` and `logic.graph` it draws nothing and never joins the
composite chain; it carries an `"ml"` block whose `"model"` names a file under
`assets/` in the bundle. The file is a TFLite (LiteRT) or ONNX net, chosen by
its own bytes, and it takes one square RGB image the engine fills by sampling
the camera frame into the model's input at whichever channel order the model
declares. The input must be a rank-4 square three-channel image tensor (NHWC
or NCHW); anything else fails to load. By default the sampled values are RGB
in [0,1]. A model exported with different preprocessing declares it:
`"input_range": "symmetric"` samples to [-1,1] instead, and `"input_mean"` /
`"input_std"` (three finite numbers each, std strictly positive) subtract and
divide per channel afterward, so an ImageNet-style export reads the numbers
it was trained on rather than silently wrong ones; `"input_bgr": true` hands
the planes over blue first, with the mean and std read in that order, which is
what a model exported from a Caffe-style toolchain expects. Inference runs off the frame thread, so a heavy model never blocks
the render loop; the bindings below read the newest completed result and hold
their default until the first one lands. An author model is untrusted content
like the rest of the bundle: its size, tensor count, and tensor sizes are
bounded, and every value read back is finiteness-guarded, so a hostile or
oversized model fails to load rather than reaching the frame.

The heavy inference workers a lens loads - `ml.infer` nets, diffusion restyles,
and `splat.cloud` clouds - share one per-session budget, so a lens stacking many
nets loads only up to the budget and leaves the rest inert rather than
oversubscribing the device and overheating it. When an enhance chain does stack
these deterministic post-effects, the engine draws them in a fixed order that
keeps each one working on the input it expects: geometry first (undistort, then
stabilize), then resolution (super-resolution), then cleanup (denoise, dehaze,
low-light), then tone (grade, auto white balance), then relight and harmonize,
and beauty last.

The `"outputs"` array binds scalars from the model into parameters. Each entry
names a `"param"` and reads from output `"tensor"` (default 0) either the value
at `"index"` (the default `"reduce"` of `"element"`) or, with
`"reduce": "argmax"`, the index of the tensor's largest element - a
classifier's predicted class. The value is written to the parameter each
inference, clamped to the parameter's declared range like any other write.
A detector or a pose model reaches a lens through these bindings too: it
writes a detected box's coordinates or a keypoint's position into parameters,
and a sprite's placement parameters (or a shader) read them to follow the
found object.

A `"temporal.fuse"` node is the multi-frame sibling of `ml.infer`: it runs a
model with several square-RGB image inputs, fed a ring of the last N frames, and
draws the model's fused output image through a sprite the way a diffusion restyle
does. It carries a `"temporal"` block: `"model"` names the net under `assets/`,
`"frames"` (2..8) how many inputs it fuses, `"sprite"` the sprite it draws
through, `"mode"` the fusion (`denoise` averages a run to cut noise,
`interpolate` blends two frames by a `"phase"` 0..1, `hdr` merges an exposure
bracket), and `"source"` where the frames come from (`camera` the live feed, or
`bracket` a submitted exposure set). The ring advances once per distinct frame
timestamp, so a live camera never fills it with copies of the latest frame, and
it fuses only once the ring holds a full set. Inference runs off the frame thread
like `ml.infer`, and the model is bounded and finiteness-guarded the same way.

An `"audio.infer"` node is the microphone sibling of `ml.infer`: it runs a
bundled model whose one input is a window of the latest microphone samples
(mono, drawn from a ring the engine fills as audio arrives) and binds the model's
scalar outputs into parameters through the same `"outputs"` array. It carries an
`"audio"` block, `{"model", "outputs"}`, draws nothing, and drives the lens from
sound the way `ml.infer` drives it from the camera - an audio-reactive parameter,
a viseme for a talking avatar, a caption. It is bounded and sandboxed like every
author model, and it counts against the same per-session heavy-worker budget.

An `audio.infer` node may carry a `"caption"` block, `{"tensor", "labels"}`, that
greedy-CTC-decodes an output tensor of `[timesteps, vocab]` logits into text (per
timestep the argmax class, dropping the blank at index 0 and collapsing
consecutive repeats), mapping the surviving classes to a bundled labels file
(`assets/<labels>.txt`, one label per line, the blank first). The decoded text is
read back through the ABI by the node's id, for the app to draw as a live
subtitle. It may also carry a `"diarize"` block, `{"embed_tensor", "max_speakers",
"threshold", "param"}`, that clusters a speaker-embedding output: each embedding
is cosine-matched against a bounded set of speaker centroids, matching the nearest
within `threshold` (and updating it) or allocating a new speaker up to
`max_speakers`, and the matched speaker index drives `param`. Each decoded
utterance is also recorded as a caption segment, tagged with the speaker who
spoke it and the times it spanned, into a ring the host reads back through the
caption-segment ABI as a speaker-tagged transcript.

For translation the node's model is the encoder and a `"translate"` block,
`{"decoder", "tokens", "memory_tensor", "max_tokens", "bos", "eos"}`, names a
second bundled decoder step model. The engine runs a greedy autoregressive loop:
it feeds the encoder memory and the previous token (starting at `bos`) to the
decoder each step, takes the argmax, and stops on `eos` or after `max_tokens` (a
fixed-iteration bound, so it never hangs), detokenizing the tokens through a
bundled `tokens` file into the recognized text, read back through the caption ABI
like any other caption.

An `audio.infer` node may also carry a `"dub"` block, `{"model", "rate"}`, naming
a bundled text-to-speech model. When the host enables dubbing through the ABI and
the node's decoded caption or translation changes, the engine feeds the text to
the model, synthesizes the output PCM to speech, and plays it into the lens mixer
at `rate`, so the audio the SDK pulls carries the voice-over. Dubbing is off by
default, since a dub speaks over the room.

An `"audio.enhance"` node cleans the outgoing microphone. Like the other audio
nodes it draws nothing; it carries an `"enhance": {"strength", "echo", "echo_ms"}`
block. `strength` (0..1, default 1) runs a deterministic noise reduction over the
microphone before it is summed with the lens voices, a one-pole low-pass that
pulls the high-frequency hiss down and a soft gate that eases the near-silent
noise floor toward zero, blended in by `strength` so zero leaves the mic
untouched. `dereverb` (0..1, default 0) runs de-reverberation: a feedforward comb subtracts
`dereverb` of the signal delayed by `dereverb_ms` (5..60, default 30), the inverse
of a room's dominant feedback-comb reflection, so the reverberant tail thins.
`echo` (0..1, default 0) then runs echo cancellation: an inverse comb
subtracts `echo` of the enhanced signal delayed by `echo_ms` milliseconds (5..60,
default 40), so a room echo or acoustic feedback repeating at that delay is
removed. `agc` (0..1, default 0) adds automatic gain control: the outgoing mic is
held at that rms level, a quiet speaker lifted and a loud one eased down, fast on
the way down and slow on the way up so a shout is caught and a pause does not
pump, with nothing lifted below the noise floor. Zero on any stage leaves it off.
It needs no model.

A `"voice.transform"` node changes the outgoing voice. It draws nothing and
carries a `"voice": {"pitch", "formant"}` block, each 0.5..2 and default 1. The
output mix pitch shifts the microphone by the `pitch` ratio, above 1 higher and
below 1 lower, through a two-tap delay line swept at the ratio with a
constant-power crossfade, so the pitch changes while the track keeps its length.
The `formant` ratio scales the vocal-tract envelope on its own through a short
cepstral analysis that separates the formants from the pitch harmonics, warps the
envelope, and resynthesises with the harmonics untouched, so the voice sounds
larger below 1 and smaller above 1 without its pitch moving. Set formant to
1/pitch for a natural higher or lower voice that keeps the speaker's character.
The `robot` field (a carrier frequency in Hz, 0 to 2000, default 0 off) ring
modulates the shaped voice by a sine at that rate, folding it into carrier-plus-
and-minus sidebands for a robotic conversion on top of the pitch and formant. A
ratio of one on pitch and formant with robot off is a passthrough. `tune` (0..1,
default 0) adds pitch correction: a normalized autocorrelation finds the voice's
fundamental, the nearest note of `scale` (`chromatic`, `major` or `minor`, rooted
at `key`, 0 for C to 11 for B) is the target, and the shifter glides the voice
onto it by the `tune` fraction of the distance, so 1 snaps hard and 0.5 leans.
`separate` (`off`, `harmonic` or `percussive`, default off) keeps one part of the
mic by `separate_strength` (0..1): a short-time spectrogram is median filtered
along time for what persists and along frequency for what spans the band, the two
make a soft mask, and the chosen part resynthesizes, so a voice drops the clicks
riding on it or a beat drops the hum under it. It needs no model.

An `ml.infer` node may also carry a `"mask"` block, `{"tensor", "channel"}`,
that binds a whole output tensor as a segmentation mask. The tensor is read as
a square single-channel image, resampled to the engine's mask resolution, and
fed to the named mask `"channel"` (the same channel names the beauty and shader
passes key against), so a lens author's own segmenter drives the identical
compositing the built-in segmenters do. A model whose bound tensor is not a
square single-channel plane keeps driving its parameters and feeds no mask.

An `ml.infer` node may also carry a `"depth"` block, `{"tensor", "invert"}`,
that binds a whole output tensor as the scene depth. The tensor is read as a
square single-channel plane, min-max normalized so a relative-depth net still
spans the full range, and fed as the session depth the `parallax.pass`,
`dof.pass`, `fog.pass`, and `occluder.pass` sample - so a monocular depth net
drives the same depth rail a device sensor would, lighting up 3D-photo parallax,
bokeh, fog, and occlusion from a single image with no LiDAR. Set `"invert": true`
for a net that outputs disparity or inverse depth (nearer reads larger) so the
rail's nearer-is-smaller convention holds; a metric-depth net leaves it out.

An `ml.infer` node may carry an `"aux": {"reference"}` block for a model that
takes a second input: a bundled reference image (`assets/<reference>.png`)
sampled into the model's second square-RGB input every inference, so a net is
conditioned on a reference (a makeup, style, or identity transfer). A model that
declares two inputs requires the reference and is otherwise rejected at load; a
one-input model ignores the block. The frame is always the first input.

The second input may instead be the previous output frame, through
`"aux": {"temporal": true}`. The engine holds the last frame's sampled plane and
feeds it into the model's second input each inference, so a recurrent net fuses
the current frame with the one before it (temporal denoise, upscale, or
stabilize). The second input must be the same square size as the first; the very
first frame is its own previous, so a cold start is not a black plane.
`temporal` and `reference` are mutually exclusive.

An `ml.infer` node may carry a `"style"` block, `{"tensor", "sprite"}`, for a
model that restyles the whole frame. The tensor is read as a square
three-channel image, and each inference uploads it to the texture of the
`sprite.2d` node named by `"sprite"`, so that sprite draws the model's output.
A full-frame sprite makes the restyled frame the picture; a placed or
partly-opaque sprite blends it in. The sprite ships no image of its own; its
picture is whatever the model last produced. This is the neural style-transfer
path: a restyle net loads like any other author model, runs off the frame
thread under the same bounds, and draws through the sprite the composite chain
already knows how to place, turn, and fade.

The style output is read at whatever square side the model emits, so the same
binding carries an enhancement whose output is larger than its input: a
super-resolution, denoise, deblur, dehaze, or glare-removal net draws its result
through the sprite at the enlarged side. The preview draws it at the swap chain's
size, so the extra detail of an upscale is fully preserved down the capture path;
pair a super-resolution lens with a high-resolution capture to keep it.

A `"diffusion"` node runs an on-device latent-diffusion restyle. Like the other
behavior nodes it draws nothing itself; it carries a `"diffusion"` block naming
the models the bundle ships under `assets/`: a `"unet"` (the denoiser), a
`"decoder"` (a VAE that turns a latent back into an image), and an optional
`"encoder"` (a VAE that turns the frame into a latent). With an encoder the node
restyles the camera frame (image to image); without one it starts from pure
seeded noise and generates a still (text to image), sized by the decoder. When
an encoder is present the engine samples the camera square into it each frame,
seeds the latent with deterministic noise up to the `"strength"` (0 keeps the
frame, 1 fully restyles); with no encoder it seeds the whole latent from noise
and denoises the full range. It then runs `"steps"` denoise
steps of the UNet on a fixed few-step schedule, and decodes the result. The
UNet reads the latent, and, if it declares them, a timestep and a conditioning
input; a `"text_embedding"` file supplies that conditioning, so a prompt encoded
ahead of time steers the restyle. A `"seed"` fixes the noise, so the same lens
and frame restyle the same way every run. A `"coherence"` (0..1) turns on a
temporal filter: the engine estimates the optical flow between the last camera
frame and this one, warps the previous restyled frame by it so it lands aligned
with the current one, and blends the fresh decode toward that warped history by
the coherence amount. A per-frame restyle then holds steady where content is
still and follows it where it moves, killing the flicker an independent
frame-by-frame restyle shows. It applies to the image-to-image path only, where
there is a moving camera to track; the flow runs at the decoder's resolution.
The decoded image draws through the
`"sprite"` the block names, the same way the style binding does, so the restyle
composites like any other sprite. The loop runs off the frame thread and never
blocks the render; the models are bounded and sandboxed like every author model.

The set of known `type` values is closed and versioned with the *engine*, not
the format - GLF 1.0 does not let a lens introduce a new node type, only
compose the runtime's built-in ones (capture input, the beauty nodes, shader
passes reading `shaders/*.glsl`, the post-effect passes blur/grade/bloom/
dof/fog/outline/tint/smooth/matte/stylize/edge/warp/trail/ssr/env, the
`matte.hair` hair matte source, glTF model
draws, LUT passes, compositing,
the draw board, the layout composite, the 2D sprite, the 2D text, the
`video.texture` node, `mesh.face` - the canonical face mesh warped by the tracked landmarks,
textured by `assets/<id>.png` in canonical UV space with v measured from
the bottom, or by a generative node's output when a diffusion or `ml.infer`
style node targets it, so a prompt-generated image lands as the face material
(a text-to-material on the face mesh); without a tracked face the node draws
nothing, the standard
capability degradation - `paint.face`, the same face-mesh texture warp
masked to a face region and blended onto the skin by opacity and mode,
`face.swap`, a donor face warped through the mesh and feathered into the
surrounding skin at the silhouette, and
`mesh.lashes`, a 3D lash strip rising off each tracked upper lid).
Splice happens once, at lens activation, not per frame; unsplice reverses
it exactly, freeing every resource the splice allocated. Both are edit-time
operations on the graph's edit-time API, never touching the frame-time
path.

## 6. Triggers

A trigger binds a signal expression to an action, evaluated once per frame,
O(1) per trigger with no allocation. An action fires once, on the frame
the expression transitions from false to true - not on every frame it
holds true. A level-triggered `param_ramp` would restart its ramp from
wherever the in-flight value currently sits every single frame and never
converge on its target; edge-triggered firing is the only reading under
which the curve primitives in 6.3 behave as described.

```jsonc
{
  "when": "face.blendshape('jawOpen') > 0.6",
  "action": { "kind": "param_ramp", "target": "smooth_amount", "to": 1.0, "duration_ms": 200 }
}
```

### 6.1 Expression grammar

The `when` field is not a scripting language; it is one production from a
small closed grammar, parsed once at load time into a typed expression tree
(no runtime parsing, no `eval`):

- Signal reads: `face.blendshape('name')`, `face.present`, `face.confidence`
  (how sure the tracker is of the face, 0..1: the presence score behind the
  stream, decaying through the engine's hold window after the face is lost, so
  a lens fades an effect out rather than cutting it; zero with no face),
  `face.emotion('name')` (a 0..1 score for one expression class blended from
  the blendshapes that carry it: `happy` from the smile, `sad` from the frown
  and raised inner brows, `surprised` from the open jaw, raised brows and wide
  eyes, `angry` from lowered brows, pressed lips and a sneer, and `neutral` as
  what remains when none shows; an unknown name is a compile error; a lost face
  scores zero on every class), `hands.present`, `hands.confidence` (the highest
  presence among the tracked hands, 0..1), `body.confidence` (the tracked
  body's presence, 0..1),
  `hands.gesture('name')` (true while a tracked hand shows the named canned
  gesture: None, Closed_Fist, Open_Palm, Pointing_Up, Thumb_Down, Thumb_Up,
  Victory, ILoveYou, or a custom gesture the lens declares in `gestures`, see
  below; an unknown name is a compile error), `hands.pinch` (true
  while a tracked hand's thumb and index tips are closed together),
  `world.tracking_state`, `audio.level`, `audio.beat` (true exactly on
onset hops), `audio.beat_count` (a monotonic count of onsets, for syncing to a
  beat number), `audio.band('name')` (one of eight spectrum bands as a 0..1
  level, sub-bass first: `sub`, `bass`, `low_mid`, `mid`, `high_mid`, `presence`,
  `brilliance`, `air`, following the overall level's attack and release, so any
  parameter rides any part of the spectrum; an unknown name is a compile error)
  and `audio.spectrum(i)` (the same bands by index, 0 to 7), `safety.flash_risk` (0..1, the engine's photosensitivity risk
  from the frame's light-dark flashing rate over the last second, so a lens gates
  or softens a strobing effect when `safety.flash_risk > 0.5`),
  `voice.command('phrase')` (true for the tick the on-device
  captioner's recognized speech carries the phrase, a case-insensitive substring
  match, so a spoken word drives a lens; the audio never leaves the engine, only
  the recognized text reaches the trigger, and it needs a captioning audio.infer
  node in the lens), `camera.zoom` (the camera zoom factor, one at rest),
  `camera.focus`, `camera.exposure` (true for one tick after the app changes
  focus or exposure), `gaze.x` (horizontal eye gaze, roughly -1 to 1,
  positive toward the subject's left), `gaze.y` (vertical, positive up),
  `gaze.at_camera` (true when gaze is near centre; a lost face reads false),
  `head.nod` / `head.shake` (true for one tick when a nod or shake completes),
  `head.tilt` (head roll in radians, positive tipping to the subject's left),
  `body.present` (true while a body is tracked), `body.bone_angle('name')` (the
  bend angle in radians at a named bone: left_elbow, right_elbow, left_knee,
  right_knee, left_shoulder, right_shoulder, left_hip, right_hip; zero folded,
  pi straight, and zero with no body, so gate with `body.present`),
  `body.jump` / `body.wave` (true for one tick when a hop or a raised-hand wave
  completes), `body.dance` (true while rhythmic whole-body motion lasts),
  `foot.present` (true while an ankle or foot landmark stays visible, so a shoe
  try-on lens reacts to feet in frame; a foot/ankle skeleton anchor places the
  content), `object.present('name')` (true while the object tracker holds one
  of the named class in frame: person, cat, dog, cup, chair and the rest of its
  common-object list), `object.count('name')` (how many of that class) and
  `object.count` (how many objects of any class), all fed from the built-in
  object tracker, `pet.present` (true while the pet tracker holds a cat or dog),
  `pet.kind('cat')` / `pet.kind('dog')` (which animal), `pet.confidence` (the
  tracker's presence score 0..1), `pet.head_tilt` (the roll of the animal's eye
  line in radians) and `pet.expression` (the mouth opening relative to the eye
  distance, 0 closed to 1 wide, from the pet face stage the host attaches; a
  lens with no face stage may still write the reserved `pet_expression`
  parameter from its own model, and one with no pet tracker `pet_present`),
  `timer('name')` (seconds since the
  timer's last reset, see actions below), `device.in_volume` (true while the
  tracked device is inside the lens's `volume` region, see below),
  `hand.in_region` (true while a tracked hand's index fingertip is inside the
  lens's `region2d` rectangle, see below), `tap`,
  `touch.doubleTap` / `touch.longPress` (true for one tick when the screen
  gesture completes), `touch.swipe('left')` (true for one tick on a swipe in
  the named direction: left, right, up, down), `touch.drag` (true while one
  finger slides), `touch.pinch` (the two-finger spread over the spread at
  gesture start, one at rest), `touch.rotate` (two-finger twist in radians),
  `pointer.x` / `pointer.y` (the primary finger's last position, 0 to 1),
  `input.x` / `input.y` (the joystick axis a pad sprite's drag produces, -1 to
  1, zero at rest), `scene.active('name')` (true while the named scene is the
  one a switch_scene action, or the initial scene, last showed),
  `counter('name')` (a persistent counter's value, stepped by the counter
  actions below), `param('name')`.
- Comparisons: `>`, `<`, `>=`, `<=`, `==`, `!=` between a signal and a
  numeric or boolean literal.
- Boolean combinators: `&&`, `||`, `!`, grouped with parens.

That is the entire grammar. No arithmetic between two signals, no function
calls beyond the fixed signal readers above, no string concatenation, no
loops. A `when` expression nests at most 8 deep (parens or combinators);
deeper fails validation closed.

A `device.in_volume` signal reads a top-level `"volume"` region on the
manifest: `{"center": [x, y, z], "radius": r}` for a sphere or `{"center":
[x, y, z], "half": [hx, hy, hz]}` for an axis-aligned box, in world space. The
engine tests the submitted device pose against it on-device each tick and only
the inside/outside boolean reaches the lens; the pose itself never crosses the
ABI. With no world tracking or no volume declared, the signal reads false.

A `hand.in_region` signal reads a top-level `"region2d"` rectangle on the
manifest: `{"x": x, "y": y, "w": w, "h": h}`, all in the normalized frame (0
to 1 from the top left). The engine tests a tracked hand's index fingertip
against it on-device each tick and only the inside/outside boolean reaches the
lens; the landmarks never cross the ABI. Any tracked hand inside sets it. With
no hand tracking or no region declared, the signal reads false. Unlike the
world `volume`, this is a flat screen zone, so it needs no world tracking or
metric depth, only the 2D landmarks.

A lens may declare custom hand gestures beyond the canned classes in a
top-level `"gestures"` array (up to sixteen): each is `{"name": "rock",
"fingers": [t, i, m, r, p]}`, a name and five finger states in thumb, index,
middle, ring, pinky order, each `"up"` (extended), `"down"` (curled), or
`"any"` (unconstrained). The engine reads each tracked hand's finger poses and
`hands.gesture('rock')` fires while a hand matches the constrained fingers, the
same grammar the canned gestures use. A finger reads extended when its tip
sits farther from the wrist than its inner joint, a scale-free test.

### 6.2 Actions

`param_ramp` (animate a parameter to a target over a duration, one of the
curve primitives in 6.3), `param_set` (immediate), `play_animation` (a
named glTF animation clip), `play_sound` (start a voice for the sound at
the bundle-relative path in `target`, decoded from `sounds/` and mixed into
the audio the host pulls out, with optional `gain`, `loop`, a linear
`fade_in_ms`/`fade_out_ms`, and an equal-power stereo `pan` (-1 left to 1 right);
several fired at once layer on the mixer's voices; a `target` of
`builtin:<name>` plays an engine-synthesized effect with no bundled file, one of
`ding`, `chime`, `click`, `pop`, `beep`, `whoosh`, `swoosh`, `applause`,
`success`, `error`), `reset_timer` (name a timer
signal back to
zero), the counter actions `increment_counter`, `reset_counter` and
`set_counter` (step a named counter that `counter('name')` reads and that
persists across ticks, so a no-code lens keeps a score or a step index with no
script; `set_counter` writes `to`), and `haptic` (buzz the device: `target`
names the style, one of light, medium, heavy, soft, rigid, success, warning,
failure, and `to` is a 0..1 intensity hint the host drains through
`goss_session_pull_haptic`). `show` / `hide` toggle a draw node's visibility by
its id: a hidden node's pass is skipped in the composite chain so the frame
passes through it, and `show` restores it. `swap_subgraph` switches between
mutually exclusive variants named by their draw-node ids: it shows its target and
hides whichever node the previous swap on this lens made active, so a trigger
flips the lens between alternate draws. `switch_scene` shows every node of the
scene named by `target` (section 2) and hides the nodes of every other scene,
leaving nodes in no scene as they are. The change takes effect the tick the
action fires.

### 6.3 Parameter animation

Curve primitives, chosen per `param_ramp`: `linear` (duration_ms, from
current value to target); the easing curves `ease_in_quad`,
`ease_out_quad`, `ease_in_out_quad`, `ease_in_out_cubic`, and
`ease_in_out_sine` (all duration_ms, shaping the same progress through
their curve so the ramp still lands exactly on target when its time is
up); and `spring` (stiffness, damping, target; a standard
critically-damped-tunable spring integrated at the fixed graph timestep,
not wall-clock, so it is frame-rate independent and deterministic across
platforms for the conformance harness). An unknown `curve` value fails
validation.

## 7. Assets

Every file in `shaders/` is a fragment shader for a full-screen pass over
the current frame. A lens does not author its own vertex stage. The
runtime supplies one fixed vertex contract, `lenses/shaders/varying.def.sc`,
shared by every lens shader pass: `a_position`/`a_texcoord0` in,
`v_texcoord0` out, the same shape as the engine's own preview passes. A lens
fragment shader is GLSL source written to that contract (bgfx's shader
dialect: `$input v_texcoord0`, `#include <bgfx_shader.sh>`).

A `shader.pass` node may also name a mask channel with a `mask` field. The
valid channel names are the same set every mask-keyed node draws from
(`tint.pass`, `smooth.pass`, `retouch.pass`, `matte.refine`, `outline.pass`,
`occluder.pass`).
Seven come from the segmentation model: `person`, `background`, `hair`,
`body_skin`, `face_skin`, `clothes`, `others`. The rest ride the face and hand
landmarks rather than a segmentation model: `head` and `hand` follow the tracked
head and hand, `lips`, `eyes`, `brows`, `iris`, and `teeth` are the face parts,
`contour` and `highlight` are clustered face regions (contour the cheekbone
hollows, nose sides, and jaw; highlight the cheekbone tops, brow bones, nose
bridge, cupid's bow, and chin), and `lash_line` is the upper lash-line band
each eye's upper lid arc rises into. Four more mark the retouch regions:
`under_eye` the band below each eye, `nasolabial` the smile-line fold, `sclera`
the eye-white inside the eye contour with the iris punched out, and `t_zone` the
forehead and nose bridge. `ear` marks the strip where each ear joins the face,
filled from the face-oval silhouette landmarks beside the ears, for an earring
or an ear tint (the mesh stops at the oval, so it is the ear's join to the face,
not the whole pinna). `lid_inner`, `lid_center`, and `lid_outer` are the three
eyeshadow bands across the upper lid (inner corner, centre, outer corner), and
`lid_crease` the fold above, each unioning both eyes, so a lens gradients
eyeshadow across the lid. A makeup or retouch lens keys those directly. One more
is derived on the GPU: `hair_matte` is the strand-level hair alpha a `matte.hair`
source refines from the coarse `hair` class against the camera luma, a soft
feathered edge a hair effect keys in place of the hard `hair` bit; with no
`matte.hair` source in the lens it serves the zero mask. Three name the scene
around the subject: `sky`, `ground`, and `building` come from a scene-parse
segmentation model. No such model is wired in yet, so a lens may key these today
and they serve the zero mask until one fills the scene slot. `saliency` is the
main-subject matte: no built-in saliency model ships, so a lens fills it with
its own net through an `ml.infer` node's `mask` binding (the same author-
segmenter path the `person` channel accepts), keyed like any other channel;
empty until the model runs. Three name the clothes on the subject: `upper_body`
(a top, shirt or jacket), `lower_body` (trousers or a skirt) and `dress` (a
one-piece garment, a flight suit or overalls included), from the built-in
clothing segmenter the host enables, so a try-on or recolour lens keys a garment
the way a makeup lens keys a lip. The
shader reads the channel through `SAMPLER2D(s_texMask, 2)` beside the frame's
own `s_texColor`. When a named channel has no live data (segmentation
disabled, a single-class model without it, or no face or hand tracked for a
landmark channel), the sampler serves the zero mask so the masked effect draws
nothing, the same degradation rule every capability follows. A `shader.pass`
that names no channel at all samples the all-foreground default instead, so a
shader that reads `s_texMask` without keying a channel still runs over the
whole frame. An unknown channel name fails validation.

Compilation happens at package time, not on the device: the engine's pinned
shader toolchain runs wherever a bundle is built or validated, producing
compiled bytecode for every platform profile a conforming runtime ships
(Metal / SPIR-V / ESSL), under the same resource limits the engine's own
shaders compile under: bounded compile time, no toolchain escape
hatches, compiler diagnostics surfaced as validation errors naming the
source file and line. A shader that
fails to compile fails the bundle's validation; there is no partial
lens. The runtime never compiles GLSL; it loads whichever precompiled
profile matches its own active graphics backend and hands the bytes
straight to its shader loader, the same call the engine's own built-in
passes already go through. This is deliberate, not a shortcut: nothing
else in the engine compiles a shader on the device, a mobile app has no
business carrying a C++ shader compiler toolchain just to run
user-authored effects, and a bundle that fails to compile is caught at
package time by the same validator a lens author already runs, not
discovered by an end user's device.

### 7.1 Material graphs

Instead of writing a fragment shader by hand, a `shader.pass` node may
carry a `material` block: a node graph the engine lowers to a fragment
shader and compiles at package time, exactly like an authored one. The
block is an `output` index and a `nodes` array. Each node is an object
with a `kind` and, as its kind needs, `inputs` (indices into the array),
`params` (up to four numbers), a `name` (a texture or uniform binding),
and a `type` (the value type of a `constant` or `uniform`: `float`,
`vec2`, `vec3`, `vec4`):

```json
{"type": "shader.pass", "inputs": {"frame": "camera"},
 "material": {"output": 4, "nodes": [
   {"kind": "uv"},
   {"kind": "texture", "name": "texColor"},
   {"kind": "sample", "inputs": [1, 0]},
   {"kind": "constant", "type": "vec4", "params": [1.0, 0.5, 0.2, 1.0]},
   {"kind": "multiply", "inputs": [2, 3]},
   {"kind": "output", "inputs": [4]}]}}
```

The graph is a typed DAG. Sources take no inputs: `uv` (the frame
coordinate), `time`, `constant`, `uniform` (host-set by name), and
`texture` (a sampler bound by name, `texColor` being the frame itself).
A `texture` named `generated` is a generative input: a diffusion or
`ml.infer` style node targeting the `shader.pass` binds its output to that
sampler, so a prompt-generated map feeds the material graph and the shader
samples it like any other texture. Without a generative node driving it the
sampler reads the frame, so the pass still runs.
`sample` reads a texture at a coordinate. Arithmetic (`add`, `subtract`,
`multiply`, `divide`, `power`, `min`, `max`, `mod`, `atan2`) and the vector
and scalar functions (`dot`, `distance`, `normalize`, `length`, `saturate`,
`abs`, `floor`, `fract`, `sin`, `cos`, `sqrt`, `clamp`, `step`, `smoothstep`,
`mix`) carry their operands' types through. `split` takes one channel out of
a vector, `combine3`/`combine4` build a vector from floats, and `lambert`
and `fresnel` shade from a normal, light, or view. `refract` bends an
incident vector about a normal by an index ratio (the sphere-warp math), and
`colormatrix` multiplies a `vec3` by three `vec3` rows to apply a general 3x3
colour transform: a channel swap, a sepia or saturation matrix, or an rgb
per-channel gain as its diagonal. `atan2` with a radius from `distance` gives
the polar remap a hue rotation or swirl needs. The single `output` node takes
a `vec4` and is the graph's root.

Validation rejects a graph with a cycle, a dangling input, a wrong
argument count, or a type mismatch, naming the offending node. A valid
graph lowers to the same GLSL contract as an authored shader and
compiles to every profile the same way, so a material a lens authors is
a real compiled shader on the device, not an interpreter. A vignette,
posterize, pixelate, or edge effect is a material graph with no dedicated
shader; see the `material-tint`, `material-vignette`, `material-posterize`,
`material-pixelate`, `material-edge`, `material-color-matrix` (a sepia
colour transform through `colormatrix`), and `material-sphere` (a sphere
refraction through `refract`, `distance`, and `atan2`) reference lenses.
Neighbour
sampling (an edge detector reads offset `uv` and compares) works too, so
a material graph is not limited to per-pixel math.

glTF/GLB assets bind through the engine's existing cgltf adapter: the same
allocator-bridged parse, the same refusal of external file references (a glTF
asset inside a bundle may not reference textures or buffers outside that
bundle). Textures and LUTs are plain image files decoded through the engine's
existing image decode path, bounded by the per-file size limit in 1.1.

## 8. Validation and the error model

Validation is total and ordered: bundle structure and size limits first,
then `manifest.json` schema and JSON depth, then `engine_compat`, then
capability names, then parameter/node/trigger cross-references (a node's
`inputs` or `params` naming an id or parameter that does not exist, a
trigger's action naming a node id that does not exist), then shader compile,
then asset decode. Validation stops at the first failing stage and reports
every error found *within* that stage (not just the first). A manifest
with three unknown node types reports all three, not one followed by a
second run to find the next. Every diagnostic names the exact JSON pointer
or file path and line it came from; "invalid manifest" alone is not a
conforming diagnostic.

A bundle that passes validation is guaranteed, by this document, to never
crash the engine, never allocate past its declared node/parameter/trigger
counts, and never execute anything the manifest did not declare. This is
the load-bearing security property: **lenses are untrusted content, and
untrusted content only ever flows through typed, bounded, validated data -
never through code.**

A lens can be authored on device from a text prompt. `goss_compile_prompt` reads
a short prompt and emits a GLF manifest composing the engine's asset-free
post-effect nodes: colour-grade words (warm, cool, bright, moody, mono) pick a
single grade, and look words add a blur, bloom, fog, edge outline, or sketch
stylize. The nodes emit in a fixed chain order whatever the word order, so the
same prompt always yields the same manifest, and a prompt naming no look still
grades gently rather than emitting an empty lens. The result is ordinary GLF a
caller inspects, saves, or hands straight to `goss_session_activate_lens`; the
bundle needs no assets, so the manifest is the whole lens.

## 9. Conformance

The reference set (`lenses/reference/`) carries at least one bundle
per node type and capability class the format defines: shader passes, the
beauty nodes and the masked makeup passes, `mesh.face`, glTF models and the
face, body, skeleton, and world anchors, physics bodies with joints and
jiggle, cloth, strand hair, CPU and GPU particles, material graphs, the
post-effect passes, and the sprite, text, video, script, and audio-playback
paths. The validator runs
against every one in CI (`lens-validate-reference`). A core subset also
runs end to end through the production ABI in the pixel-hash conformance
harness: shader-tint (no capabilities), beauty-baseline (face),
background-swap (segmentation), trigger-anim (none; a timer-driven glTF
animation), hair-recolor (segmentation; the hair mask channel), face-paint
(face; a `mesh.face` texture warp), and face-mask (face; a glTF model on
`"anchor": "face"`). world-anchor (world) is proven separately on the
deterministic replay camera track. The byo-ml path is proven in the same
harness: an `ml.infer` node runs a bundled TFLite segmenter and a bundled ONNX
net, each driving a lens parameter from the frame; an audio.infer node runs a
bounded model over the microphone window and drives a parameter, a doubling net
reading about twice a constant tone and near zero on silence; an audio.infer
caption binding greedy-CTC-decodes a logits tensor into text read back by node
id, a synthetic net's fixed logits decoding to a known word; an audio.infer
diarize binding clusters embeddings into speakers, a flat tone and an alternating
tone reading as two distinct speakers and the flat tone returning to its own;
an audio.infer translate binding runs a greedy autoregressive decoder over the
encoder memory, a synthetic transition decoder walking bos to a to b to eos and
yielding "ab"; an audio.infer dub binding synthesizes the decoded caption to
speech and plays it into the mixer, the pulled audio carrying a voice with
dubbing on and silent with it off; an author ONNX
segmenter's output reaches the subject mask channel; an `argmax` reduce reads a
classifier's predicted class into a parameter; a model output moves a sprite
through its placement parameters; a restyle net's output image draws through a
sprite; a super-resolution net whose output is a larger square than its input
draws through the style sprite at the enlarged side (16 from an 8 input);
a two-input ml.infer net conditions on a bundled reference, feeding both inputs
and drawing, where the same model with no reference is rejected at load;
a dehaze.pass lifts the atmospheric veil, strength 1 darkening a hazy frame
where strength 0 leaves it untouched; a relight.pass lights the frame
directionally, angle 0 brightening the right over the left where the uniform
strength-0 frame stays even; a glare.pass recovers a blown highlight, strength 1
pulling the bright region down toward the threshold where the normal region
holds; a vignette.pass applies a radial luma-gain, a positive strength lifting
the corners and a negative sinking them where the centre inside the radius holds;
a lowlight.pass lifts a dark noisy region far more than it moves a highlight and
cuts the shadow noise, where the strength-0 denoise-0 control is untouched;
an undistort.pass applies the submitted radial map, a positive k1 shrinking a
centred disk and a negative growing it, where no intrinsics leaves it inert;
a grade.pass naming a channel grades inside its mask in full and attenuates
outside it, where the unmasked grade changes that outside too;
an awb.pass estimates a gray-world balance from the frame thumb and neutralizes a
color cast, pulling the channel spread to under half where strength 0 is untouched;
a per-session inference budget caps the heavy workers, four ml.infer nets all
loading under a budget of eight but only two under a budget of two;
a stabilize.pass steadies a jittering camera, the settled inter-frame motion
falling to under half of the same lens with stabilization off;
a zoom.pass magnifies a centred region, a factor of 2 growing a centred disk
toward four times its area;
a dereflect.pass attenuates high-frequency detail in the bright regions far more
than the dark, the bright texture softening to under half while the dark holds;
a harmonize.pass matches the person's color distribution to the background, the
subject's red falling and blue rising toward the background while it holds;
an inpaint.pass fills a masked object from its surrounding boundary, the removed
region's red falling and blue rising toward the field while the field holds;
a rolling.pass with a submitted camera rotation shifts each scanline by its
readout offset, a straight edge slanting under motion and holding without it;
a parallax.pass warps the frame by the submitted depth's distance from the focus
plane, the near band shifting under a device tilt while the focus band holds;
a roll_lock warp levels the horizon from the orientation stream, a tilted bar
coming level under a submitted device roll and holding without one;
a gaze_correct warp reads the eyeLook blendshapes and redirects the pupils, the
eye region shifting under a measured gaze while a far corner holds;
an auto_frame warp steers the tracked face to the anchor and target size, an
off-center small face recentering and growing while it holds without a face;
a temporal.fuse net averages a ring of the last N frames through its sprite, a
dark and a bright frame reading their mean, distinct from either;
a temporal.fuse interpolate net blends two frames by the authored phase, a low
phase reading toward the first frame and a high phase toward the second;
a temporal.fuse hdr net merges an exposure bracket submitted through the
frame-bracket op to its mean, holding off until the whole bracket lands;
an audio.enhance node cleans the outgoing microphone, a tone buried under
per-sample hiss losing its high-frequency step energy while a control holds;
a voice.transform node pitch-shifts the outgoing microphone by its ratio, a
300 Hz tone's fundamental scaling by 1.5 while the track keeps its length, and
warps the vocal-tract envelope by its formant ratio with the pitch untouched;
a diarized caption segment lands in the read-back ring, a decoded utterance
held with the times it spanned and its speaker, metadata and text read apart;
a temporal ml.infer net feeds the previous output frame into its second input,
a recurrent sum of the frame and its previous reading about twice a constant gray
where the same graph on a zero reference reads it once;
a diffusion loop over a bundled encoder, unet, and decoder restyles
the frame and draws it through a sprite; a diffusion lens with no encoder
generates from seeded noise and a text embedding, drawing the image through a
sprite; a diffusion lens keyed to the person channel composites its
generated image as the background behind the segmented subject; an img2img
diffusion lens with temporal coherence warps its previous frame by optical flow
and blends it into the restyle, holding the sprite steady across frames; and an
img2img diffusion lens masked to the face_skin channel in over mode composites
its restyle onto the face matte and holds the camera elsewhere; a masked-over
sprite mixes onto its region by mask_strength, the masked region moving from
camera at 0 to the full restyle at 1 while the region outside it never changes
with strength; a diffusion
node targeting a mesh.face node binds its generated image as the face mesh's
material texture; a splat.cloud node lifts the camera frame to a 3D point
set with a bundled model and draws it as a billboard cloud; a splat.cloud in mesh
mode reads the model's points as a grid and draws them as a connected 3D surface;
a diffusion node targeting a shader.pass binds its generated image to the material
graph's generated sampler; a selfie-source splat.cloud generates its avatar from
one submitted still through the avatar op and draws it off the per-frame camera;
a retarget avatar is reenacted by an injected source performance, an open source
jaw deforming the mesh where a closed one holds it at rest; a tracked avatar
renders in a toon art style and stays live, tracking an injected jaw while
differing from the un-stylized avatar; a colored splat.cloud reads a
six-channel model at stride six and draws each point in its own color;
and the prompt
compiler emits a GLF manifest on device that activates as a lens and renders.
The conformance harness runs today on the host (macOS): it renders each
covered lens through the production ABI and checks the output
byte-identical across two runs and against a tracked baseline
(`lenses/conformance-baseline.txt`), so a change that shifts a lens's
pixels shows up as a reviewed diff. Cross-platform value-stability for
anything resolution-independent (trigger fire timing, parameter curve
values at fixed timestamps) is the remaining work. The validator CLI (`lenses/validator`) is run against
every reference lens, and against a fuzz corpus of malformed manifests and
malformed shader inputs, in CI. A fuzz-found crash or leak is a spec
violation of section 8, filed and fixed before the next lens ships, not
triaged as a lens-author error. The table may ship instead as `assets/<id>.cube`, the text 3D lookup
format grading tools export (`LUT_3D_SIZE` 2..128 with an optional domain): the
engine reads it at activation and resamples it into the same tile grid, so a
grade made in a colour tool drops into a lens unchanged.
