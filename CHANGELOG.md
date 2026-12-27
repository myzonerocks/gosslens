# Changelog

Every change that reaches a user lands under **Unreleased** in the pull request that makes it.
A release moves that section under its tag with the date, and the release notes are that section.

## Unreleased

- A strength or amount dial writes a lens parameter as it moves: the new
  `goss_session_set_parameter` clamps the value into the range the manifest
  declares, so a look fades and a piece eases from the host as a finger drags.
- A makeup pass follows that dial: a tint takes `opacity_param`, a smooth and a
  retouch take `amount_param`, so a lipstick, a hair colour or a skin smooth
  eases live instead of standing at the value its manifest was authored with.
- A frame's rotation turns it clockwise, as the flag is documented and as
  cameras report it; tracker input is turned upright inside track_frame, and
  masks and landmarks follow the picture's turn and mirror. The mirror is the
  picture's left-right under any turn, pieces anchored in three dimensions and
  the face meshes take the same turn, and a render target is drawn top-down on
  OpenGL too, so a host on that backend reads, blits and captures it like the rest.
- The pixel conformance baseline is kept per target: the intel macOS lane
  pins its own digests.
- A catalogue family publishes in its table's order, so the pieces that read at
  once lead the rail.
- An inline manifest with components composes them from the component
  manifests the host staged, so a host with no file system wears several
  pieces at once the way a bundle directory does.
- A published colour configuration is read for its spaces, roles and roads,
  and a colour runs from one space to another through
  `goss_grade_config_apply` in every SDK, the files it names handed in by
  name, with what the engine does not run counted rather than guessed.
- The look-document reader is checked against the reference colour library's
  own test files: every one reads with nothing unsupported and answers within
  three parts in ten thousand of what that library answers.
- A scene's skeletons and skinned meshes are read and written: the joints
  with their rest and bind transforms, a mesh's joint indices and weights so
  many per point and the skeleton it binds to, reached through
  `goss_scene_usd_skeleton` and `goss_scene_usd_skin` in every SDK.
- A scene's cameras and lights carry their numbers: focal length, apertures,
  clipping range, f-stop, focus distance and projection for a camera; shape,
  intensity, exposure, colour, radius and cone angle for a light; read from
  text and crate, written back, and reached through `goss_scene_usd_camera`
  and `goss_scene_usd_light` in every SDK.
- Two modalities about the same moments are paired by time, the lag between
  their clocks is measured, their agreement is measured before it is
  trusted, and a verdict over a window abstains with the modality that was
  missing or the pair that was unmeasured.
- The spatial session carries the applicable OpenXR lifecycle: the published
  states and what each allows, the frame calls in order, a swapchain's images
  in turn, actions bound by interaction profile and extensions granted only
  where offered, all driven end to end by a simulated runtime.
- A scene's binary crate layer is read, and a package is read by its stored
  entries with the first stage file as the root; a stage is written back as
  a crate through `goss_scene_usd_write` in every SDK, the adopted subset in
  the tables the rest of the pipeline reads; the reference library opens what
  this writes, and this reads what it writes.
- A look document's references are followed through the documents the host
  hands in, through `goss_grade_clf_apply_with` in every SDK; half-domain and
  raw-half tables are read by the half's bits, and the older Lut1D spelling
  is read as the table it is.
- The OpenFX host renders over a window of the caller's, cut to the frame
  and walked in tiles, through `goss_fx_bundle_render_window`, and says
  whether an effect carries an overlay interact through
  `goss_fx_bundle_overlay`; overlays are named rather than drawn.
- A colour goes through the ACES reference gamut compression, or back out of
  it, through `goss_grade_gamut_compress` in every SDK, with the published
  thresholds, limits and power or seven of the caller's own.
- On Android a surface the Vulkan swapchain refuses, as Mali does for the
  usage bgfx asks of its format, is drawn through GL instead of failing the
  renderer; bgfx's failed bring-up already took the adopted device with it,
  so only the instance is released on that road.
- OpenEXR scanline images are read and written: half and float channels,
  plain or deflated, through `goss_engine_decode_exr` and
  `goss_engine_encode_exr` in every SDK, so a picture leaves and enters this
  engine in the interchange form a compositor reads.
- The OpenFX host renders a run of frames as one sequence, opened with its
  range and step and closed after the last frame, as the contract orders.
- The OpenFX host offers eight-bit, sixteen-bit and real pixels, refuses an
  image at a depth a plugin never claimed, and takes a plugin's clip
  preferences through the published action; a string property holds every
  value a plugin lists rather than the last one, and an image names its depth
  under the property the contract gives it.
- A look file is run whole: every process node in the order the file lists
  them, each read down to the unit range from the depth it states, the
  matrix, range, log, exponent, decision list, one-dimensional and cube
  tables included, where before only the first table was read.
- The OpenFX host answers the progress, timeline and message suites, each in
  the editions the headers publish: a plugin says what it is doing and how
  far it has come and learns whether the host wants it to stop, stands on the
  footage's timeline and moves along it, and posts messages the host keeps,
  an error or fatal one saying the render should stop.
- The catalogue lane publishes each family as its own short job, so a runner
  stopped under one family's zip loses that family alone and a rerun finishes
  what is up; `zig build catalogue-zip-<family>` zips one family on its own.
- A catalogue family past a thousand lenses publishes in parts, since a
  release holds a thousand assets at most: the later parts under the same
  name with `-p2`, `-p3` appended, and the catalogue file naming each lens's
  own part. The lane skips assets already up, so a rerun finishes a family.
- A scene stage composes: sublayers beneath the root, inherits, the chosen
  variant, references, payloads and specializes in the published strength
  order, a class prim's subtree brought where it is inherited and never drawn
  on its own, an over alone named rather than drawn. A host provides the
  layers a stage names with `goss_scene_usd_layer` and lets them go with
  `goss_scene_usd_forget_layers`, in every SDK. Transform ops now compose in
  the order they apply to a point, so a translate after a scale is unscaled.
  The standards register says what the stage reader composes and names its
  proofs, and the OpenFX host now stands in it with its reach and its gaps.
- The five catalogues publish the way a client fetches a lens: `zig build
  catalogue-zip` zips every wardrobe piece, character, ensemble, environment
  and voice and writes a catalogue file per family naming each lens, its
  family, its url, digest and size, so an api can offer them and a client can
  verify what it downloads.
## v0.19.1 (2026-12-25)

- The engine's own trained models are pinned at what ships: the instance
  matte and the voice conversion at the weights the release was measured
  with, and the clothing transfer pinned for the first time, each published
  as a release asset and named by digest, so a fresh clone reads the same
  nets the proofs did.

- The Kotlin SDK reads as its own lint writes it: four doc comments that had
  outlived their declarations are gone and the file carries the layout the
  gate checks, with nothing of the API changed.

## v0.19.0 (2026-12-24)

- What this release does not claim, measured rather than assumed: the
  instance matte reads 0.4088 overlap on photographs against a 0.95 target;
  the learned clothing transfer dresses drawn wearers and not photographed
  ones; hair hangs behind a coat rather than over it; the voice conversion
  keeps its shape under noise but comes out louder; and the thirty-minute
  device run, battery, heat and the Android matrix are not yet done. Each
  open reading has a proof that runs by name.

- The Kotlin SDK's native entry points keep their plain names whichever module compiles them,
  so an app that builds the SDK from source links the library the same way the published one
  does; before, a source build died on its first engine call with no implementation found.

- The web runs in every engine a browser ships. The tracking module no longer asks for the
  relaxed simd one engine refuses to parse at all, which had locked that engine out entirely, and
  a camera whose playback the page has not been touched for is held and started by the first
  touch or key rather than ending the preview. Chromium, firefox and webkit each draw through the
  real path.

- The body tracker lets go of a person who is gone. A lock carried from frame
  to frame is right on a feed and wrong across a cut, and the landmark model's
  own flag stays high on a crop that holds a different person; the worker now
  reads each frame coarsely and drops its lock and its hold when the picture
  changes wholesale, and asks the detector every eight frames whether a body
  is still where the lock says. Proven on the engine's own tracker, which no
  continuous proof had asked for two frames in a row before: nobody is
  reported after one empty frame, and a cut to another shot moves the tracker
  to the person now in frame within one frame.

- The matte is read three ways on development photographs, with the box line
  the old cutter drew, the line read off the person's own alpha, and the line
  the production tracker gives, all four acceptance measures for each, and
  the tracker's own line is written beside every single-person patch so the
  photographs are taught on the signal the engine actually hands the model.

- A hand in front of a transferred garment stays in front of it. The transfer
  takes an optional occluder, and whatever it marks keeps the wearer's own
  pixels however much cloth the model drew there: 248 pixels the cloth had
  taken come back as the hand, with the cloth around them untouched.

- The clothing transfer holds still when the picture does: the same frame draws
  the same answer to the byte, and a one pixel shift moves the drawn cloth by
  14.9 rather than jumping, which is what a feed needs from it.

- A printed garment stays printed. The clothing transfer is taught on cloth
  that is striped, checked and spotted as well as plain, and a stripe handed to
  it comes back as a stripe: 40.2 between rows of the drawn cloth, where cloth
  averaged to one colour would read nothing. Printed cloth is measurably harder
  than plain, 0.1904 off inside the garment against 0.1706, and the untouched
  region held at 0.1020.

- A matte candidate is chosen by how near it stands to every acceptance target
  at once, read on the patches the run held back. Choosing by overlap alone
  rewarded a round that traded the reached arm away, and choosing against the
  frozen set would stop that set being independent.

- Fabric behaves like what it is made of. A garment states how stiff its cloth
  is and the solver gives by that rather than by one number for every garment,
  so the soft veil carries 17.205 of relief a pixel against the stiff cape's
  6.452. Every drape in the catalogue states its own.

- A skirt hangs from the hips. Every worn sheet used to be pinned at the
  shoulder line, which makes a skirt a dress and leaves it answering the legs
  only by accident: it now reads 4,928 pixels of cloth below the waist against
  2,127, and both crossing the legs and taking a stride move it.

- A worn piece says whether the size it states was taken off the real product
  or is the nominal figure a standard gives for its kind, through
  `goss_session_worn_size`. A nominal figure and a measurement are both sizes
  and only one of them is a measurement, so a host is told which it has, and
  the try-on proof fails if the engine ever reports the first as the second.

- A skirt is measured against the legs under it rather than the shoulders over
  them: the proof reads only the part of the frame a skirt occupies, and both
  crossing the legs and taking a stride have to move the cloth there.

- The engine draws a garment onto somebody neurally, not just as a fitted mesh.
  A model of this project's own reads the wearer, the garment on its own and
  the garment's mask, and answers the cloth with how much of each pixel it
  covers, so what the garment does not cover comes back exactly as it went in:
  two different garments draw 23.7 apart inside the cloth and 1.4 outside it.
  The first trained version shifted the whole picture, 92 inside against 69
  outside, because a loss that weights the garment cannot promise the rest;
  stating the coverage and compositing by it can. It reaches a host through
  `goss_wardrobe_transfer` in every SDK, and the training corpus is drawn
  by the engine so every pixel's answer is exact.

- A garment is carried through a movement rather than settled in each pose. The
  figure strides, sits down and stands up again without the solver being let
  settle, and the cloth answers 60 of 60 moving frames, sits at 11,444 pixels at
  the bottom of the sit against 12,198 back at the top, and comes apart on none
  of them.

- Two people walk through each other and come out as themselves. The fixture
  this replaces only reordered a still array, which is not a crossing.

- A garment answers every pose a body takes. The same sheet is settled on the
  same figure standing, seated, crouched, kneeling, bent forward, twisted, with
  the legs crossed and mid-stride, and each draws its own picture rather than
  one picture eight times. Folding the arms across the chest moves the cloth
  over them. When the body folds up the cloth gathers rather than thins:
  120.7 cloth a row over 80 rows crouched against 94.5 over 134 standing.
  Getting there found three faults. A collider narrower than the sheet's own
  cell slips between its vertices and pushes nothing, so a limb is now never
  made thinner than a cell. A cape cannot answer an arm raised clear of it, so
  the arm is measured where the garment actually covers it. And a crouch or a
  kneel that folds only the legs leaves the shoulders where they were, which a
  shoulder-hung garment is right to ignore.

- A garment follows the person wearing it. The engine reads a build off the
  three bands it measures across the subject and states it as the amounts a body
  sculpt takes, so a lens fitted for a plain figure is fitted to whoever is in
  frame instead: `goss_session_body_build` and `goss_session_fit_to_measured_body`.
  The wearer's limbs now reach the solver as well, several points along every
  segment the tracking reports rather than one at the middle of four, so a
  sleeve has an elbow to rest on and a trouser leg has a shin. A garment also
  stays on through a dropped frame: the last figure it was carried onto stands
  in for a third of a second, then the sheet is let go rather than pinned to
  somebody who has left.

- A developer's bundle is accepted by one step: `zig build developer-accept`
  with the bundle's directory validates it against the edition, packs it,
  signs and verifies it with a key made on the spot, and reads the package
  back with tools none of this project wrote, which is the same road the
  reference packages travel.

- A depth of field can be declared as a lens: a `dof.pass` takes an f-number
  with a focal length and a sensor height, and the blur follows the aperture,
  a 50 mm lens at f/1.8 leaving the out-of-focus sides softer than the same
  lens at f/16, so a look is stated the way a camera is.

- The body tracker finds a person far from the camera. When the whole frame
  holds nobody it reads nine overlapping tiles at more than twice the detail,
  every fourth empty frame, and a figure at a quarter size in one corner is
  found within a frame with its nose inside that corner.

- A worn piece keeps its size when the body foreshortens: a torso bent toward
  the camera or an arm pointed at it reads shorter on screen and the pendant
  or armband on it no longer shrinks with it, a piece on an arm folded over
  the torso comes forward with the arm, and a torso-worn piece lies on the
  chest rather than at the body's own depth. Every try-on class now answers
  every pose of its anchor, a head turned to 0.9 radians included, and every
  sized class states its width and draws the larger size larger.

- Two people keep their identities through a crossing. Each face is matched
  to where its own motion predicts it rather than to its last place, so the
  frame where two people pass through each other no longer swaps them.

- A session forgets everyone it is tracking on request and keeps every model:
  `goss_session_reset_tracking` starts the body worker, the face identities
  and the held body from nobody, which is what a camera switch or a new clip
  needs, without paying for the models again.

- How the picture moved since the last frame is published rather than kept
  inside: `goss_session_camera_motion` reports the direction and how much of the
  frame moved rather than changed, which is the same reading a composited scene
  is already smeared along, so a host matches its own drawing to it instead of
  estimating the motion again.

- The matte is judged twice over, on a frozen set while it is being changed and
  on a sealed set once a version is finished. The sealed one holds 1,749 patches
  that share no picture with the frozen one, drawn at a seed neither the trainer
  nor the benchmark uses and photographed from a published split neither has
  read, and every reading of it is recorded so a model tuned against it would be
  plain to see.

- An effect somebody else wrote runs inside this engine. The published image-effect contract is
  answered from the project's own headers rather than a transcription of them: a plugin asks for
  the property, image effect, parameter, memory and threading suites by name, defines its clips
  and is driven through describe, create, render and destroy, rendering into the engine's own
  frame rather than bringing a renderer of its own. The contract's own example plugin, compiled
  unmodified from the pinned tree, is driven end to end and checked channel by channel, and a
  plugin bundle on disk is opened, counted, named and rendered through `goss_fx_bundle_count`,
  `goss_fx_bundle_identifier` and `goss_fx_bundle_render`.

- A grade authored elsewhere is read, applied and written back. A colour decision list comes in
  as the slopes, offsets, powers and saturation it carries, one colour goes through it in the
  published order, a look-up document is read from its own table, and the grade writes back out
  as a document another tool reads: `goss_grade_cdl_read`, `goss_grade_cdl_write`,
  `goss_grade_cdl_apply` and `goss_grade_clf_apply`.

- A headset's own numbers go straight in. The projection its field of view asks for and the
  matrix a pose makes come from the engine rather than from each app's own arithmetic, through
  `goss_xr_view_projection` and `goss_xr_pose_matrix`.

- Heard speech is bound to the person who said it, and a reading the engine does not recognise
  says so rather than guessing: `goss_fusion_associate_sound` reports no speaker where two mouths
  are too alike to choose between, and `goss_fusion_reading_strangeness` reports both how far
  from expected a reading sits and whether that is far enough to abstain.

- The face the engine draws reads and draws at 128 cells square from a corpus seven times larger:
  a face it never saw is redrawn 0.1549 away, two people's codes sit 0.4907 apart, and the same
  face under a different light and a small shift sits 0.1018 from its own code, nearly five times
  nearer itself than anybody else.

- A scene document is carried rather than counted. The reader composes rotations as well as
  translation and scale, a quaternion orient among them, and reads the mesh arrays themselves, the
  material bound to a prim, what a prim is for and whether it is drawn, whether the stage asks for
  it to be instanced, the variant set it carries and the layer it defers until something asks for
  it. A host reads one mesh out of a stage, its points, its face corners and the transform it
  carries, through `goss_scene_usd_mesh`.

- The matte is measured on a set that does not move: every patch named and digested, nothing in it
  trained on, half drawn here at a seed the trainer never uses and half cut from openly licensed
  photographs with their rights recorded beside them. The first reading it gives is an honest one:
  the model reads 0.8406 overlap on the drawn half and 0.2396 on the photographed half, which says
  plainly that it has never been trained on a photograph.

- The learned matte leaks a third less than it did while keeping what it recovers: on pictures it
  never saw it takes 0.0239 of what belongs to whoever else is in the window, against 0.0395
  before, keeps 0.8848 of its own person at 0.8396 overlap, and still answers 0.7758 of the cells
  that are the person's own and that the body line puts somewhere else. Absolute, squared and edge
  error all came down with it. Leakage is reported apart for the windows that carry an arm reached
  across, 0.0183, and for the rest, 0.0288, because one number over both hides which it did.

- How sure the matte says it is, is now checked against how often it is right rather than
  asserted: the trainer reads its answers back in ten bands on pictures it never saw and reports
  how far each band's claim sits from the truth in it, which comes to 0.0155 over every cell. The
  engine publishes that same quantity, the chance a cell is on the side it was put, so a host
  reading confidence is reading something measured.

- What the model answers now reaches the frame. The matte a composite keys through carries the
  model's own alpha where the body line gave a cell away, rather than a step made out of it, and
  the suite reads the alpha handed to the composite as well as the light that comes out: 0.385
  over the arm against the line's 0.000.

- The engine holds its rate on a phone: 1800 frames at 1920 by 1080 through the real path on an
  iPhone, 118.9 a second over the whole run, 119.9 over the first half against 118.0 over the
  second, the worst single frame 72 ms and 291 MB held at the end. The device prover reports it
  beside the bit-stable render and fails unless both come back.

- The whole suite has run end to end again, after the instance matte, the worn face and the voice
  conversion were each rebuilt: every proof cleared and none failed, with each model reporting in
  the engine what its own trainer measured.

- Every stated piece size in the shipped catalogue says what is measured and which published
  system measures it, and the sizes governed by one now come from it: a frame's boxed lens width,
  a hat's head girth, a shoe's foot length. What has no measuring system says so instead of
  implying one.

- The voice conversion carries twenty-one voices rather than eight, and is measured on recordings
  it never heard rather than on frames beside the ones it learned: a converted envelope sits
  0.7243 from the target voice against 1.4388 unconverted, which is 1.99 times nearer. Every fifth
  recording of every speaker is held back whole for that, and the trainer and the engine now read
  the model's shape from one place, so they cannot drift apart.

- The face the engine draws is drawn in colour, at four times the cells, through layers that halve
  and double a picture rather than one flat list of numbers: a face it never saw is drawn back
  0.1661 away on a unit scale, two people's codes sit 0.6212 apart, and the same face under a
  different light and a small shift sits 0.1449 from its own code, so the code carries the person
  rather than the picture. In the suite the worn face reads 2.614 levels away from the same donor
  worn as a picture and holds to 0.0004 between a short run and one three times as long. The
  training faces are cut by the engine's own tool from the same openly licensed pictures.

- A host reads how sure the matte a composite keys through is, through one operation whichever
  matte it is keying by: `goss_session_matte_confidence`. A matte the engine learned reports the
  model's own certainty there, so what the model is unsure of composes proportionally instead of
  being drawn as though it were certain, and a pass with a confidence floor refuses it the same
  way it refuses any other matte. A claim the model makes also settles over a few frames rather
  than appearing and vanishing between them, and starts from nothing whenever the keyed person
  changes or the feed skips.

- A composite keys the arm one person reaches across another, which keying by the line a body
  runs along cannot do at all: the learned matte draws it at 0.074 of the light a full keep would
  draw, against the line's 0.050, while keeping exactly as much of the keyed person as the line
  does and letting none of the other person through. On pictures it never saw the model keeps
  0.8966 of the person at 0.8406 overlap, 0.0569 absolute and 0.0219 squared error, and answers
  0.7833 of the cells that are the person's own and that the line puts somewhere else. The matte
  is read as alpha everywhere it is judged, because a cell half kept is half the person over half
  the scene.

- The engine reads the grey PNGs the format allows and not only the colour ones: a picture with
  one sample a pixel, at one, two, four or eight bits of it, and grey with an alpha beside it. A
  mask published as a one-bit grey picture used to be refused outright.

- The instance matte's training patches are cut by the engine's own tool from openly licensed
  photographs and their person masks, so the corpus is made the way the engine reads: a window per
  person, that person's coverage, whoever else is in it, and the body line beside the picture.

- The learned matte reads a patch the way a picture is read rather than as one flat list: a stack
  of three-by-three layers whose reach doubles at each step, so a cell is answered from the whole
  window around it and an arm can be traced back to the body it belongs to. The model is a
  hundredth of its old size and better on every measure it is judged by: on pictures it never saw
  it keeps 0.8513 of the person at 0.7999 overlap, 0.0664 absolute and 0.0287 squared error,
  0.0300 along the edges, and leaks 0.0156 of whoever else is in the window. The trainer now
  checks that the engine answers what was taught, cell for cell, out of the file it wrote, and the
  training scenes are drawn as the engine's own window on a person, at either framing, either
  reach, and at builds and rooms that vary.

- The learned matte is trained the way a matte is judged: error weighted along the person's own
  edge, a penalty on every cell it takes from whoever else is in frame, one lesson in five
  arriving without its guidance, and a split that holds back whole pictures rather than patches.
  It reports the overlap, the absolute and squared error, how well edges survive and how much it
  leaks. In the engine it refines the body line rather than replacing it, so a composite keying
  through it is never worse than one keying by the line alone.

- A composite can key a person through a matte this engine learned: an instance matte trained
  here from openly licensed person masks reads the subject matte with the keyed person's own
  body line beside it and answers which pixels are theirs. A lens names it; keying by the body
  line alone stays the default.

- The engine wears a face its own model drew: an identity model trained here from openly
  licensed pictures reads a donor into the code of who that is and draws the face back from
  that code, so a swap carries an identity rather than pasting a photograph, and the face holds
  still while the mesh under it settles.

- The engine speaks in a voice it was trained to: a conversion net of this project's own,
  trained from openly licensed speech and shipped as ONNX, is read back by the engine and run
  over the voice's own spectral envelope. A lens names the model and which of the learned voices
  to speak as, and the words stay where they were.

- The engine runs on a physical iPhone: the Swift demo's conformance mode builds for iOS
  hardware, installs over CoreDevice and reports a bit-stable render from the device itself. The
  Swift SDK compiles for arm64 again, and the iOS, Android and web slices build with the module
  the renderer gained.

- A person's own arm hides what they wear under it: an arm folded across the body is brought
  forward of the clothes it covers, the way a raised hand already was, so a coat goes behind the
  forearm rather than drawing straight over it.

- Shoulders can roll forward: a posture of its own that narrows the shoulder line and drops its
  ends without leaning the whole back, which the stoop already did.

- A mouth passing between two sounds holds both shapes: the weight a vowel carries is spread
  across the shapes by how close the sound sits to each in formant space, rather than jumping
  to whichever one wins.

- The whole conformance suite runs clean end to end: every proof in it clears, including the
  dozen capabilities that landed since the last whole run.

- The engine reads a person's own build rather than taking one stated for them: how far across
  they are at the chest, the waist and the hip, from their own matte at the submitted depth
  through the submitted lens, each with its own sigma and nothing claimed without all three.

- The person wearing a garment is in the solver with it: spheres down the torso and thighs
  carried onto the tracked figure every step, so a sheet cut to their span meets a body of the
  same span instead of hanging through empty air.

- A worn garment is cut to the person wearing it: the package states its sheet for a figure of
  ordinary build and the engine builds it at the tracked figure's own span, hanging from their
  shoulders from the first frame instead of swallowing them.

- A session answers what its own frames have cost, the middle and the worst and how many went
  over its budget, so a host decides from measurement whether a look belongs on the live path
  or in an offline lane rather than from a table somebody wrote.

- The memory a whole stack holds is measured over a minute of camera time rather than a few
  seconds, and it stays flat to the byte.

- The acceptance path is measured end to end through the published operations alone: an
  editable timeline imported and written back with its clip, a material graph imported and
  written as a lens carries it, motion graphics drawn frame by frame, and subtitles spelled the
  way the contract spells them.

- Keying one person out of several follows each person's own body rather than one point in the
  middle of them, so a tall person's head stays theirs when somebody else is standing level
  with it.

- Ageing is measured on somebody who moves, over a session long enough to drift: half a minute
  of camera time with the subject crossing the frame and moving in and out, the look as strong
  at the end as at the start and on the subject rather than where they had been.

- One avatar package now carries the build of whoever wears it rather than drawing the same
  figure for everybody: the rig is posed onto the tracked joints, so a long-legged person and a
  long-torsoed one of the same height are drawn as themselves.

- A worn garment answers the walk: the sheet's pinned row rides the tracked shoulders into the
  solver rather than being moved as a picture afterwards, so the hem trails and catches up and
  the garment changes shape as the person moves.

- A garment layer can state its thickness, and a sheet draped over it then rests on it rather
  than hanging through it: the layer below carries a surface of its own that follows its own
  folds at every step.

- A worn piece is finished by what it is made of rather than by the family it belongs to: gold,
  pearl, glass, leather, wool, silk and the rest each carry the published roughness of a
  finished sample, so a pearl necklace and a wool scarf answer the same room differently and
  the catalogue says which material each piece is.

- The colour a scene is matched to carries its own certainty: a frame at the top or bottom of
  the sensor's range has lost the colour it held, so a scene composited into blown-out footage
  keeps its own light rather than taking an average the light never had. A host reads both the
  average and its certainty, and reads how shallow the footage's depth of field is.

- A composited scene takes the footage's own depth of field: the engine reads how much sharper
  the middle of the frame is than its edges and softens the room behind the subject by that,
  so a backdrop behind somebody filmed wide open is as soft as the room behind them was.

- The whole-figure avatars keep a person's own proportions, head to height, arm to height and
  leg to height, checked with the rest of the suite rather than eyeballed.

- Simulated hair draws at the density it was asked for: the solver carries the strands it does
  not simulate, and the engine now reads those rather than the simulated tenth alone.

- Catalogue pieces state how wide they really are, in millimetres, and a host reads that against
  the measured body part, so a fit has both halves and the engine invents neither.

- The acceptance test a character is judged by is measured end to end: somebody wearing one turns
  their head and speaks, and the worn geometry answers the turn while the mouth answers the sound.

- A whole look running for a long stretch is timed frame by frame: the end of the session costs
  what the middle did, so a session that heats up or leaks shows as a number rather than a hunch.

- Changing voice mid-call while the frame path is drawing is measured and stays click-free, so a
  crossfade that only held in a quiet session cannot pass.

- A lens keeps drawing across a camera switch: landscape, square and tall frames in one session,
  each accepted and each drawn through the active lens.

- A simulated garment is shaded by its own folds rather than drawn as one flat silhouette: the
  sheet carries a normal per vertex taken from its own grid, and draping packages carry a light.

- A character's skin carries past the face onto the body and the hands the camera can see, so a
  transformed face no longer sits over untransformed hands.

- Ageing carries the skin's own fine grain as well as its creases, drawn from each pixel's place
  so it holds still, and the ageing looks carry both.

- A composite carries the matte's confidence through rather than switching at the line a
  document sets, so a reading that wanders across that line no longer flickers the frame.

- A composited scene takes the tone of the footage it lands in: the engine reads the average
  colour of both and carries the scene toward the camera's own.

- A piece worn in a replaced room reflects that room by what it is made of: the scene a composite
  drew is prepared as image-based lighting, catalogue pieces carry a real metalness and roughness,
  and a polished piece carries more of the room than a woollen one.

- Where a sculpted region of a face stops is measured rather than assumed: a strong sculpt adds
  no step to the picture that the frame did not already have.

- Audio and video are measured against each other over half an hour of a call, so a mixer that
  swallowed or invented samples shows up as drift rather than as a mouth out of sync at the end.

- A voice can be converted by what it is made of, not only by where it sits: a tilt across the
  spectral envelope and the nasal and chest bands, with voices in the catalogue built from them.

- A composited scene smears the way the footage around it does: the engine measures how far the
  picture moved since the last frame and carries that motion into the scene.

- A try-on fit is a measurement or it is nothing: the engine states the size of the part a piece
  rides only where a submitted focal length and a depth at both ends justify it, with the sigma
  of that measurement, and says it does not know otherwise.

- Every try-on class is measured where it belongs: each one draws over the subject it names and
  carries with that subject when they step across the frame, and a worn device is built to read
  at the joint it rides.

- A lens that puts another face on somebody must say where that face came from, synthetic,
  original or consented; one that says nothing is refused, and a host can read it back to
  disclose the change.

- A body can stoop as well as slim, and the catalogue carries aged builds that use it.

- Worn pieces order against each other: hair falls over the garment under it and a garment worn
  over another covers it rather than the two fighting over the same pixels.

- A hand held in front of a worn garment hides the part of it behind the hand, the way an arm
  already did, so a sleeve or a coat does not draw straight over the fingers.

- Simulated hair strands push apart from one another instead of passing through, so a shaken
  head of hair keeps its width rather than collapsing into a rope, and a lens sets how hard.

- A face can slacken as well as slim: the jawline gives way to its own weight, the corners and
  chin falling and spreading, and the ageing looks carry it. The hairline recedes in steps.

- Ageing reaches the neck under the jaw and the hands, not just the face: the engine derives a
  neck region from the jaw line and fills the hand region from a host's own submitted hands.

- A voice catalogue: what a person sounds like while they wear a look, each a package over the
  engine's own voice transform, and the suite proves no two of them shape a voice the same way.

- The accessory catalogue is made by silhouette and size: frames round, square, cat eye, aviator,
  wrap and oval; earrings stud to chandelier; hats cap to crown; footwear, bags, bands, nails and
  worn devices each in the shapes they are really made in, with the geometry following the shape.

- The clothing catalogue is cut rather than recoloured: every family is carried in each sleeve
  and hem it is really made in, from a sleeveless crop to a full-length cloak, and a garment's
  own geometry follows that cut.

- The environment catalogue carries every place under the conditions the air takes: overcast,
  rain, downpour, fog, snowfall, storm, golden hour, blue hour and night, each drawn rather than
  labelled, so a backdrop can match the weather a lens is used in.

- A garment a lens replaced keeps covering through a blink of lost tracking and lets go once the
  body has gone, rather than uncovering at the first dropped frame or hanging in the air after.

- Ageing a face draws the creases a region folds into rather than only deepening what the frame
  already carries, and the regions a lens masks by now work for a host that submits its own face
  landmarks instead of running the built-in tracker.

- A rigged avatar's fingers follow the fingers in frame, and its ankles turn with the toes, so a
  hand holds a shape rather than moving as one block.

- A talking avatar's mouth follows the sounds being spoken rather than the loudness: each window
  of audio is read into the mouth shape it was spoken in, which a lens and a host can both read.

- A composite can replace one named part of the room, a sky or a ground, and leave the rest of
  the frame as the camera saw it.

- A composite can key one person of several in frame, so a replaced background can keep one
  subject and put the room where everybody else was.

- A replaced background can carry its own depth, so a composited person stands inside the scene
  and walks behind what is nearer than they are rather than always in front of all of it.

- A replaced background can answer the person in it: the scene slides against where the subject
  stands, so stepping one way opens up the room the other way.

- A replaced background can be a moving clip rather than a still picture, played on the lens
  clock at the rate the clip asks for.

- A composited subject carries the colour of the scene behind them down the edge facing it, as far
  as the composite asks for, so a person standing in a red room is not the one neutral thing in it.

- A composited scene is drawn to the camera that is filming: the engine reads the softness and
  grain of the submitted footage and carries them into the scene, and a lens can read that
  measurement back.

- A subject can be lit by the scene behind them: the engine reads the scene's own light from the
  picture, with a confidence, and a composite says how far it may shape the subject.

- Hair falls onto a shoulder rather than through it, and each strand is lit, so a head of hair
  carries tone rather than one flat colour.

- The conformance suite runs the groups a change touches, several at a time, skipping the
  reference replay and the pinned baseline unless they are asked for, so a feature is proven in a
  minute rather than behind the whole suite.

- A contact shadow falls the way the scene's light throws it, with its own reach and depth, rather
  than always straight down.

- A replaced background can be placed by the camera that is filming: the submitted focal length
  sets how much of the scene fits in frame and gravity sets where its horizon sits.

- Several people in one frame composite as several people, measured across the frame rather than
  assumed from one subject.

- A composite says which way it fails: holding the camera frame, or covering it with the backdrop
  so a room somebody is hiding stays hidden when the matte goes soft.

- A host can hand a person their own voice back while they keep wearing a character, and the
  switch crossfades so it does not click mid-word.

- The wardrobe carries receding, thinning and greying hairlines alongside the rest of the styles.

- A cloth garment can be worn: a body-anchored sheet hangs on the tracked figure, draped by the
  simulation and ordered against the figure's own limbs, with capes, shawls, skirts, scarves and
  veils in the wardrobe.

- A retouch can age or rejuvenate skin, and the wardrobe carries an age series from child to elder
  that moves the sculpt, the skin and the hair's grey together.

- A region sculpt stays inside its own radius: a negative scale amount used to reach past it and
  drag the whole frame toward one sample.

- Smoothing follows the person rather than the slot they arrive in, so reordering several tracked
  faces no longer crosses their histories.

- Whole-figure avatars: a generated skinned humanoid whose joints carry retarget names, so the
  body follows the tracked skeleton rather than riding the torso, in eight proportions.

- The wardrobe carries body builds a host applies to whoever is in frame, each proven to reshape
  the tracked figure in its own way.

- The reshape bank sculpts the upper lid: a crease from smooth to a deep fold, a hooded outer lid,
  and an eye set deep or prominent.

- Characters cover the published skin tone scale across a face-shape parameter space, so the
  catalogue carries the range of faces people have rather than one kind of face recoloured.

- Hair is grown from the scalp as strands with their own length, curl, kink and volume, and the
  wardrobe carries the styles built from them: straight, wavy, curly and coily textures, locs,
  braids, cornrows, twists, buns, ponytails, fades and crests.

- A talking avatar shapes its mouth to the sound rather than only opening it: the voiced and
  unvoiced bands drive the funnel and stretch visemes apart.

- The tracked body occludes what is behind it: a wing, a tail or a bag on the far side of a turned
  figure now goes behind the body rather than drawing over it.

- Characters carry fangs, facial hair and a hairstyle as geometry on the tracked head, with hair
  coloured as hair rather than as horn, and an ear that grows from the side of the head.

- Every generated reference-lens asset is written by one tool from one table, with a check that
  each still matches the builder it came from, in place of a file per asset that nothing ran.

- Characters wear wings, a tail and claws on the joints those belong to, and anything that hangs
  from a body or a hand now trails the movement the way a hanging piece on a head already did.

- The composite is measured through motion and a changing exposure, so a cut that follows the light
  rather than the subject fails the suite.

- A composite can state the matte confidence it refuses to draw below, and holds the camera frame
  instead of cutting a guessed edge through the subject.

- An overlay garment is fitted to the figure wearing it: its width follows the measured
  shoulders and its length the torso, rather than one uniform torso scale.

- A worn piece can name the body joint it rides, so footwear sits on the ankles, a bag on a
  shoulder and a brace on a knee or an elbow, each turned by the bone that reaches it. The
  wardrobe gains shoes, bags and worn devices built on that anchor.

- The character catalogue grows past a thousand: new families with their own sculpts, builds,
  worn geometry, grades and voices, and more colourways in every family, each one proven to
  activate, draw over a tracked face, and differ from every other.

- A worn piece travels with a walking subject, measured step by step across the frame.

- Hair in front of a worn piece hides it: every face-worn package carries the strand-matte pass, so
  a drop under a curtain of hair goes behind the hair rather than over it.

- A worn piece behind a turned head is hidden by the head: the tracked face and the skull behind it
  are written into the depth that anchored meshes draw against, and chain targets carry the depth
  buffer that ordering needs.

- Worn geometry draws as a solid: a model mesh anchored to a face, a hand or a skeleton is lit by
  the lens light, its back faces culled and its depths ordered inside its own view, so a horn's far
  side stays behind its near one and a ring reads as metal rather than a flat patch of colour.

- The Academy's colour spaces sit beside the display ones: ACES2065-1 and ACEScg built from their
  own primaries, ACEScct for grading, and a white adapted in the Bradford cone response when a
  conversion crosses between two different whites rather than pretending they are the same.

- The register says what the engine does today: the transition contract is qualified now that a
  library is read file by file and an import draws its own join; the drawing, animation and
  material entries carry the transforms, gradients, shape contents, archives and the end to end
  drawing that have since landed.

- An inventory names every subsystem and every adapter, what each is for and the standards entries
  that govern it, written by walking the tree so a part nobody described fails the step rather than
  going unnoticed.

- Three register entries that a pinned entry had already superseded are gone, one of them still
  claiming no upstream shader was imported; package signatures are qualified against the tests that
  now cover them.

- A third party's own experience ships as an example: a lens and a template authored outside the
  engine, packed and signed by the published tool, and drawn by the engine as their look rather
  than its own.

- A packed package is read by an independent consumer's own tools, the standard library's zip
  reader and JSON parser, so interoperability is measured rather than asserted.

- A drawing is drawn, not only read: its shapes are rasterised into the pixels a caller asks for,
  filled with their own colour or the gradient they name, which the rasteriser now paints across a
  shape rather than flat.

- An animation document is drawn, not only read: every shape layer live at a frame is placed by
  its own transform and filled with the colour its author gave, so a motion graphic authored
  elsewhere plays here.

- A scene document in its text form is read for what it holds: the stage's units and default prim,
  the prims this engine has a kind for at their own paths with their transforms composed, a mesh's
  stated geometry, and the layers a prim points at. What it does not carry it names.

- A project works out the reel its tracks describe once and keeps it until an edit changes them,
  so a host scrubbing or walking an export is not paying for the same derivation many times a
  second.

- An editing benchmark measures importing, editing, seeking and exporting over the templates the
  build ships, each stage against a budget per operation.

- An imported transition may name one texture of its own and read it: the host binds a defined
  source as that texture, the shader wipes along it, and a file naming more textures than the
  engine has slots for is refused by name rather than drawn with one it did not ask for.

- A reel's audio mixes through buses rather than one bus: a bus carries its own level and
  processing and may feed another, an item feeds a bus and may send to a second at a level, and the
  music takes a route of its own. A routing that loops still renders, landing on the mix rather
  than going round.

- A written file is read in every form the container edition allows, the large box size a platform
  encoder stamps included, which is what the engine's own reader could not open before.

- An export is checked where it ends and where a seek lands: frames read out of order carry their
  own pictures, the video covers the frames that went in, and the audio ends beside it.

- The templates every build carries are the qualified catalogue: the five thin ones written before
  this work are gone, and the twenty-five that ship are the ones the suite plans with, each pacing
  a reel no other paces and each listed with its licence beside them.

- The five benchmark families are packages of their own: a clean montage, paper reveals, a
  cinematic warmth, a glitch and a seasonal layered look, each with its own lens and template, and
  each drawing a look no other family draws from the same frame.

- An alpha catalogue of templates ships beside them, every one registering, planning a reel from
  the same stills and pacing it unlike every other, listed with its licence, and the registry's own
  replacement rule checked against the catalogue rather than a document written for the test.

- A device probe runs the benchmark slice through the shipped library itself, resolving each op
  by the name the header carries rather than linking the engine's own sources.

- The benchmark template carries its own artwork: a paper sheet and the torn edge it reveals
  through, generated from a seed with the generator's version recorded beside them, packaged with
  the lens and drawn over the graded frame.

- A package can be checked by the engine rather than by the tool that signed it: a host asks
  whether what it was handed is what the author signed before anything inside it runs, and one
  flipped byte is not.

- The benchmark slice is written against the published surface in C, Swift, Kotlin and the web, the
  same calls in each: check the package, build the reel from stills, read it back as a project and
  pace the export. The C one runs in the suite.

- A material document is drawn end to end: it becomes the JSON a lens carries, the packaged lens
  carries the shader compiled from it, and a reference lens built from `lenses/materials` draws the
  tint its document states.

- A shape layer's own contents are read: paths with the tangents either side of each vertex,
  rectangles and ellipses with their size, fills and strokes with their colour, and groups nested
  under their own transform. A shape type outside the set is named rather than drawn as something
  else.

- A dotLottie archive hands over the animations it carries, so the reader that reads a bare
  document reads an archived one too.

- A drawing's own transforms are applied rather than reported as dropped: translate, scale, rotate
  about a point, matrix and the skews. Its gradients are read with their stops, and a shape says
  which gradient paints it.

- Three categories are calibrated rather than one: the engine's own classifier was run over a
  held-back corpus through the engine's own runtime, and alcohol, weapons and fire each reach a
  point where at least nine of ten positives are found while fewer than one negative in twenty is
  called positive. Every row now names the net it measured, and a category whose curve never
  reaches a usable point stays raw with its curve published.

- The perception record says what each of its numbers rests on: the frame's own geometry and counts
  carry no claim, and a reading of the world is raw until a measurement backs it. The record cannot
  declare a reading calibrated while nothing measures it.

- Subsampled colour is handled where the standards disagree: a chroma plane is written at half
  resolution and read back at the siting its standard states, on the first luma sample of a pair or
  between the two, rather than assuming one of them.

- A frame is drawn the way it is meant to be seen, by the EXIF arrangement a file carries. A
  quarter turn swaps the frame's own axes and the size it lands at is reported.

- The lens edition publishes a field schema per node type: every field each type's settings object
  carries, its kind, whether a document must carry it and the default it takes. It is written from
  the engine's own structs, and the build fails if the two disagree.

- A project is the canonical object the reel comes from: it answers a frame at an instant, the
  cadence walk of an export, and the media behind an item index, all from its own tracks, and the
  answers agree with the automatic edit it was built from.

- Text, graphics and effect tracks are edited through the project: a track says what it carries, a
  text item carries the words to draw, and an effect hangs on a clip with the scalar a linear
  retime reads. The roles ride a video track's metadata, which is where the interchange edition
  leaves room for them.

- A build answers what its project API can do, from its own limits: the track roles it edits, the
  tracks and children it holds, the transitions it draws and imports, and the interchange edition.

- A cut's speed ramp is enacted in the audio path: a cut at half speed reads half its source over
  the span and plays it over twice as long, at pitch rather than resampled.

- An imported transition reads the frame's aspect ratio where the upstream dialect puts it, rather
  than the recipe angle the engine's own pass carries in that slot.

- A reel's media is opened, kept and let go by the scheduler rather than by a host guessing: an
  item binds to the media it decodes from, a budget says how many may stay open and how far ahead
  to read, a step reports what opened, closed, starved and stays, and a frame is decoded by seeking
  inside media already open. An item nothing holds open is refused rather than opened behind the
  budget's back.

- Android decode no longer reads the media type from a format it has already deleted, which is why
  no decoder would open there.

- A second device probe drives the scheduler against real decoders: a reel of more media than the
  budget holds, walked end to end, with every frame decoded from what is open and the cost of each
  open and each decode reported.

- An offline export on Android encodes the composite's own cpu pixels: the encoder moves off its
  input surface for the first such frame and the pixels convert through the kit's one conversion
  authority. Both encoders now wait for a buffer and drain what is ready rather than failing when a
  whole file arrives faster than the codec takes it.

- A written file's tracks can be read back for their own timing: each track's timescale, duration,
  sample count and the range of steps between its samples, which is where drift shows.

- A device probe measures an export where it will run: a reel of cpu frames and the matching audio
  through the platform encoder, then the written file read back for frame count, frame spacing and
  how far the audio runs past the video.

- Paper, film and digital transitions are drawn from qualified shaders: a torn paper edge with
  its warm fibre, a burn through the frame with its hot ring, and slipped blocks with the channels
  pulled apart. Each is imported through the same reader and importer any upstream file takes, and
  a session picks one by the name this build reports for it.

- A library of upstream transition shaders is qualified file by file: each file's author,
  licence, parameters and refusal are reported, and a report is written for the library. A
  shader may now define its own helper functions and count loops to a literal bound, both of
  which are compiled rather than refused.

- An imported transition draws the join itself, with its author's own knob bound at draw time,
  and a session chooses between the imported pass and the registry's recipe. The imported
  reference fade draws the same halfway frame as the crossfade it is a fade of.

- An upstream-contract transition shader is imported in the build: read for its author, licence and
  uniforms, turned into a pass, and compiled for every backend alongside the engine's own shaders.
  The reference file is `lenses/transitions/fade.glsl`.

- A classified upstream shader is rewritten into the dialect this engine compiles: the frame reads
  and the progress become the uniforms the join pass already carries, an author's own knob stays a
  knob, and the transition function becomes a fragment entry point. A refused shader is never
  rewritten, because a classification that says no is the answer.

- Upstream transition shaders can be read before any of them is imported: the author, the licence,
  the uniforms with their defaults, and whether the body stays inside the subset this engine
  compiles. A file with no licence line is never importable, whatever else it says.

- Compositing gained the non-separable blend modes (hue, saturation, colour, luminosity), which read
  a whole colour rather than a channel, and group isolation and knock-out: an isolated group blends
  within itself, a knocked-out one replaces what is behind rather than blending with it.

- One graph serves preview and export: each side of a join is read through its cut's own rectangle
  and wears its own stops on the renderer as well as on the CPU, and the proof draws the same reel
  frame both ways and compares them.

- A seek into a temporal effect has a declared policy rather than a guess: `goss_engine_autocut_checkpoint`
  says where to start rendering and how many frames to run before the one asked for, and the window
  never crosses a cut, because history from before one belongs to another shot.

- The working space is written down: linear light on Rec.2020 primaries at D65, diffuse white at 203
  candela per square metre, peak 1000. Conversions pass through it, a signal coming down to a dimmer
  peak is tone mapped, and one moving between two high dynamic range profiles is not.

- A material document is imported, not only measured: the mapped part is built as a material graph
  and validated, with a sampler synthesised for an image's file and a constant's literal read from
  the document's own spelling. A caller is told whether the document is one this engine can draw.

- A project pins the packages and assets it resolved, each with the digest it had at the time, so a
  registry that moves under an open project is visible rather than silent. A name pinned twice
  updates rather than repeating, because a project resolves a name once.

- Audio gained the operations a mix needs: a clip stretches in time without moving its pitch, so a
  speed ramp is enacted rather than resampled; a track carries a three-band equaliser and a
  compressor; and one part of a sound can be kept through `goss_audio_keep_part`, harmonic for what
  holds a pitch and percussive for what does not.

- The container carries reordered frames: a composition offset per sample where a codec reports one,
  an edit list where the first sample is shown after it is decoded, and sixty-four bit chunk offsets
  once a file passes four gigabytes, decided before the header is written because that decision
  changes the header's own length.

- Interchange documents are written at the current clip schema, with the media reference map and the
  key that names the live one, rather than at the older single reference. Upstream reads what comes
  out, and the reader still accepts both.

- An export can be written from rendered pixels: `goss_engine_recording_submit_rgba` takes a frame
  a caller drew and the timestamp it belongs at, so a file comes out of a project with no camera, no
  viewfinder and no wall clock. Proven by decoding the result back at its own shape, frame count and
  colours.

- Two defined sources can be joined at the head of the composite by a transition, and the frame the
  renderer draws matches the reference pixel for pixel for a crossfade, a wipe, a zoom and a flash.
  A preview and an export now run the same arithmetic rather than two that look alike.

- A join draws on the GPU from the same recipe the CPU reference uses: one shader, compiled for
  every backend, taking the outgoing and incoming frames and the behaviour, progress, angle and
  reach the registry carries. A preview and an export that disagree are two different edits, so
  both sides run the same arithmetic.

- An agent can take an edit out: the tool surface gained `export_timeline`, `export_captions`,
  `frame_at` and `export_walk`, the same operations a host uses, each exercised by the server's own
  proof.

- A package can carry edit templates. A `templates/` folder is part of the bundle profile, each
  document read through the engine's own parser at validation, so a package cannot ship a template
  the engine would refuse at registration. The Paper Memories reference carries one beside the look
  it grades with.

- Material documents can be read and measured: `goss_material_read_materialx` says how many nodes a
  document holds, how many map onto a node this engine draws, and how many do not, so a host learns
  what it would lose before it imports anything.

- Lottie documents can be read: the clock, the layers, and each layer's transform tracks with the
  Bezier handles every keyframe was authored with, so interpolation stays with whatever evaluates a
  timing rather than being baked at read time. Shape contents, text and effects are named rather
  than carried.

- Vector drawings can be read: paths, rectangles, circles, ellipses, lines, polygons and polylines
  land in the unit square a shape node draws in, scaled by the view box, with fill, stroke and fill
  rule. An arc, a transform, a gradient or anything else the reader does not carry is named rather
  than dropped, and one arc does not lose the rest of a path.

- Animation timing follows the W3C profile: a delay, a duration, fractional iterations, a
  direction and a fill turn a time into an iteration and a progress, and the easing functions are
  the linear, cubic Bezier and step families with all four jump positions. Outside the active
  interval with no fill, a caller is told to leave the value alone rather than writing a default
  over it.

- A transition is a name and a recipe, and a host can add one at run time through
  `goss_edit_transition_register` with no change to the header or any SDK. A wipe sweeping down and
  the wipe sweeping across are the same behaviour with different parameters, which is what lets the
  registry grow. The retired closed transition enum is gone from the header.

- The lens edition carries a node catalogue, and the engine's own registry is checked against it in
  the build: a type in one and not the other fails rather than surprising somebody later.

- A whole frame can be converted between colour spaces and transfer functions, with alpha carried
  untouched and an optional tone map for the highlights, through `goss_color_convert_frame`.

- Nested compositions, effects and markers travel through interchange instead of being reported as
  losses. A stack inside a track is read and written as one, a clip's effects and markers come
  through with a time warp's scalar, and the project's clip read-back names a nested composition
  rather than skipping it.

- `zig build otio-oracle` hands a document this engine wrote to the upstream implementation at the
  pinned edition and checks what it reads back. The lane skips loudly when upstream is absent,
  because a lane that passes by being absent is worse than no lane.

- Interchange is checked against documents this engine did not write. Fixtures from the upstream
  implementation at the pinned edition are read in the build, which found two defects: a clip's
  media was invisible because the current schema holds its references in a map, and effects and
  markers on a clip were dropped without a word.

- A project pins the template it was drawn by, with the digest that template had at the time, so a
  later version registered under the same id does not change what an open project resolved.

- The generated-lens editing path is retired. A plan used to be written out as a lens that drew
  itself from timer triggers, which was a second renderer living beside the canonical one;
  `goss_engine_autocut_to_lens`, `goss_engine_autocut_lens_window` and
  `goss_edit_transition_lens_drawable` are gone, and the compatibility revision moves with them. A
  reel is drawn through the explicit-time renderer, the audio bed and the muxer; the lens format
  itself is unchanged and still what an AR lens is written in.

- A project can be edited: a track added, a clip placed at a position, a join set before a clip by
  the name the registry carries, a child removed, a child moved. A join with no clip before it is
  refused rather than written, because a transition joins two shots.

- A project is a thing a caller holds. `goss_project_*` opens one empty, from the plan an automatic
  edit built, or from an interchange document, reads its tracks and children back, and writes it out
  again, with what the subset could not carry counted rather than dropped.

- A reel's audio is mixed by the engine: each cut's own sound placed at its own sample and played
  at the gain the plan gave it, the chosen track ducked under it, and the programme loudness of the
  result reported with the mix.

- The engine renders the reel's own frame at a time, rather than handing a host the fields and
  leaving it to apply them: each side is read through its cut's rectangle and wears its cut's
  exposure and white balance before the transition joins them.

- An export lands as a file. The ISO base media container is written from encoded samples through
  a muxer a host feeds incrementally: tracks keep their own clocks, every sample offset points at
  its own bytes, a variable frame rate writes runs rather than a row per sample, and closing a
  muxer without finishing cancels the export and leaves no partial file.

- A score becomes a verdict in one place. `goss_reading_decide` compares a reading to a threshold
  only where a measurement backs it and abstains otherwise, and a presence built from raw readings
  now reports no verdict however many readings agreed.

- A scheduler decides which media stays open: what to open for a time and a read-ahead window,
  what to let go when the budget is full, and which media the budget could not hold. Decisions come
  from the timeline rather than from playback history, so a seek reopens nothing that is already
  resident.

- Colour is converted, not only tagged. The sRGB, BT.709, perceptual quantiser and hybrid log
  gamma transfer functions, primaries matrices built from each standard's own chromaticities, a
  named tone map, and studio to full range for eight-bit video, reachable through
  `goss_color_convert`.

- An export is planned at an exact cadence. A rate is a numerator over a denominator, so 30000/1001
  is itself rather than 29.97, a frame index maps to an instant with no drift however long the reel
  runs, audio samples are placed against that same clock, and a reel that ends mid-frame still ends
  on a whole frame.

- A join can be composed frame by frame on the CPU from the transition's own sampling, through
  `goss_composite_join`. A wipe hands pixels over by column, a flash throws its colour over the
  result, and either side of a join may be absent. This is the reference a GPU path is compared
  against, and what a host without one renders with.

- Captions are a track of the project, not a loss reported at the edge. A reel carries its cues on
  the reel's own clock, exports them as WebVTT through `goss_engine_autocut_to_vtt`, and carries
  the same text in the interchange document; a WebVTT file reads back as cues, and a cue setting
  this does not apply is named rather than dropped.

- Offline audio: several tracks of clips mixed on one timeline at sample-accurate positions, with
  gain, linear and equal-power fades, ducking and written silence in the gaps, plus programme
  loudness by ITU-R BS.1770 and the gain to an EBU R128 target. The meter found a filter bug that
  read every measurement 2.8 dB hot.

- A host can ask which media a reel needs resident over a time range, so a thousand-clip project
  binds textures for the cuts that overlap the window rather than for the whole project.

- A lens no longer draws every join as a fade. A lens ramps a sprite's opacity, which is a
  crossfade; a wipe, slide, flash or zoom written that way was a different transition wearing the
  name. Those joins are written into a lens as cuts now, and `goss_edit_transition_lens_drawable`
  says which is which so a host can draw the real join from the transition sample.

- Compositing and blending follow the W3C formulas rather than whatever a shader happened to do.
  The twelve separable blend modes and source-over are implemented on non-premultiplied colour and
  reachable through `goss_composite_blend`, so a host drawing its own overlay uses the engine's
  arithmetic.

- A reel can be read at an explicit time rather than played forward. `goss_engine_autocut_frame_at`
  answers which media is live at a value-over-rate time, where each is read from, and how far
  through a join the frame is, and it answers the same whatever order the times are asked in.
  `goss_edit_transition_sample` hands a host the join itself, so one drawing its own frames joins
  two shots the way the engine would instead of fading them.

- A transition is defined by what it draws, not by its name alone. The registry edition pins the
  sampling contract: where each frame is read, how much of the incoming frame shows and how much
  white is thrown over it, with progress 0 resolving the outgoing frame and 1 the incoming. Wipe,
  slide, flash and zoom are now distinguishable from a crossfade and from each other, which the
  vectors hold them to.

- The edit template, lens and perception formats are defined by published editions under `spec/`,
  with normative text and test vectors beside it, rather than by whichever reader happened to be
  compiled. The readers run every vector in the build, so a sentence nothing exercises cannot ship.
  Two defects the vectors found: the perception reader trusted a buffer over the record's own stated
  length, and a template member the format does not define was read as an absence and filled with a
  default, so a misspelled member silently produced a cut nobody wrote.

- A template is registered by id, version and digest. An id is the identity a template keeps while
  the index an engine hands back moves, and `goss_engine_template_by_id` answers it. Registering an
  id already held replaces it only at a later version; the same version with changed content is
  refused, told apart by `goss_engine_template_digest`, which is taken over the template as parsed
  so reformatting changes nothing. Templates now carry their version across the boundary, which
  grows `goss_edit_template` and lifts the ABI compatibility revision to 2. The web SDK read that
  struct at a stale size and allocated short for it.

- A template the engine cannot hold is refused instead of quietly shortened. A longer cadence,
  transition list or palette used to be truncated at the limit and parse as if it were what the
  author wrote; now it fails and says so. A value that is not finite never reaches a field, and a
  clip count must be a whole number inside a range rather than a float the cast rounded away.

- A plan opens as a timeline rather than a list of cuts. Each cut becomes a clip that keeps the
  identity the planner gave it, transitions sit between the clips they join, the chosen track is
  its own, and the speed ramp, colour stops, gain and reframe path travel as a binding beside the
  document because the published vocabulary does not carry them. Captions have no track in that
  vocabulary, so their loss is reported rather than assumed.

- A transition is named, not numbered. The closed list of six is gone; a template, a document and
  a package all carry the stable name, the engine answers which names it draws and what number
  each has in this build, and that number is an index a host must not write down. Each name also
  says what an OpenTimelineIO document calls it, and whether the clips either side overlap, which
  a cut does not.

- Timelines are read and written as OpenTimelineIO rather than as a format of our own. Tracks,
  clips, gaps, transitions, media references and time ranges come in and go back out at the exact
  rational times they arrived with, metadata the engine does not own is carried through untouched,
  and anything outside the supported subset is named in a loss report instead of disappearing.

- Edit time is exact. A frame at 29.97 is 1001/30000 of a second and no binary float holds it, so
  times are an integer value over the clock they were counted against, conversions round to a
  named rule, and anything that would wrap is refused rather than silently landing elsewhere.
  Ranges are half-open, so cuts sit end to end without overlapping or losing the instant between.

- A long reel no longer writes a lens the runtime refuses to read. Each cut costs a sprite, five
  parameters and six moves, so a reel past about forty cuts exceeded what a manifest may hold and
  the lens failed at load rather than at write. The engine now says how many cuts one lens carries
  and writes the reel a window at a time from a cut a caller names, with the ceilings read from the
  runtime that parses them rather than copied.

- The engine says which specification each capability answers to, and the build refuses a claim
  without evidence. A register carries the edition, class, status, scope, tests, deviations and
  licensing per capability; an entry that says qualified without naming a test, or against an
  unpinned edition, fails.

- A caller now names the compatibility revision it was built against, not just the major. While
  the major is zero the major alone cannot separate two incompatible surfaces, and saying nothing
  read as agreement. Both are refused now, and every sdk passes the revision.

## v0.18.0 (2026-12-14)

- The engine hears a clip and captions it from a model rather than from a host. A recogniser
  attaches as the two graphs it ships in, a frontend over the waveform and a head that answers
  class scores, both pinned by digest; a clip's own sound goes in at whatever rate the host has
  it, and each word comes back as its own span at the moment it was spoken. Only words whose
  moment falls inside a cut are drawn, so nothing is captioned over footage a reel does not show.

- A model that reads sound runs on the engine's own inference. Both convolutions took four
  dimensions and nothing else, so a one-dimensional window, which is how audio is written, was
  refused outright. One adapter widens such a window into the kernel that already exists and
  narrows the answer back, carrying the window's own stride and padding with it rather than
  leaving them to a length check that would quietly read a stride of five as one.

## v0.17.0 (2026-12-13)

- An automatic edit cuts like an edit rather than to a metronome. A clip's shots now stand as
  candidates in their own right, so one clip can be cut to at several moments and a host no longer
  splits clips by hand to put a cut on a shot boundary. A learned pass runs once per shot instead
  of once per clip, and reads more than a score: a subject box, a shot type, whether a face is in
  frame, and a small embedding. A template may lay its media out as given or build the reel, which
  opens on an establishing shot, holds the strongest back for the first section change, and climbs
  into it, penalising near-identical neighbours rather than barring them. Music carries every
  section change, a phrase length in bars where one is detectable, and how hard each bar is struck,
  and a template may offer a palette of transitions the planner chooses from on the pair of shots
  and the beat. A cut carries a rate at each end, so it can run into a beat and snap back; bounded
  exposure and white-balance stops that pull neighbouring shots together, so a reel from mixed
  light stops flickering; a gain on the clip's own sound, so speech is not lost under the track;
  and a smoothed path of source rectangles that follows a subject and never crops a face it was
  given. A host with its own tagger can fill the same richer read without attaching a model.

- Captions are placed by the engine rather than by each host. A recogniser's words go in against
  an item's own clock and come back as spans on the reel's clock, naming the cut that carries them
  and marked where a cut's end cut a sentence short. A floor and a declared language list decide
  what is drawn at all, a translator's confidence compounds with the recogniser's, and nothing
  below the floor is shown, because acting on a misheard sentence is worse than not hearing it.

- An edit can hear a clip itself. A recogniser attaches to the edit with the dictionary its
  classes name, a clip's own sound goes in at whatever rate the host has it, and the engine
  resamples, windows and decodes it into those same caption spans. The decoding is the one greedy
  CTC the engine already used to read text in a frame: the live caption path now calls it too,
  rather than carrying a second copy of the same loop. A translator attaches over that recogniser
  and writes each window in its own language, with its confidence compounded against what was
  heard, so a translated caption never reads as surer than the sentence under it.

- Every SDK lane was being skipped. The probe that asks whether a toolchain is present read an
  uninitialised exit code, which almost always read as absent, so the Swift, Kotlin and TypeScript
  checks silently attached to nothing on every machine and in the hosted suite. All three run now,
  and the Kotlin SDK had a compile error waiting behind that silence.

- A release no longer opens a pull request that nothing can check. When the release token could
  not open the pin request, the job token opened it instead, and a request raised by that token
  fires no workflow at all, so its required checks never reported and it could never merge. Three
  releases in a row left one of those behind and the pin had to be carried by hand each time. The
  fallback is gone: the release says loudly that the pin is sitting on a branch, which is a thing
  a person can fix, rather than leaving a request that looks ordinary and cannot move.

## v0.16.2 (2026-12-12)

- The Swift SDK compiles as a whole rather than in the one place that was checked. A status was
  spelled without the word the header uses, and two calls took an array's address inside a
  conditional, which Swift refuses; each had been there since before the macro that was fixed
  last, and the lane added with that fix read a single call and stopped. The lane now type-checks
  every source in the SDK against the header, which is what the gap always needed.

- The Swift SDK compiles again. It asks the engine for the ABI version it was built against, and
  that version was only a macro whose body is a shift and an or, which Swift's importer drops, so
  the call did not resolve and the package would not build at all. The header now carries the
  same value as a constant the importer takes, with an assert holding the two together, and a
  lane reads the header the way Swift does so the next macro cannot break it quietly.

- An automatic edit says which template it was cut with. Letting the engine choose the template
  left no way to know what it chose, so a caller could only infer it by planning again against
  each template and comparing the cuts, which is a guess rather than a reading and is wrong the
  moment two templates agree. The plan now carries the index into the row the template op already
  walks, so the choice is read back through the same call that draws the row.

- Publishing the Kotlin artifact no longer resolves a lint plugin. It could not read the sources
  beside the kotlin plugin the Android plugin registers, so it only ever checked the build
  scripts, and resolving it is a configuration step: when the plugin portal would not serve the
  pinned version, a release's publish to Maven Central failed on a linter it was not running.
  The sources are still read by the pinned command-line ktlint, by digest.

## v0.16.0 (2026-12-11)

- The server library ships as a release build with its debug tables left out, the way every
  other library that leaves the checkout already did. It was being built in debug and stripped
  afterwards, which is where most of its size came from, and the strip could not work at all on
  the staged archive: its members are named by the paths they were compiled at, and rebuilding
  an archive member by member needs those paths to exist. The archive a consumer downloads is
  now a little over a quarter of what it was.
- The frame path takes single-channel sensors: a thermal or near-infrared camera, or one band of
  a multispectral stack, at 8 or 16 bits in either byte order. The band is measured before it is
  painted, so a scene occupying 600 counts of 65536 reads back its own extremes, its mean and
  where the hottest and coldest points are, rather than arriving as a black picture. A palette
  turns it into something a person can read; a declared span holds one scale across frames so
  two of them are comparable.
- A single-channel reading carries kelvin only where the caller declares the sensor's kelvin per
  count, and says which of the two it is answering. A temperature derived from counts alone
  would read as a measured one, and the same rule the content work follows applies here: the
  engine reports what it measured and names what measured it.
- A place can be watched over time. One frame stores as the reference for a site, as bytes the
  host keeps, and a later frame of the same place reads against it: how much changed, which part
  changed most, and how long since the reference was taken. The comparison spans sessions and
  devices rather than the two consecutive frames a temporal reading sees, which is what a
  shoreline, a structure or a field actually needs.
- A site comparison refuses more than it answers, by design. A frame taken outside the declared
  radius, outside the declared bearing tolerance, or of plainly another view reports which of
  those it was and leaves the readings unset. Two pictures of the same coordinates facing
  different ways are a different view, not a change, and reporting a difference there would be
  an invention.

- The engine has a head of its own, fitted over permissively licensed data for the categories no
  published checkpoint covers, published and pinned by url and digest. A fifth of the set was
  held back and never trained on, and that is what made the result honest: the loss fell cleanly
  the whole way and said nothing about which categories worked, while four of the twelve found
  nothing at all on pictures they had never seen. The binding maps the eight that found
  something and leaves those four unmapped, because a category that never fires is worse than
  one declared absent: a consumer reads a covered category as one the engine can see.
- The positives floor turned out to be the wrong instrument and is no longer the test. It was
  set at a hundred; all four failures were above it, and a category with a thousand positives
  still reached only a third. Count does not predict whether a category learns, so the
  held-back measurement decides what gets mapped.
- The prompted rail has weights. The image side of an MIT-licensed image-text model is published
  and pinned alongside the sentence table built from the engine's own declaration, so the
  categories no permissively licensed classifier covers are answered rather than left out, and a
  device runs the tower and a dot product while shipping no tokenizer. The table records the row
  count of the set it was built from and the engine refuses one built from a different set.
  Every prompted reading is raw.
- The step that prints the declared prompt set is wired into the build, which is how the table
  and the engine are held to the same sentences rather than one drifting from the other.
- One capability is calibrated, which is the first time anything in this engine has been.
  Fire was scored over a thousand annotated pictures carrying 71 fire positives: at the
  threshold the row records it finds nineteen of every twenty fires and calls one picture in
  eighteen a fire that is not, and the whole curve is in docs/VALIDATION.md so a consumer picks
  the threshold its own use can afford rather than inheriting ours. The row carries the corpus
  digest, so the claim names the data it rests on, and it says what it measured rather than
  what it proves: 71 positives is above the floor and still a small number, so the interval
  around every rate is wide.
- The same measurement found a dead output. The fire net's third output, the one its config
  names for smoke, reads four ten-thousandths on smoke positives while its fire output reads
  more than half on those same pictures: it reports smoke as fire and never uses that output.
  Nothing maps it now, because a mapping there would declare a category that can never fire
  while real smoke arrived under a different one.
- Text findings now include an identity document and a card number, both found by patterns that
  cannot be stumbled into. A card number is read off the checksum every payment card prints on
  itself, so sixteen digits is a coincidence and sixteen digits satisfying that checksum is not;
  a travel document is read off its machine-readable band, a long run of capitals padded with
  angle brackets that looks like nothing else anybody writes. The word list for a document needs
  two of its words together, because one is ordinary prose and a sentence can mention a date of
  birth without being a passport. These report through the same text rail with no camera and no
  model, and like every other pattern they are raw.
- The classifiers the engine recommends are published as release assets of this repository,
  converted to ONNX from their permissively licensed weights, and pinned by url and digest so a
  build fails if the bytes at that url ever change. Explicit imagery, fire and smoke, synthetic
  and manipulated imagery, and self-harm imagery each have weights behind the binding the engine
  was already handing out, and each label order was read from the model's own config rather than
  inferred from its name. Nothing about any of them is calibrated: every reading is raw until a
  corpus measures it.
- The engine no longer recommends a binding for graphic violence, and the reason is a
  measurement rather than a preference. The candidate net names its outputs LABEL_0 and LABEL_1,
  nothing anywhere says which is which, and its own example reads those same names back, so a
  mapping would have rested on a guess that reports the opposite of the truth when wrong and
  never says so. Scored over a thousand annotated pictures it answered about two thirds on one
  output whatever it was shown, and that output was slightly higher on weapon-bearing scenes,
  which is the wrong sign for the mapping its name suggests. The category stays reachable for a
  host's own weights; what the engine will not do is recommend a binding it cannot justify.
- The training-set recipe fetches from the dataset's own mirror. The annotation index points at
  photo-sharing links and most of those have rotted: a validation pass got 89 images of 1001,
  and the mirror answers for all of them under the same licence. The attribution still records
  the photographer and the original link, because the licence is theirs rather than the host's.
- Change is reported with the region it happened in, not only as a whole-frame number, because
  a consumer inspecting a structure or a shoreline needs to know which part moved. The tiles
  come off the grid the exposure reading already produces, so localising costs nothing the
  frame was not paying. Most of the frame moving is the camera and reports no region, since
  pointing at a region when everything moved points at nothing, and a new report says how many
  tiles moved out of the total so a host can tell the two apart. The reported score saturates
  at the point the whole-frame one does, so ordering compares the unsaturated difference: once
  two tiles both saturate, the score can no longer say which moved more.
- A translated transcript carries two guesses and they compound, so the confidence acted on is
  their product. Two nine-tenths steps make an eight-tenths sentence, which a floor of nine
  tenths turns away, and that is the point: a translated sentence has been through two chances
  to be wrong and reporting either half alone is the dishonesty the calibration field exists to
  prevent. The engine does the multiplication so a host reads the product rather than
  multiplying it itself and perhaps not. The language that matters is the one translated into,
  so a deployment measured against English reads an English translation of speech it would
  refuse in the original, which is the correct way round.
- The agent rail reaches the content work rather than only naming its categories. An agent can
  fold a text, read what a pattern says about one with no camera involved, read what the open
  run holds, and ask whether a reading may call itself calibrated. That last one matters most:
  an agent is the consumer most likely to treat a number as a probability, so every finding it
  reads says raw and the calibration answer says plainly that no measurement exists. Declaring
  the taxonomy while withholding the capability behind it was the deferral shape the closing
  sweep is for, and the proof drives each new tool rather than trusting that it answers.
- Nothing may call itself calibrated without a measurement, and that is now enforced rather
  than documented. The engine carries the list of measurements and holds every claim to it; the
  list is empty, because no corpus has been run, so every reading this engine produces is raw
  and says so. A binding that labels its own guess a probability is refused at attach, which
  means a host cannot make that claim even by accident, and a new op answers what measurement a
  claim rests on and answers that none exists for every category today. A row is a category, a
  language, the digest of the corpus, the threshold, and both halves of the result: positives
  found and negatives called positive, because one of those alone can be made to look like
  anything.
- A transcript is read as what it is, a guess with a number on it. A host declares the
  confidence a recogniser must clear and the languages the deployment has measured itself
  against; below the floor nothing is read at all, because acting on a misheard sentence is
  worse than not hearing it, and a floor of exactly one admits only a recogniser claiming
  certainty. What is read carries the confidence folded into its score, so the same wording
  heard at nine tenths is a weaker finding than the same words typed, because one of them might
  not have been said. Speech in an undeclared language is refused visibly, recording that the
  recording carried speech this engine is not measured for rather than returning an empty
  result that reads exactly like silence, and a refusal answers differently from success so a
  caller never mistakes one for the other.
- A clip classifier can be attached, because a still frame cannot carry an activity: a person
  mid-fall and a person mid-jump are the same picture. It reads a run of frames rather than one
  and reports onto the same categories, with the sound-event binding shape since a video net
  publishes its classes the same scattered way. One cheap signal applies and one does not: a
  frame nobody can read is still not worth an inference, but a scene holding still is no reason
  to skip, since an activity is what changes over time and skipping on stillness would be
  skipping on the signal. A new report says how much of the clip has arrived, because a clip
  classifier says nothing until its window fills and waiting should not look like reading
  nothing.
- A sound-event net can be attached to a run, and its binding has a different shape from the
  visual one for a reason: such a net publishes hundreds of classes and a host wants a handful
  scattered across them, so a mapping names an output index per category rather than a
  contiguous run, and a net narrower than the widest index a binding reads is refused before a
  window is fed. Sound arrives on its own clock, so a window is submitted rather than taken
  from the camera path. Where a net needs a softmax it is taken over the whole output vector
  and not the mapped subset, because a distribution over part of a net's classes is not one.
- The categories no permissively licensed classifier covers are answered by a question instead
  of being left out. An image-text model scores a picture against sentences declared in the
  repository, one set saying a category is present and one saying it is not, and the score is
  the closest present sentence less the closest absent one. The sentences are embedded once at
  export, so a device runs the image tower and a dot product and ships no tokenizer at all. A
  table built from a different prompt set is refused rather than scored against the wrong
  sentences, because a category answered by a question nobody asked is not a reading. Every
  prompted score is raw and stays raw until a corpus measures it, and the prompted categories
  are named through the ABI so a consumer does not have to know which came from a question.
- Text reaches a run with no camera. It is normalised first, because obfuscated text is how a
  filter is walked past: zero-width characters dropped, digits and symbols standing in for
  letters restored, runs collapsed, so FR33 M0N3Y and free money arrive as one sentence, and the
  same folding is available on its own for a host feeding its own classifier. Then the patterns
  run, and a pattern reports what it matched and nothing more: a scam read as a shape rather
  than a word, taking urgency and a way to pay and a reason to hurry together because no single
  list decides it; a way to reach a person; and something that looks like a secret, found by its
  shape because a long run mixing cases and digits is what a key looks like and a word never is.
  Every reading is raw, since a match is not a probability until a corpus says what it is.
- A run no longer pays for frames it cannot read. A net asked about a frame nobody can see
  answers noise, and a net asked again about a scene that has not changed answers what it
  already answered, so the cheap signals run first and decide whether the expensive one runs at
  all. Scene change is the cheapest of them, measured from the same grid the exposure reading
  comes from and reported so a consumer can localise an event to the moment it began rather
  than to the frame a classifier happened to answer on. `goss_session_safety_skipped` reports
  what was saved, split by reason, because a saving a host cannot read is one it has to trust.
- An open run says whether the picture is worth reading at all, and it needs no model to do it.
  Exposure, clipping, focus and how much the picture varies are arithmetic over the frame the
  run already has, so a frame too dark, too blown, too soft or too flat to be content is
  reported as unusable rather than handed to a classifier that would report noise with the same
  confidence it reports a finding. The score is the worst reason rather than the sum, because a
  frame ruined one way is not ruined twice over.
- The engine hands out the binding for each classifier it recommends, not only the explicit one:
  fire and smoke, graphic violence, synthetic and manipulated imagery, and self-harm imagery,
  each being the preparation and label mapping that model's own config declares. A host walks
  them by count rather than pinning a number that later changes under it, and the weights stay
  the host's to fetch and licence, which is what makes a recommendation not a dependency.
- A release publishes the SHA-256 of every asset beside them, so a consumer that pins an
  artefact by digest rather than by tag reads the digest from the release instead of computing
  it from whatever it happened to download.
- Text and sound can be matched against references a host holds, the same way a picture can.
  A text is hashed so that changing a few words moves a few bits rather than all of them, which
  finds a copy and a lightly edited copy and does not find a paraphrase. A window of audio is
  hashed by the shape of its spectrum rather than its volume, so a re-encode still matches; one
  window is not a match, so a track is enrolled as a run of them. A text with almost no words
  in it and a window of silence are refused rather than hashed, for the same reason a blank
  picture is: a hash that everything matches is worse than no hash at all.
- A region can be removed from a picture at the engine, so a host that has to hide something
  hides it once instead of every host writing the same blur. A fill destroys the content, a
  pixelate keeps the shape of what was there, and a blur keeps its colour and motion, none of
  them reversible from the result; the strength scales to the region so one number reads the
  same on a thumbnail and on a frame, and every pixel outside a region is left bit-identical.
  A region nobody can read hides nothing, which is deliberately the opposite of what an unset
  region means on an observation: there it is the whole picture, because a classifier that read
  all of it said something about all of it, and carrying that default here would black out a
  frame because a number arrived broken. What should be hidden is still the consumer's.
- The server library's static archive carries every vendored archive's objects, so a host with
  no loader set up links one file. It held only the engine's own objects before, which left a
  fully static consumer with inference and physics symbols nothing could resolve and no way to
  find the archives behind them. A library's sub-archives are folded too, one per instruction
  set in the inference kernels, because collecting one level deep leaves a linker short of
  exactly the kernels a device would pick. A gate links a consumer against the staged archive
  and runs it, since a count of members cannot say whether a linker would be satisfied.
- The taxonomy names drawn sexual content apart from photographic, appended at a free number
  rather than renumbering, because a consumer reading a drawing as a photograph acts wrongly on
  both. And the engine now hands out the binding for the explicit-imagery classifier it
  recommends, `goss_safety_explicit_binding`: the input preparation and the category each of the
  net's labels means, with the two non-sexual labels declared absences so a neutral reading ends
  a run instead of claiming nothing is there. The weights stay the host's to fetch and licence,
  which is the point of a recommendation that is not a dependency.
- Content can be matched against references a host already holds. A reference is a number the
  host chose and a picture's hash, and the engine learns nothing about what the number names.
  The hash is the low-frequency block of a cosine transform over a sampled luma grid with the
  brightness term held out, so it survives rescaling, recompression and a change in exposure,
  and it finds a re-upload rather than a redraw. A picture with almost no structure is refused
  rather than hashed, because every blank frame hashes alike and matching one against another
  would call two walls the same work. A hit is reported as a resemblance with how close it is
  and aggregates like any other reading, so one frame is a flicker. `goss_safety_hash_picture`
  is the same function the engine matches with, so a host enrols its library with it instead of
  reimplementing one that drifts. What a resemblance means for a right to publish is the
  consumer's: the engine never says that one picture is a copy of another.
- A session that wants only content analysis no longer has to turn on a tracker it does not
  need. An open run is a reader of frames like any worker, so submitting one is accepted on its
  own; with nothing reading, a frame is still declined rather than silently dropped.
- A visual classifier can be attached to a content-analysis run. The host supplies the weights
  and declares what they say: the input size and normalisation, the tensor and index the scores
  start at, whether the outputs are probabilities, independent logits or one distribution, and
  the category each output reports. The engine feeds the camera to it and turns its answers into
  observations that aggregate like any other. An output mapped to no category is declared an
  absence and reported as no finding, which is how a neutral class ends a run instead of becoming
  a claim. A binding naming an input nobody can prepare, an output nobody can read, or a category
  the build does not know is refused whole, since a model reporting less than was asked for is
  worse than one that will not load. Attaching needs both the classify and load_model
  permissions, and `goss_session_safety_model_digest` reads the whole SHA-256 of what is running.
- Content analysis, the rail every classifier will report through. A category taxonomy that is
  data rather than an enum, numbered append-only so a stored observation outlives the build
  that wrote it, and declaring for each whether it says what the content holds or how it is
  framed. An observation carries a score, a region, a span, how much the score means, and the
  digest of what produced it; one naming a category the build does not know is dropped rather
  than guessed at. A run turns readings into presence, so one frame is a flicker and a run of
  them is an event, an absence ends it, and a second model feeding a category leaves it naming neither.
  `goss_session_safety_begin` through `goss_session_safety_end`, the taxonomy readable through
  `goss_safety_category_at`, a `classify` verb that gates the whole of it, and
  `read_safety_taxonomy` on the agent rail. Nothing here decides what anything means.
- The server library builds against musl, so a service on an alpine image links it directly
  instead of running a glibc process beside itself. Three things were in the way: flatbuffers
  decided it could call the locale-aware string conversions from a feature macro musl defines
  without providing them, and the vendored physics, script, image and inference libraries only
  compiled position-independent objects for Android, so nothing could reach a shared object on
  any other ELF target. Each release now attaches the musl slice stripped beside the glibc one.
- Age assurance decides on evidence it can name. A threshold is answered as a probability
  integrated from a banded model's own distribution against a confidence, where before only a
  single estimate and a margin were available; a host can require the passive model's readings,
  a minimum number of them and of age readings, and a budget for the whole run; the result says
  whether it is final, so no decision rests on a progress report; a face that jumps is a
  different face and ends the run; half the passive readings calling it a spoof is a refusal;
  attaching a model mid-run forgets what the previous one read; and each model is identified by
  SHA-256 rather than a checksum, the whole digest readable through a new op.
- Every struct that crosses the ABI reports the size this build gives it
  (`goss_abi_struct_count`, `goss_abi_struct_bytes`, `goss_abi_struct_name`), so a wrapper and a
  native library from different versions disagree at a call rather than past the end of a
  buffer. The Swift, Kotlin and TypeScript SDKs check their own allocations against it.
- The inference planes are wiped before they are freed: a model's input tensor is a face a host
  handed over, and a freed page is readable until something writes it again.
- The gate lane's budget is the cold build's rather than the warm one's. A job that times out
  never reaches its cache save, so one run too slow to finish left every run after it just as
  cold, and a compiler-mode change to the inference kernels was enough to start that.
- The Kotlin SDK's Gradle check runs the same ktlint the hosted lane runs standalone. The two
  took different versions, so a local check passed while the lane refused the same file.
- The clothing proof feeds the segmenter at a camera's pace instead of as fast as it can. A
  feeder spinning flat out takes the cores the inference needs, so the proof passed alone and
  timed out after a full suite had loaded the machine; paced, it now finishes sooner than it
  did before, and a failure says whether the mask never landed or the tint never drew.
- A release's Apple job reads the build cache rather than writing it. Saving a mac's vendor
  tree and compiler cache back ran past the job's whole budget after the artifacts were
  already built, so a release could finish every step and still carry no Apple asset.
- The engine builds on the development compiler the shadow lane tracks: the bit-packed
  structs are ordinary structs with their bit order written down as the contract it always was,
  a directory walk closes through one compatibility shim rather than a spelling that moved, and
  a shift beside an or is parenthesised.
- The public documents describe the engine as it stands: the readme names automatic editing,
  pets, the server library and what the agent rail can do, each SDK guide gains an automatic
  editing and an age assurance section, the lens format names source sprites and blue-first
  models, and the roadmap carries the rows that had landed without one.
- The server C SDK. `zig build c-tracking` stages `libgosslens` on the real tracking tier with
  the inference runtime folded into the shared object, so a cgo or C service tracks faces and
  runs age assurance headless off the frames a client sends it. Each release attaches it built
  for linux x86_64 and macOS arm64, beside the android, Apple and web assets.
- Age assurance. A session runs a check over its tracked face: a quality gate (one face,
  large, sharp, lit, facing the camera), liveness challenges the person answers with a blink,
  a turn, a smile or a nod, each judged from where the head rested, a still-picture rule that
  fails a replayed photo, an age estimate through a model read as years or as the expectation
  over age bands, and pass, inconclusive or fail per age threshold with the model's stated
  error as the margin. A passive liveness model can be attached beside it. The engine pins an
  Apache-2.0 age model and hands out its binding; a host attaches its own in the same slot.
  Nothing about the face is kept past the run. `goss_session_assurance_begin` through
  `goss_session_assurance_end`, `goss_assurance_age_binding` and
  `goss_assurance_liveness_binding`, on every SDK, with `begin_assurance`, `read_assurance`
  and `end_assurance` on the agent rail. The engine pins an Apache-2.0 anti-spoof net for the
  passive slot beside the age model; a binding carries the crop its net was trained on.
- The inference rail reads a region of the frame as well as its whole square, so a model
  trained on a face crop sees the crop; `ml.infer` takes `input_bgr` for a model that reads
  blue first; and the ONNX engine gains `LRN` and `Dropout`, which the pinned age model needs.
- Automatic editing, the whole decision layer under a one-tap montage. The engine reads a
  track's musical grid off its own audio (tempo by autocorrelation under a log-normal prior,
  beat phase by comb alignment, bar lines, passage changes), splits a clip into shots and
  scores each for sharpness, exposure and motion, measures a still's quality and where the eye
  goes, and reduces both a picture and a track to four axes that mean the same thing in either
  sense, so a song can be chosen for a set of photos. An edit template is data with its own
  published format and its own fails-closed parser
  ([EDIT-TEMPLATE-FORMAT.md](docs/EDIT-TEMPLATE-FORMAT.md)): it names the cut cadence, the
  transitions, how a still moves, where in the track to start, and the music it suits. The
  planner turns media plus a grid plus a template into an ordered cut list with every boundary
  on a beat, and it is a pure function of its inputs, so a host offers a row of templates and
  switches between them with no further measurement. Reached through `goss_engine_autocut_*`
  with `goss_engine_analyze_sound`, `goss_engine_measure_photo` and the template registry, on
  every SDK. A track is offered either as samples or as the small descriptor an ingest pass
  produced, so a catalogue is ranked on device with no audio in hand. What a model knows
  better, it supplies: the focus point, the quality score and the feel are inputs a host
  overrides, which is where a subject tracker or a learned aesthetic goes.
  `goss_engine_autocut_attach_model` lets the engine run that model for you, on
  every still and on each clip's sharpest frame, writing only the measurements
  the binding names; a host that would rather run its own inference, in any
  runtime, keeps handing the same numbers in by hand.
- The agent rail acts as well as perceives: `gosslens-mcp` gains tools to run a lens, write
  the host info a parameter reads, turn a tracker on, and cut a set of pictures to a track,
  from opening the edit through reading the cuts back, with a composed track when a cut has
  no music. Each acting tool is gated by the session's scope before the engine moves; planning
  an edit is pure compute over media already opened, so it adds no verb. A WAVE reader (`core/media/wav.zig`) decodes the files
  the engine writes and the ones a host hands it.
- The engine draws its own edit. A `sprite.2d` node takes a `source`, a host-submitted named
  source it draws instead of a bundled image, and a `crop` with four parameter bindings, the
  sub-rectangle of the image it reads through, so a photo is pushed in on or panned across
  without moving the quad. `goss_engine_autocut_to_lens` writes a plan as a lens built on
  those: one source sprite per cut, ramped by triggers on the lens's own `reel` timer, which
  the lens resets on start. A host defines and feeds the sources, activates the lens, and
  records through the capture path as it always has; proven by a reel that opens on its
  first cut's picture and shows the second once the timer passes that cut.
- Fixed: a host-submitted source composited by the engine was drawn upside down and
  mirrored, and a source segmenter's matte was misaligned with it, because the source upload
  half-turned the rows and nothing on the compositor's path turned them back. Sources now
  land the way they were handed over, proven by a two-colour source whose quarters sit where
  the camera's do.
- A composite chain that cannot draw falls back to the plain picture, and now says why once
  per session in the engine log instead of silently.

- The pet tracker gains a face stage: `goss_session_enable_pet_face` attaches the dog and cat
  face landmark models (shipped under a recorded license exception, see
  third_party/MODEL-LICENSES.md), `goss_session_pet_face_result` reads the face points, the crop
  and the mouth opening, and `pet.expression` is fed from it. The clothing segmenter fills new
  `upper_body`, `lower_body` and `dress` mask channels through
  `goss_session_enable_clothing_segmentation`, on every SDK.

- A tracking benchmark lane: `zig build bench` runs the face, hand, pose, pet and object
  trackers over pinned, attributed subsets of public datasets and reports accuracy and latency
  per tracker against floors, so a regression in a model, a decode or a filter fails a lane
  instead of a feeling. Each tracker is scored on what it can be asked for: the largest person,
  face and two hands in a frame, and persons the detector's input can resolve; face and hand
  recall at selfie range carries the floor, while recall over every annotated size is reported
  beside it so the short-range detectors' reach stays visible. The conformance suite also renders a lens set through every frame size
  and aspect a camera hands over, every rotation and both mirror states, each cell repeatable.

- Object tracking is built in: the pinned object detector runs over the frame, its boxes are
  suppressed and handed persistent ids by overlap, and `goss_session_object_result` reads them
  on every SDK with a `GossObjectTracker` on the web module. A lens reacts through
  `object.present('dog')`, `object.count('cup')` and `object.count`.

- Anti-aliasing past FXAA: a `taa.pass` node settles a frame over time against its own
  clamped history, a lens's top-level `antialias` multisamples the chain's targets, and
  `goss_session_set_upscaler` resamples a frame smaller than the output with a Catmull-Rom
  filter and a contrast-adaptive sharpen. A lens light with `ibl` lights its models from the
  env.pass image: spherical-harmonic irradiance for the ambient and a roughness-blurred
  reflection of the environment.

- Pet tracking is built in: an object detector finds a cat or dog and an animal keypoint model
  reads its crop into a 17-point skeleton (eyes, nose, neck, tail root, three points per leg),
  through the same temporal filter and hold as every other stream. Both models are fetched and
  pinned like the rest. `goss_session_enable_pet_tracking`, `goss_session_pet_result` and
  `goss_session_pet_joint` on every SDK, a `GossPetTracker` on the web tracking module, a
  `"pet"` model anchor that rides the animal's head, and `pet.kind('dog')`, `pet.confidence`
  and `pet.head_tilt` beside `pet.present` in the trigger grammar.

- Every landmark stream runs through a temporal filter: a one-euro low-pass per coordinate on
  the face, hand and pose workers and on host-submitted faces, hands and bodies, a prediction
  ahead of the tracked frame, and a hold that carries a lost subject through a dropped frame with
  its presence decaying. `goss_session_set_tracking_filter` tunes it on every SDK, and a lens reads
  `face.confidence`, `hands.confidence`, `body.confidence` and `face.emotion('name')`.

- Audio is an input to the whole graph: eight spectrum bands as `audio.band('name')` and
  `audio.spectrum(i)`, a `meter.2d` node painting bars, a waveform or the level, and on the
  outgoing microphone automatic gain control (`audio.enhance` `agc`), scale-snapped pitch
  correction and harmonic/percussive separation (`voice.transform` `tune`, `scale`, `key`,
  `separate`).

- A lens gets scenes (`scenes`, `initial_scene`, `switch_scene`, `scene.active`), a draw order
  over its content nodes (`z_order`), live host data bound into parameters (`info_source`), a
  virtual joystick (`interaction.joystick` feeding `input.x` and `input.y`) and a `model.gltf`
  character `controller` with gravity and a jump event.

- Four more post passes: `fxaa.pass` anti-aliasing, `grain.pass` film grain, `flare.pass` lens
  flare and `volume.pass` smoke, fire and fog. A lens light with `shadow` set draws every lit model's
  depth into one shadow map before the chain, and every lit model is shaded by it.

- `shape.2d` draws vector paths (lines, quadratic and cubic curves, non-zero or even-odd, filled
  and stroked) through the engine's own anti-aliased rasterizer, and `text.2d` loads any TrueType
  font the bundle ships (`font`, `size`) through the engine's own reader.

- A lens imports other lenses as `components`, each under an id prefix with its parameters mapped
  onto the parent's, composed into one manifest when the bundle activates and validated the same
  way.

- Raw Bayer frames (`GOSS_PIXEL_BAYER_*`, four patterns at 8 or 16 bits) submit through
  `goss_session_submit_frame_rgba_copy` and demosaic in the image adapter; `lut.pass` reads a
  `.cube` table beside its stem.

- The `gosslens` command ([docs/CLI.md](docs/CLI.md)): new, inspect, validate, pack, keygen, sign,
  verify, preview and test, the headless authoring workflow, with a self test under `zig build ci`.

- The desktop harness builds its bgfx handles field by field, which the pinned toolchain requires.

- The kotlin demo app builds where it is not a developer's own machine. Android 17 numbers its
  platform with a minor version, so the package is android-37.0 and the name without it resolves
  to nothing; every machine that had not already installed the platform asked for the wrong one.

- The kotlin sources are read by a linter and answer it cleanly. The one wired up reached only the
  build scripts, because it waits for a plugin that cannot be applied beside the one the android
  plugin brings. Three files now carry the name of the class inside them, and the doc comments
  that had come adrift from the event, report and lens calls sit on them again.

- The gradle wrapper waits long enough to fetch its own distribution. Ten seconds and no retry for
  a 130 MB download turned any slow moment into a failed build; it is two minutes and three
  attempts now, which is what a developer on a hotel connection needs too.

## v0.14.0 (2026-11-05)

- The pinned toolchain is Zig 0.17.1. Building the engine, or anything that links it, needs that
  compiler: `tools/toolchain-sync` installs it, and the nix shell takes the same release binary
  by its published digest rather than whichever build nixpkgs happens to carry. 0.17.0 is
  skipped; its standard library could not compile a mutex for an apple embedded target.

- A vendored tree that arrives between two builds is picked up. The build system keeps the module
  graph it worked out last time, so every disk read that shapes that graph is declared to it; a
  `zig build vendor-sync` followed by a build used to reuse the graph that had no vendors and fail
  naming the vendor it had just fetched.

- The web build's segmentation mask upload compiles. Both exported functions that take a mask
  returned nothing where the C ABI promises a status, and the only target that compiles them is
  the emscripten one, whose build had quietly switched itself off after failing to find node.
  A caller that uploads a mask with no renderer up is now told so rather than reaching a trap.

- A selection that asks for the detections section is answered. The section mask had no case for
  it since the section landed, so a caller that selected detections was told it had not.

## v0.13.0 (2026-09-13)

The engine reaches an agent rail: a camera, a clip or a screen in, one versioned record of what is
in it out, and whatever an agent draws composited back, over a frozen C ABI that every SDK and an
MCP server all speak. Everything below is new since the last release.

- The engine is real-time visual plumbing for agents, and the documents say so: one versioned
  record of everything it sees, the same record as JSON, a bounded event stream, budgeted frame
  egress, and annotations an agent draws back into the frame.

- An MCP server ships in the repository: one static binary speaking JSON-RPC on stdio over the
  same C ABI every SDK uses, so the session is tools a model can call with no runtime to install.
  The tools all answer from the engine, including opening a shared screen, turning a point in the
  frame into a point on the desktop, and the spatial questions: where the floor is, whether a cup
  fits on a surface, how far apart two points are with the error bar, a path across scanned
  geometry, and two devices agreeing on one room; the engine and its session come up on the first
  call that needs one, and a tool whose precondition is missing names that one precondition.

- Media is a contract the core owns. A clip is a source the graph cannot tell from a camera, with
  seek, presentation timestamps and audio; the portable codecs are pinned with their licences; and
  colour metadata drives the conversion, from the matrix coefficients rather than the primaries.

- Recording pauses and resumes without leaving a gap, and an interruption the host declares is
  accounted for rather than counted as drift.

- The ONNX engine runs modern vision: around ninety operators added, including attention's einsum,
  the reductions, the gather and scatter families, the detector's TopK and non-max suppression, the
  int8 path with per-channel scales, and If, Loop and Scan under a hard depth and iteration bound.
  Published models are held to it, fetched by digest and never committed. Those inside a lens
  bundle's asset cap run a frame through the graph, a classifier and a detector and a depth net
  among them; those past it are held to loading, planning and naming no operator this build
  lacks.

- Inference allocates nothing after load. Constants fold, dead nodes go, batch normalization folds
  into the convolution before it, and one measuring run at load sizes the single buffer every later
  frame reuses.

- `goss_ml_op_support` names exactly which operators a model needs and this build lacks, so a
  failure is a precise list rather than the word unsupported.

- What the frame says is a first-class result: a detector and a recogniser on the engine's own
  model rail, oriented quadrilaterals, per-character confidence, reading order, and a track id
  that survives a frame. A region whose pixels have not changed keeps its reading.

- What is in frame reaches an agent. A detector's own output tensors are read as
  detections through a `detect` block on the ml node: labelled boxes in the normalized
  frame, in the record and on the event ring as one arrives, leaves or changes what it
  is. The input range is part of that contract: an export wanting zero to two hundred and
  fifty five, fed zero to one, runs and finds nothing, which reads as a model that works,
  so `input_range` takes `byte` beside `unit` and `symmetric`.

- Every event kind the header declares now reaches a host. A subscription to a plane
  arriving, a hand appearing, the device warming, a trigger firing or a frame dropping
  used to wait for something the engine never sent, and a gate refuses a kind nothing
  emits.

- The model rail's frame allocator is constant time. Its free list scanned every block on every
  allocation and rescanned the whole array on every free, so one trip through a detector's
  five-thousand-node post-processing loop paid for all the allocations before it. Blocks are
  linked in address order now, free ones threaded onto a list per size class, and each allocation
  carries its own block index: 27 per cent faster on a quarter less memory for the same inference.
  A frame that outgrows its plan spills into the arena and sizes the plan for the next one, rather
  than being thrown away and run again.

- A model rail says what it costs. `goss_session_read_report` carries the bytes every model reuses
  each frame and how often one had to grow, summed over the session and snapshotted where the
  outputs are, so a host can tell a plan that has settled from a number that happens to be true
  this frame. One growth is the design; two is a rail that is not settling.

- The ABI version moves on a struct change, not only on a new op. `GOSS_ABI_MINOR` derives from
  the op list and every field of every struct that crosses the boundary, and the update is refused
  if the surface moved while the version stood still. A caller that sizes a struct by the version
  it built against can no longer be handed a wider one.

- Screens are a source on every host the engine runs on. A display or a window arrives through
  ScreenCaptureKit, MediaProjection, `getDisplayMedia`, Xlib, the Wayland portal with its PipeWire
  stream, or GDI, each carrying the scale factor and desktop origin that put a coordinate an agent
  sent back onto a real pixel. The desktop libraries load at run time, so a build needs no X
  headers, no PipeWire headers and no Windows SDK, and a host missing one answers zero surfaces,
  which is the same answer as permission not granted.

- The memory plane remembers and finds again: a navigable index over embeddings with the exact
  search beside it as the oracle its recall is measured against, a bounded event log, keyframe
  selection that measures novelty against what is already remembered, and a versioned file that
  answers the same queries after a round trip.

- The memory seals under a host key: an index of embeddings is a record of what a camera saw, so a
  file lifted off the device is bytes rather than a diary, and a wrong key, a changed byte or a
  relabelled file each fail rather than producing plausible plaintext.

- Two devices agree on a point by exchanging landmark ids and positions in each sender's own frame,
  never a pose, because a pose is meaningless in another origin. The alignment reports the fit it
  achieved and refuses fewer than three matches.

- `goss_perception_select_all` answers which snapshot sections this build writes. Every SDK had been
  defaulting to a mask typed by hand, which excluded the embedding section from the day it landed.

- Two devices in one room agree on where a point is by exchanging landmarks and never
  a pose, and the transform between their origins is the full rigid one: the rotation
  comes from the cross-covariance of the matched sets, so devices facing different ways
  agree and a pose arrives turned as well as moved, with the fit it achieved attached.

- A walkable route across the submitted world mesh, so an agent walks content over real
  scanned ground rather than through it. Refused when no mesh is submitted or no route exists,
  because a caller can act on "not here" and cannot act on an empty list.

- Spatial state is reachable: the spatial ops answer over the planes and anchors a host already submits,
  so an agent asks which surface is the floor, where a footprint fits and how much of that surface
  it leaves, what a distance is with the uncertainty its inputs carried, and what the transform
  between two devices' origins is. Anchors survive a session with their purpose and label, and
  never with a confidence nothing has re-earned.

- Scope is a boundary rather than advice. A verb per class of action covers the acting surface, each checked at
  every op it gates and each one nameable, so a refusal reads as a sentence instead of a bitmask. A
  verb out of scope answers `out_of_scope`, which a host can grant, never `unsupported`, which it
  cannot. A session's scope only ever narrows: anything running inside it can ask, so widening means
  a new session. A read out of scope is still dropped from the record rather than failing the call.

- The model rail no longer needs vendored C++ to answer. A build without the TFLite tree runs every
  ONNX model through the pure-Zig engine and only degrades a `.tflite` node, on the host, on Android
  and on iOS, which is what the web build already did.

- A PNG decodes through the engine, for a caller holding an encoded image and no decoder of its own.

- The perception format is written down (`docs/PERCEPTION-FORMAT.md`) so a consumer implements
  against it without reading the engine, and a baseline gate holds the layout still.

- A tensor holding nothing flows through every operator instead of overrunning it. A zero extent
  was read as one in ninety-six places, so a detector that selected nothing read off the end of an
  empty buffer, and a graph with control flow lost the values its body captured: the optimizer saw
  them as unused and deleted them. Both are gone, and every node now checks the tensors it wrote
  whichever path it took.

- A module the build swaps per target now answers every name the tree asks of the real one, held
  there by a gate rather than by a compile on the one target that happened to be built.

- A changelog, covering every release from the first, and the release notes are the section it
  cuts, so a reader of the release and a reader of `main` see the same words. The gate refuses a
  change that reaches a user without a line under Unreleased.

- `goss_session_submit_location` keeps the stamp it is given. It took one and discarded it, so a
  fix arriving out of order replaced a newer one and the accuracy gate judged a position it could
  not date. An older fix is accepted now and leaves the newer one standing.

## v0.12.0-alpha.3 (2026-09-09)

- A named source takes a page-made texture, so the web ingress is zero-copy like the others.
- The web microphone input takes the page's own stream rather than opening a second one.

## v0.12.0-alpha.2 (2026-09-09)

- A shipped slice is ReleaseFast unless a mode is named.
- A pre-release publishes as one.

## v0.12.0-alpha.1 (2026-09-09)

- A shipped library carries no debug tables.
- The Swift package serves a checkout and a release alike, as framework slices with their link
  needs, so two binary frameworks no longer collide over one include folder.
- The C each adapter sees is a build step rather than an `@cImport`.
- `build.zig` reads whichever Zig it runs under.
- Serious thermal pressure leaves a cheap frame alone.
- The chain report reaches every SDK.

## v0.11.1 (2026-09-02)

- A whole-codebase leak and hostile-input audit, and every finding closed.

## v0.11.0 (2026-09-02)

- The host-facing ML rail: a host stages a model in memory and reads tensors back, rather than
  every model arriving inside a lens bundle.
- The Swift XCFramework publishes from the root manifest.

## v0.10.1 (2026-09-02)

- Beauty fails closed without a live GL context instead of drawing nothing and saying nothing.
- The pre-push hook runs the required gates, so a push cannot outrun them.

## v0.10.0 (2026-09-01)

- Conformance closure: the CI lanes, media and SDK completeness, and the doc-truth pass that
  makes every claim in the documents something the harness checks.

## v0.9.0 (2026-09-01)

- Connected AR, recognition, media, the world mesh, and the SDK release pipeline.
- Microphone echo cancellation in the audio suite.

## v0.8.0 (2026-08-30)

- Every audited engine deferral closed.

## v0.7.1 (2026-08-30)

- Guided-capture reconstruction draws live through `splat.cloud`.

## v0.7.0 (2026-08-30)

- Gaussian-splat and 3D-photo capture, render and depth.

## v0.6.0 (2026-08-30)

- The ML runtime and on-device generative passes.
- Avatars, and neural enhancement.
- A Windows host builds and gates on a Windows checkout.

## v0.5.0 (2026-08-28)

- Scripting and interactivity, and the rest of the appearance set.

## v0.4.0 (2026-08-26)

- Segmentation mattes, makeup and reshape.
- Simulation depth and the last post-processing primitives.
- The public documents grounded and corrected against the code.

## v0.3.0 (2026-08-23)

- Rendering and material depth.
- Body tracking breadth, and depth occlusion.

## v0.2.0 (2026-08-23)

- Multi-person bodies: a submit path, body-anchored models that fan out across every tracked
  body, and a skeleton anchor that tiles a rig over one.
- Analytic two-bone inverse kinematics.
- Jump, wave and dance as trigger signals.

## v0.1.0 (2026-08-20)

- The repository itself: the pinned toolchain, the source-tracked gate and the CI lanes.
- Core math, the frame graph, and the C ABI with the diff gate that freezes it.
