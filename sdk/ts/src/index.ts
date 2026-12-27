// The web SDK over gosslens_web, the real bgfx-backed engine every
// other SDK already runs (Swift/Kotlin call the exact same frozen ABI
// through their own thin platform glue). This SDK owns only what the
// browser forces on it - camera capture through getUserMedia, decoding
// PNGs the core has no decoder for, driving the render loop - and hands
// everything else (the frame graph, all six beauty effects, mirror and
// rotation) straight to the engine.

export const GOSS_OK = 0;
/// The session's scope does not carry the verb an op needs. A host can grant this
/// one; GOSS_UNSUPPORTED it cannot.
export const GOSS_OUT_OF_SCOPE = 9;
export const GOSS_NOT_FOUND = 10;

/// What a scope may carry. Reading is covered by the snapshot sections; these are
/// the things that change something or reach a resource.
export const enum GossVerb {
  Annotate = 0,
  Egress = 1,
  Record = 2,
  Remember = 3,
  SearchMemory = 4,
  OpenClip = 5,
  CaptureScreen = 6,
  SubmitFrame = 7,
  SubmitWorld = 8,
  SubmitAudio = 9,
  AudioOut = 10,
  SealMemory = 11,
  ActivateLens = 12,
  LoadModel = 13,
  EnableTracking = 14,
  Retouch = 15,
}

/// The mask for a set of verbs, which is what setScope takes.
export function gossVerbMask(verbs: GossVerb[]): number {
  return verbs.reduce((mask, verb) => mask | (1 << verb), 0);
}
export const GOSS_AGAIN = 7;

/// What this build's media backend declares it encodes.
export interface GossMediaCapabilities {
  videoCodecs: number;
  audioCodecs: number;
  containers: number;
  maxWidth: number;
  maxHeight: number;
  maxBitDepth: number;
  hdr: boolean;
  zeroCopy: boolean;
}

/// What the engine will let this process capture. Scale is the field to carry
/// through: a point sent back without it lands at half its place on a retina
/// display.
export interface GossScreenSurface {
  id: number;
  kind: number;
  title: string;
  logicalWidth: number;
  logicalHeight: number;
  originX: number;
  originY: number;
  scale: number;
}

/// What the frame says at one place in it. The quadrilateral is in normalized
/// frame space and in reading order, so a coordinate sent back maps to a pixel.
export interface GossReading {
  text: string;
  quad: number[];
  confidence: number;
  origin: number;
  script: number;
  direction: number;
  trackId: number;
  line: number;
  paragraph: number;
}

/// One thing an agent draws back into the frame.
export interface GossAnnotation {
  id: number;
  kind: number;
  space?: number;
  rect?: [number, number, number, number];
  trackId?: number;
  colour?: [number, number, number, number];
  z?: number;
  opacity?: number;
  lifetimeKind?: number;
  lifetimeValue?: number;
  onLost?: number;
  value?: number;
}

/// What the brain sees and what it costs.
export interface GossEgressConfig {
  targetLongEdge?: number;
  format?: number;
  quality?: number;
  maxFps?: number;
  maxBytesPerSecond?: number;
  source?: number;
  trigger?: number;
  changeThreshold?: number;
  keyframeIntervalUs?: number;
}

/// Why a frame was or was not sent, so a gateway can explain itself.
export interface GossEgressDecision {
  send: boolean;
  reason: number;
  changeScore: number;
  sinceLastUs: number;
  sentTotal: number;
  heldTotal: number;
}

/// One thing that happened. What a and b mean is per kind.
export interface GossEvent {
  kind: number;
  sequence: number;
  timestampUs: number;
  a: number;
  b: number;
  value: number;
}

/// The event kinds, mirroring goss_event_kind.
export const enum GossEventKind {
  FaceAppeared = 1,
  FaceLost = 2,
  FaceCountChanged = 3,
  HandAppeared = 4,
  HandLost = 5,
  GestureRecognised = 6,
  BodyAppeared = 7,
  BodyLost = 8,
  ActionRecognised = 9,
  TrackingStateChanged = 10,
  AudioBeat = 22,
  LensActivated = 25,
  LensNodeDegraded = 26,
  LensNodeFailed = 27,
  DegradeLevelChanged = 30,
  PoolExhausted = 31,
  RecordingStarted = 32,
  RecordingPaused = 33,
  RecordingResumed = 34,
  RecordingStopped = 35,
  Interruption = 36,
}

/// What interrupted a recording, as the page saw it.
export const enum GossInterruption {
  Pause = 0,
  CameraLost = 1,
  AudioRoute = 2,
  Backgrounded = 3,
  Thermal = 4,
}

export const enum GossDegradeLevel {
  Full = 0,
  ReducedMlCadence = 1,
  SegmentationOff = 2,
  BeautySimplified = 3,
  Passthrough = 4,
}

export const enum GossBeautyEffect {
  Smooth = 0,
  Whiten = 1,
  ThinFace = 2,
  BigEye = 3,
  Lipstick = 4,
  Blush = 5,
}

/// Platform thermal pressure. No browser API surfaces device thermal
/// state, so web callers report nominal unless they know better.
export const enum GossThermal {
  Nominal = 0,
  Fair = 1,
  Serious = 2,
  Critical = 3,
}

/// Pixel layout of a submitted frame, mirroring the frozen C enum.
export const enum GossPixelFormat {
  Nv12 = 0,
  Nv21 = 1,
  I420 = 2,
  Bgra8 = 3,
  Rgba8 = 4,
  /** Raw Bayer mosaics, demosaiced on the CPU by submitFrameRgbaCopy. */
  BayerRggb8 = 5,
  BayerBggr8 = 6,
  BayerGrbg8 = 7,
  BayerGbrg8 = 8,
  BayerRggb16 = 9,
  BayerBggr16 = 10,
  BayerGrbg16 = 11,
  BayerGbrg16 = 12,
  /**
   * Single-channel frames: a thermal or near-infrared sensor, or one band of a
   * multispectral stack. Sixteen bits comes in both byte orders because
   * thermal sensors ship either.
   */
  Mono8 = 13,
  Mono16Le = 14,
  Mono16Be = 15,
}

/**
 * How a single-channel frame becomes a picture. Grey is the band itself;
 * ironbow and rainbow are the thermal conventions, where a reader judges by
 * hue rather than lightness.
 */
export const enum GossMonoPalette {
  Grey = 0,
  Ironbow = 1,
  Rainbow = 2,
}

export const enum GossColorStandard {
  Bt601 = 0,
  Bt709 = 1,
  Bt2020 = 2,
}

export const enum GossColorRange {
  Video = 0,
  Full = 1,
}

/// The live signals one tick evaluates a lens's compiled triggers
/// against. hasFace false means every face-driven signal reads as false
/// regardless of what blendshapes holds.
export interface GossLensSignals {
  hasFace?: boolean;
  handsPresent?: boolean;
  tap?: boolean;
  worldTrackingState?: number;
  audioLevel?: number;
  blendshapes?: Float32Array | readonly number[];
}

/// Frame-path pool bounds; omitted fields mean the built-in default.
export interface GossEngineConfig {
  texturePoolCapacity?: number;
  stagingPoolCapacity?: number;
}

/// Whole-pipeline frame budget; omitted means the built-in default (30 fps).
export interface GossSessionConfig {
  frameBudgetUs?: number;
}

/// A guided-capture scan's progress: covered target viewpoints, whether it is
/// complete, the views captured and gaussians reconstructed so far, and the yaw
/// (radians) of the next uncovered target to steer the user toward.
export interface CaptureGuidance {
  covered: number;
  total: number;
  complete: boolean;
  viewCount: number;
  splatCount: number;
  nextYaw: number;
}

/// A high-resolution still capture, decoupled from the preview size. width
/// and height 0 capture at the submitted frame's own resolution; format is
/// PNG (0), JPEG (1) or HEIC (2); quality is 1..100 for the lossy formats.
export interface GossStillConfig {
  width?: number;
  height?: number;
  supersample?: number;
  format?: number;
  quality?: number;
  /** 0 = sRGB, 1 = Display-P3, 2 = Rec2020 - the gamut the file is tagged with. */
  colorSpace?: number;
  /** 8 or 16 bits per channel; 16 is the PNG high-bit-depth path. */
  bitDepth?: number;
}

const FRAME_FLAG_MIRROR = 0x1;
const FRAME_ROTATION_SHIFT = 8;
const LENS_SIGNALS_BYTES = 232;
const GOSS_FACE_BLENDSHAPE_COUNT = 52;
/// What a lens needs of its host before it can draw, from lensRequirements.
export const GOSS_LENS_WANTS_FACE = 0x1;
export const GOSS_LENS_WANTS_BODY = 0x2;
export const GOSS_LENS_WANTS_HANDS = 0x4;
export const GOSS_LENS_WANTS_SEGMENTATION = 0x8;
export const GOSS_LENS_WANTS_CLOTHING = 0x10;
export const GOSS_LENS_WANTS_SCENE = 0x20;
export const GOSS_LENS_WANTS_WORLD = 0x40;
export const GOSS_LENS_WANTS_PHYSICS = 0x80;
export const GOSS_LENS_WANTS_AUDIO = 0x100;

export const GOSS_FACE_LANDMARK_COUNT = 478;
export const GOSS_FACE_MAX = 4;
const FACE_RESULT_BYTES = 5968;
export const GOSS_SEGMENTATION_MASK_SIDE = 256;

/// A face handed to submitFaces for the multi-face path. landmarks are frame
/// pixels, GOSS_FACE_LANDMARK_COUNT * 3 floats; presence defaults to 1 and a
/// face below the tracked threshold is dropped by the engine.
export interface GossFaceInput {
  landmarks: Float32Array;
  presence?: number;
  blendshapes?: Float32Array;
  frameSerial?: number;
  timestampUs?: bigint;
}

/// One face read back from faceResultAt, the frozen goss_face_result laid out.
export interface GossFaceOut {
  frameSerial: bigint;
  timestampUs: bigint;
  presence: number;
  landmarkCount: number;
  landmarks: Float32Array;
  blendshapes: Float32Array;
}

export const GOSS_POSE_LANDMARK_COUNT = 33;
/** How many amounts a body sculpt carries. */
export const GOSS_BODY_SCULPT_COUNT = 13;
export const GOSS_BODY_MAX = 4;
const POSE_RESULT_BYTES = 688;
const PET_RESULT_BYTES = 320;
const PET_FACE_RESULT_BYTES = 432;
export const GOSS_PET_FACE_MAX_POINTS = 48;
const OBJECT_RESULT_BYTES = 280;
export const GOSS_OBJECT_MAX = 8;
export const GOSS_PET_LANDMARK_COUNT = 17;

/// A body handed to submitBodies for the multi-person path. landmarks are
/// frame pixels, GOSS_POSE_LANDMARK_COUNT * 3 floats; presence defaults to 1
/// and a body below the tracked threshold is dropped by the engine.
export interface GossPoseInput {
  landmarks: Float32Array;
  presence?: number;
  visibilities?: Float32Array;
  presences?: Float32Array;
  frameSerial?: number;
  timestampUs?: bigint;
}

/// One body read back from bodyResultAt, the frozen goss_pose_result laid out.
export interface GossPoseOut {
  frameSerial: bigint;
  timestampUs: bigint;
  presence: number;
  landmarkCount: number;
  landmarks: Float32Array;
  visibilities: Float32Array;
  presences: Float32Array;
}

/// The in-engine pet tracker's readout: which animal (0 none, 1 cat, 2 dog),
/// the detector's box as x, y, width, height in frame pixels, and the 17-point
/// animal skeleton with a score per point.
export interface GossPetOut {
  frameSerial: bigint;
  timestampUs: bigint;
  presence: number;
  landmarkCount: number;
  kind: number;
  box: Float32Array;
  landmarks: Float32Array;
  presences: Float32Array;
}

/// One tracked object from the in-engine object tracker: a persistent id, the
/// detector class, its score and its box as x, y, width, height in frame pixels.
export interface GossObjectOut {
  id: number;
  classIndex: number;
  score: number;
  box: Float32Array;
}

/// The in-engine pet face stage's readout: the face points in the scheme's
/// order, the crop they came from, and the mouth opening as `expression`.
export interface GossPetFaceOut {
  frameSerial: bigint;
  timestampUs: bigint;
  kind: number;
  pointCount: number;
  presence: number;
  expression: number;
  box: Float32Array;
  points: Float32Array;
}

/// A named point on the tracked pet, for petJoint.
export enum GossPetJoint {
  LeftEye = 0,
  RightEye = 1,
  Nose = 2,
  Neck = 3,
  Tail = 4,
  LeftShoulder = 5,
  LeftElbow = 6,
  LeftFrontPaw = 7,
  RightShoulder = 8,
  RightElbow = 9,
  RightFrontPaw = 10,
  LeftHip = 11,
  LeftKnee = 12,
  LeftBackPaw = 13,
  RightHip = 14,
  RightKnee = 15,
  RightBackPaw = 16,
}

export const GOSS_HAND_LANDMARK_COUNT = 21;
export const GOSS_HAND_MAX = 2;

export const GOSS_CAP_TRACKING = 1 << 0;
export const GOSS_CAP_SEGMENTATION = 1 << 1;
export const GOSS_CAP_ML_INFER = 1 << 2;
export const GOSS_CAP_DIFFUSION = 1 << 3;
export const GOSS_CAP_BEAUTY = 1 << 4;
export const GOSS_CAP_PHYSICS = 1 << 5;
export const GOSS_CAP_VIDEO_TEXTURES = 1 << 6;
export const GOSS_CAP_PHOTO_CAPTURE = 1 << 7;
export const GOSS_CAP_RECORDING = 1 << 8;
export const GOSS_CAP_FILE_IO = 1 << 9;

/// A hand handed to submitHands: the tracker's presence, handedness, gesture,
/// and GOSS_HAND_LANDMARK_COUNT * 3 frame-pixel landmark floats. The shape
/// GossHandTracker.process returns plugs in directly.
export interface GossHandInput {
  presence?: number;
  handedness?: number;
  gesture?: number;
  gestureScore?: number;
  landmarks: Float32Array | number[];
}
const HAND_RESULT_BYTES = 560;
const HAND_ONE_BYTES = 268;

/// One tracked hand read back from handResult. handedness is the score it is a
/// right hand; gesture is the canned class index with its score; landmarks are
/// GOSS_HAND_LANDMARK_COUNT * 3 frame-pixel floats.
export interface GossHandOne {
  presence: number;
  handedness: number;
  gesture: number;
  gestureScore: number;
  landmarks: Float32Array;
}

/// The hands read back from handResult, the frozen goss_hand_result laid out.
export interface GossHandOut {
  frameSerial: bigint;
  timestampUs: bigint;
  hands: GossHandOne[];
}

/// A named attach point on the tracked face mesh, for faceRegion. The
/// left/right labels are the subject's own.
export enum GossFaceRegion {
  Forehead = 0,
  Glabella = 1,
  NoseTip = 2,
  Chin = 3,
  LeftEye = 4,
  RightEye = 5,
  LeftCheek = 6,
  RightCheek = 7,
  LeftEar = 8,
  RightEar = 9,
  MouthCenter = 10,
  LeftMouthCorner = 11,
  RightMouthCorner = 12,
}

/// A named attach point on the tracked body skeleton, for bodyJoint. The
/// left/right labels are the subject's own.
export enum GossBodyJoint {
  Head = 0,
  LeftShoulder = 1,
  RightShoulder = 2,
  LeftElbow = 3,
  RightElbow = 4,
  LeftWrist = 5,
  RightWrist = 6,
  LeftHip = 7,
  RightHip = 8,
  LeftKnee = 9,
  RightKnee = 10,
  LeftAnkle = 11,
  RightAnkle = 12,
}

/// A named attach point on a tracked hand, for handJoint. Palm is the
/// middle-finger knuckle, a stable palm-centre proxy.
export enum GossHandJoint {
  Wrist = 0,
  ThumbTip = 1,
  IndexTip = 2,
  MiddleTip = 3,
  RingTip = 4,
  PinkyTip = 5,
  Palm = 6,
}

/// The segmentation mask channels a lens can name, in the engine's frozen
/// order: the derived person mask, then the multiclass model's own labels.
/// Index 0 (person) rides the subject mask; the rest upload as class masks.
export const GOSS_SEGMENTATION_CHANNELS = [
  "person",
  "background",
  "hair",
  "body_skin",
  "face_skin",
  "clothes",
  "others",
] as const;

export type GossCaptureState = "idle" | "running" | "denied" | "failed" | "interrupted";

export interface GossSessionEvents {
  onState?(state: GossCaptureState): void;
  onFps?(fps: number, renderedFrames: number, cameraFrames: number): void;
}

/// Emscripten's own Module surface, the pieces this SDK actually uses.
/// EXPORTED_RUNTIME_METHODS in build.zig's wasm-emscripten link step is
/// the source of truth for what's actually present at runtime.
interface EngineModule {
  HEAPU8: Uint8Array;
  HEAP16: Int16Array;
  HEAP32: Int32Array;
  HEAPU32: Uint32Array;
  HEAPF32: Float32Array;
  HEAPF64: Float64Array;
  ccall(name: string, returnType: "string", argTypes: string[], args: unknown[]): string;
  ccall(name: string, returnType: string | null, argTypes: string[], args: unknown[]): number;
  ccall(name: string, returnType: string | null, argTypes: string[], args: unknown[], opts: { async: true }): Promise<number>;
  getValue(ptr: number, type: string): number;
  setValue(ptr: number, value: number, type: string): void;
  stringToNewUTF8(value: string): number;
  /// Emscripten's GL object table, exported so a texture the page fills can be
  /// named to the engine as a zero-copy plane handle.
  GL: { textures: Array<WebGLTexture | null>; getNewId(table: unknown[]): number };
}

type EngineModuleFactory = (overrides?: Record<string, unknown>) => Promise<EngineModule>;

/// Decodes a fetched blob to raw RGBA bytes via a 2D canvas. Unlike
/// texImage2D (see the git history on this file - a real, hard-won
/// lesson from the old hand-rolled WebGL2 SDK this one replaces),
/// getImageData has always had simple, browser-consistent semantics:
/// row 0 is the visual top of the image, full stop. No DOM-source
/// orientation quirks to work around, because there's no texImage2D
/// involved at all - just plain bytes handed to the engine's own
/// texture upload, which owns its own orientation convention entirely
/// separately from WebGL's.
/// fit, when given, downscales (never upscales) so the decoded frame
/// fits within maxWidth/maxHeight - LUT and makeup textures pass
/// nothing and decode at native resolution; loadStillFrame passes the
/// canvas's own size, since a corpus photo can be far larger than a
/// real camera frame ever would be. The composite chain sizes every
/// offscreen target and the final swap-chain view rect off the
/// submitted frame's own dimensions, so a frame wider or taller than
/// the actual WebGL drawing buffer gets silently clipped by the GPU to
/// whatever corner overlaps it - real, found via a still photo (2400x
/// 3000) submitted straight through to a 1280x720 canvas, where only
/// the top-left ~13% ended up visible and every landmark-driven effect
/// (thin-face, big-eye, lipstick, blush) happened to warp a region
/// entirely outside that sliver, reading back as no change at all.
async function decodeImageRgba(
  blob: Blob,
  fit?: { maxWidth: number; maxHeight: number },
): Promise<{ data: Uint8ClampedArray; width: number; height: number }> {
  const bitmap = await createImageBitmap(blob);
  const scale = fit ? Math.min(1, fit.maxWidth / bitmap.width, fit.maxHeight / bitmap.height) : 1;
  const width = Math.round(bitmap.width * scale);
  const height = Math.round(bitmap.height * scale);
  const canvas = document.createElement("canvas");
  canvas.width = width;
  canvas.height = height;
  const ctx = canvas.getContext("2d")!;
  ctx.drawImage(bitmap, 0, 0, width, height);
  const image = ctx.getImageData(0, 0, width, height);
  return { data: image.data, width, height };
}

/// Chooses which gosslens_web.js build to load: the WebGPU one (bgfx's
/// WebGPU backend, Asyncify linked in) or the WebGL2 one (no Asyncify).
/// Two separate artifacts rather than a runtime toggle, since Asyncify
/// taxes the whole per-frame path, not just init. Checks for a real
/// working adapter, not just navigator.gpu's presence, which can exist
/// with no adapter behind it.
export async function pickEngineUrl(webgpuUrl: string | URL, webgl2Url: string | URL): Promise<string | URL> {
  const gpu = (navigator as unknown as { gpu?: { requestAdapter(): Promise<unknown> } }).gpu;
  if (!gpu) return webgl2Url;
  try {
    const adapter = await gpu.requestAdapter();
    return adapter ? webgpuUrl : webgl2Url;
  } catch {
    return webgl2Url;
  }
}

/// ABI bootstrap: the loaded wasm module plus the two free functions,
/// the same role Kotlin's Gosslens object plays around
/// System.loadLibrary. Module load needs a canvas here, unlike
/// Swift/Kotlin - a real platform difference, not an inconsistency.

/// The platform camera's tracking quality: 0 unavailable, 1
/// initializing, 2 tracking, 3 limited.
export interface GossWorldState {
  trackingState: number;
  worldFromCamera: ArrayLike<number>;
  projection: ArrayLike<number>;
  timestampUs: number;
}

export interface GossWorldPlane {
  id: number;
  pose: ArrayLike<number>;
  extentX: number;
  extentZ: number;
  classification: number;
}

export interface GossWorldAnchorInput {
  id: number;
  pose: ArrayLike<number>;
}

export interface GossWorldLight {
  ambientIntensity: number;
  colorTemperatureKelvin: number;
}

export class Gosslens {
  private constructor(
    private readonly mod: EngineModule,
    private readonly version: number,
  ) {}

  /// Any-thread. Compare the high 16 bits against the header's own
  /// the revision it was built against before creating anything; load() has.
  abiVersion(): number {
    return this.version;
  }

  /// The byte size the loaded engine gives one ABI struct, by the header's own
  /// name, or -1 when it has no struct of that name.
  abiStructBytes(name: string): number {
    const count = this.mod.ccall("goss_abi_struct_count", "number", [], []) as number;
    const namePtr = this.mod.ccall("goss_alloc", "number", ["number"], [64]) as number;
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    let found = -1;
    for (let i = 0; i < count && found < 0; i += 1) {
      const status = this.mod.ccall("goss_abi_struct_name", "number", ["number", "number", "number", "number"], [i, namePtr, 64, lenPtr]) as number;
      if (status !== 0) continue;
      const len = new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
      const text = new TextDecoder().decode(this.mod.HEAPU8.subarray(namePtr, namePtr + len));
      if (text === name) found = this.mod.ccall("goss_abi_struct_bytes", "number", ["number"], [i]) as number;
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [namePtr, 64]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    return found;
  }

  /// Every struct this wrapper allocates for itself, checked against the engine
  /// it loaded: a wrapper and a wasm core from different versions disagree here
  /// rather than past the end of a buffer. The names that disagree, empty when
  /// they all match.
  abiLayoutMismatches(): string[] {
    const expected: Array<[string, number]> = [
      ["goss_assurance_config", GOSS_ASSURANCE_CONFIG_BYTES],
      ["goss_assurance_model", GOSS_ASSURANCE_MODEL_BYTES],
      ["goss_assurance_state", GOSS_ASSURANCE_STATE_BYTES],
      ["goss_assurance_result", GOSS_ASSURANCE_RESULT_BYTES],
      ["goss_autocut_model", GOSS_AUTOCUT_MODEL_BYTES],
      ["goss_autocut_item", GOSS_EDIT_ITEM_BYTES],
      ["goss_autocut_sound", GOSS_SOUND_BYTES],
      ["goss_autocut_cut", GOSS_CUT_BYTES],
      ["goss_autocut_plan", GOSS_PLAN_BYTES],
      ["goss_autocut_shot_hint", GOSS_AUTOCUT_SHOT_HINT_BYTES],
      ["goss_autocut_recognizer", GOSS_AUTOCUT_RECOGNIZER_BYTES],
      ["goss_autocut_translator", GOSS_AUTOCUT_TRANSLATOR_BYTES],
      ["goss_autocut_caption", GOSS_AUTOCUT_CAPTION_BYTES],
      ["goss_autocut_caption_span", GOSS_AUTOCUT_CAPTION_SPAN_BYTES],
    ];
    return expected.filter(([name, bytes]) => this.abiStructBytes(name) !== bytes).map(([name]) => name);
  }

  /// Which capabilities this build compiled real, as GOSS_CAP_* bits. A stub
  /// build shares the full one's filename and abi version, so check the rail
  /// you need here before feeding real bytes to an enable call.
  capabilities(): number {
    // A 64-bit mask crosses as a BigInt on a build that passes wasm i64s through; the bits in
    // use fit a number, and a number is what every caller masks against.
    return Number(this.mod.ccall("goss_capabilities", "number", [], []));
  }

  /// The rails a lens declares that this build lacks, as GOSS_CAP_ bits; zero means
  /// every one it asked for is here. A catalogue filters on this rather than
  /// activating a lens to find out.
  lensCapabilitiesMissing(manifestJson: string): number {
    const bytes = new TextEncoder().encode(manifestJson);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number;
    const out = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      this.mod.HEAPU8.set(bytes, ptr);
      const status = this.mod.ccall("goss_lens_capabilities_missing", "number", ["number", "number", "number"], [ptr, bytes.length, out]);
      if (status !== GOSS_OK) return 0;
      return this.mod.HEAPU32[out >> 2];
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [out, 8]);
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length]);
    }
  }

  /// Loads gosslens_web.js and checks its ABI major version. A
  /// dynamic import, not static: bun's bundler would otherwise inline
  /// this file, breaking Emscripten's own import.meta.url-relative
  /// fetch of gosslens_web.wasm sitting next to it.
  static async load(canvas: HTMLCanvasElement, wasmJsUrl: string | URL): Promise<Gosslens> {
    const imported = (await import(/* @vite-ignore */ String(wasmJsUrl))) as { default: EngineModuleFactory };
    const mod = await imported.default({ canvas });
    // The engine decides, rather than this file comparing against a literal major
    // that would go stale the day the major moves.
    const version = mod.ccall("goss_abi_version", "number", [], []) >>> 0;
    const compat = mod.ccall("goss_abi_compat", "number", [], []) >>> 0;
    if (compat !== GOSS_ABI_COMPAT || mod.ccall("goss_abi_check", "number", ["number"], [(GOSS_ABI_MAJOR << 16) | GOSS_ABI_COMPAT]) !== GOSS_OK) {
      throw new Error(`gosslens abi major mismatch: ${version >> 16}`);
    }
    return new Gosslens(mod, version);
  }

  /// The YCbCr to RGB conversion for a standard and range as one
  /// column-major homogeneous matrix. Unused today (canvas always
  /// yields RGBA already) - a real gap for any future debug/thumbnail
  /// path, kept wrapped so that path doesn't start from a raw ccall.
  yuvToRgb(colorStandard: GossColorStandard, colorRange: GossColorRange): Float32Array {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [64]);
    this.mod.ccall("goss_color_yuv_to_rgb", "number", ["number", "number", "number"], [colorStandard, colorRange, ptr]);
    const out = new Float32Array(16);
    for (let i = 0; i < 16; i += 1) out[i] = this.mod.getValue(ptr + i * 4, "float");
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 64]);
    return out;
  }

  /// Analytic two-bone inverse kinematics for a limb: root, the upper and lower
  /// bone lengths, target, and pole (each [x, y, z]); returns the mid joint and
  /// end. An out-of-reach target extends the limb straight at it.
  solveTwoBoneIk(root: [number, number, number], upperLen: number, lowerLen: number, target: [number, number, number], pole: [number, number, number]): { mid: [number, number, number]; end: [number, number, number] } {
    const rp = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const tp = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const pp = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const mp = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const ep = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    this.mod.HEAPF32.set(root, rp >> 2);
    this.mod.HEAPF32.set(target, tp >> 2);
    this.mod.HEAPF32.set(pole, pp >> 2);
    this.mod.ccall("goss_solve_two_bone_ik", "number", ["number", "number", "number", "number", "number", "number", "number"], [rp, upperLen, lowerLen, tp, pp, mp, ep]);
    const mw = mp >> 2;
    const ew = ep >> 2;
    const mid: [number, number, number] = [this.mod.HEAPF32[mw]!, this.mod.HEAPF32[mw + 1]!, this.mod.HEAPF32[mw + 2]!];
    const end: [number, number, number] = [this.mod.HEAPF32[ew]!, this.mod.HEAPF32[ew + 1]!, this.mod.HEAPF32[ew + 2]!];
    for (const p of [rp, tp, pp, mp, ep]) this.mod.ccall("goss_free", null, ["number", "number"], [p, 12]);
    return { mid, end };
  }

  /// @internal - GossEngine/GossSession need the raw module to reach the ABI;
  /// nothing outside this file should call ccall directly.
  get module(): EngineModule {
    return this.mod;
  }
}

/// The best track a music snippet matched: its id and how many landmarks agreed.
export interface MusicMatch {
  trackId: number;
  votes: number;
}

/// Render-surface lifecycle: create/resize/render/read back. Confined
/// to the one canvas it was created against, matching GossSession/GossEngine's
/// single-thread confinement on every other SDK.
/// Sizes of the automatic-edit structures, frozen alongside the header.
export const GOSS_BEAT_GRID_BYTES = 48;
export const GOSS_VIBE_BYTES = 16;
export const GOSS_SHOT_BYTES = 48;
export const GOSS_EDIT_TEMPLATE_BYTES = 328;
export const GOSS_AUTOCUT_FRAME_BYTES = 88;
export const GOSS_EXPORT_WALK_BYTES = 48;
export const GOSS_PROJECT_CLIP_BYTES = 232;
export const GOSS_TIMING_BYTES = 64;

/** One animation's timing, by the W3C profile. */
export interface GossTiming {
  delayUs: bigint;
  durationUs: bigint;
  endDelayUs: bigint;
  iterations: number;
  direction: number;
  fill: number;
  easing: number;
  cubic: [number, number, number, number];
  steps: number;
  stepPosition: number;
}

/** One child of a project's track: 0 a clip, 1 a gap, 2 a transition. */
export interface GossProjectClip {
  name: string;
  kind: number;
  sourceStartValue: bigint;
  sourceEndValue: bigint;
  sourceRate: bigint;
  media: string;
  mediaPresent: boolean;
}

/** What an export covers at an exact cadence. */
export interface GossExportWalk {
  frames: bigint;
  samples: bigint;
  durationValue: bigint;
  durationRate: bigint;
  rateNumerator: bigint;
  rateDenominator: bigint;
}
export const GOSS_REEL_STEP_BYTES = 16;
export const GOSS_PROJECT_CAPABILITIES_BYTES = 32;
export const GOSS_SCENE_READ_BYTES = 52;
/// What a scene document holds, as this engine reads it.
export interface GossSceneRead {
  prims: number;
  meshes: number;
  points: number;
  faces: number;
  references: number;
  payloads: number;
  bound: number;
  instanced: number;
  variantSets: number;
  hidden: number;
  unsupported: number;
  upAxis: number;
  metresPerUnit: number;
}
/// One mesh a scene document carries, as a builder needs it.
export interface GossSceneMesh {
  points: Float32Array;
  faceCounts: Uint32Array;
  indices: Uint32Array;
  transform: Float32Array;
}
/// What this build of the project API can do.
export interface GossProjectCapabilities {
  trackRoles: number;
  maxTracks: number;
  maxChildrenPerTrack: number;
  transitions: number;
  importedTransitions: number;
  interchangeMajor: number;
  interchangeMinor: number;
  interchangePatch: number;
}
/// What one step of the scheduler did with the reel's media.
export interface GossReelStep {
  opened: number;
  closed: number;
  starved: number;
  resident: number;
}
export const GOSS_TRANSITION_SAMPLE_BYTES = 24;

/** What a transition draws at one point and one instant. */
export interface GossTransitionSample {
  fromUV: [number, number];
  toUV: [number, number];
  mix: number;
  flash: number;
}

/** The reel at one instant: the outgoing source, the incoming source, and how
 * the join between them is drawn. */
export interface GossAutoCutFrame {
  from: { item: number; cut: number; sourceUs: bigint; rect: [number, number, number, number]; speed: number } | null;
  to: { item: number; cut: number; sourceUs: bigint; rect: [number, number, number, number]; speed: number } | null;
  transition: number;
  progress: number;
}
export const GOSS_EDIT_ITEM_BYTES = 344;
export const GOSS_SOUND_BYTES = 864;
export const GOSS_CUT_BYTES = 240;
export const GOSS_PLAN_BYTES = 48;
export const GOSS_MAX_SECTIONS = 32;
export const GOSS_AUTOCUT_MODEL_BYTES = 184;
export const GOSS_AUTOCUT_RECOGNIZER_BYTES = 28;
export const GOSS_AUTOCUT_TRANSLATOR_BYTES = 44;
export const GOSS_AUTOCUT_SHOT_HINT_BYTES = 288;
export const GOSS_AUTOCUT_CAPTION_BYTES = 248;
export const GOSS_AUTOCUT_CAPTION_SPAN_BYTES = 248;
export const GOSS_CAPTION_MAX_TEXT = 192;
export const GOSS_CAPTION_MAX_LANGUAGE = 16;
export const GOSS_EDIT_EMBEDDING_LEN = 64;
export const GOSS_EDIT_MAX_ACCENT = 128;
export const GOSS_EDIT_MAX_VIA = 8;

/** What a shot is, as a frame an editor would name. */
export const GOSS_AUTOCUT_SHOT_UNKNOWN = 0;
export const GOSS_AUTOCUT_SHOT_WIDE = 1;
export const GOSS_AUTOCUT_SHOT_MEDIUM = 2;
export const GOSS_AUTOCUT_SHOT_CLOSE = 3;

/** How a template orders what it was given. */
export const GOSS_EDIT_ORDER_GIVEN = 0;
export const GOSS_EDIT_ORDER_BUILD = 1;
export const GOSS_SAFETY_CONFIG_BYTES = 16;
export const GOSS_SAFETY_MODEL_BYTES = 196;
export const GOSS_SAFETY_REFERENCE_BYTES = 16;
export const GOSS_SAFETY_REDACTION_BYTES = 28;
export const GOSS_SAFETY_AUDIO_MODEL_BYTES = 280;
export const GOSS_SAFETY_ACTIVITY_MODEL_BYTES = 324;
export const GOSS_SAFETY_AUDIO_MAX_MAPPED = 32;
export const GOSS_REDACT_FILL = 0;
export const GOSS_REDACT_PIXELATE = 1;
export const GOSS_REDACT_BLUR = 2;
export const GOSS_SAFETY_MAX_OUTPUTS = 32;
export const GOSS_SAFETY_MAP_DIRECT = 0;
export const GOSS_SAFETY_MAP_LOGISTIC = 1;
export const GOSS_SAFETY_MAP_SOFTMAX = 2;
export const GOSS_SAFETY_OBSERVATION_BYTES = 56;
export const GOSS_SAFETY_VERDICT_BYTES = 56;
export const GOSS_MONO_MAPPING_BYTES = 20;
export const GOSS_MONO_READING_BYTES = 48;
export const GOSS_SITE_PLACE_BYTES = 32;
export const GOSS_SITE_CHANGE_BYTES = 48;
export const GOSS_SAFETY_VISUAL = 0;
export const GOSS_SAFETY_AUDIO = 1;
export const GOSS_SAFETY_TEXT = 2;
export const GOSS_SAFETY_TEMPORAL = 3;
export const GOSS_SAFETY_FINDING = 0;
export const GOSS_SAFETY_CONTEXT = 1;
export const GOSS_SAFETY_QUALITY = 2;
export const GOSS_SAFETY_RAW = 0;
export const GOSS_SAFETY_CALIBRATED = 1;
export const GOSS_SAFETY_ABSENT = 0;
export const GOSS_SAFETY_RISING = 1;
export const GOSS_SAFETY_PRESENT = 2;
export const GOSS_SAFETY_FALLING = 3;

/// How a content-analysis run settles. A reading at or above `threshold`
/// counts toward a category; `enter` readings hold it present and `leave`
/// readings let it go, higher on purpose.
/** What a host declares when it attaches a visual classifier. `category` holds
 * the taxonomy number each output means, and zero marks an output saying the
 * content holds nothing. */
/** One mapped output of a sound-event net: which index of its output vector
 * carries the class, and which category that class means. */
export interface GossSafetyAudioMapping {
  index: number;
  category: number;
}

/** What a host declares when it attaches a clip classifier. The mapping is the
 * sound-event one; `frames` is the clip it reads at once. */
export interface GossSafetyActivityModel {
  mapped: number;
  entries: GossSafetyAudioMapping[];
  threads?: number;
  frames?: number;
  map?: number;
  calibration?: number;
  inferEvery?: number;
  inputRange?: number;
  bgr?: boolean;
  crop?: number;
  inputMean?: number[];
  inputStd?: number[];
}

/** What a host declares when it attaches a sound-event net. */
export interface GossSafetyAudioModel {
  mapped: number;
  entries: GossSafetyAudioMapping[];
  threads?: number;
  tensor?: number;
  map?: number;
  calibration?: number;
}

/** One region to remove from a picture, normalized, with the treatment and how
 * much of it. `rgba` is used by a fill. */
export interface GossSafetyRedaction {
  x: number;
  y: number;
  w: number;
  h: number;
  style?: number;
  strength?: number;
  rgba?: [number, number, number, number];
}

/** One reference a host registered: a number that means something to the host
 * and nothing to the engine, and a picture's hash from `hashPicture`. */
export interface GossSafetyReference {
  id: number;
  hash: bigint;
}

export interface GossSafetyModel {
  outputs: number;
  category: number[];
  inputSize?: number;
  inputRange?: number;
  inputMean?: number[];
  inputStd?: number[];
  bgr?: boolean;
  threads?: number;
  tensor?: number;
  index?: number;
  map?: number;
  calibration?: number;
  inferEvery?: number;
  crop?: number;
}

export interface GossSafetyConfig {
  threshold?: number;
  enter?: number;
  leave?: number;
  decayOver?: number;
}

/// One category the engine can report.
export interface GossSafetyCategory {
  id: number;
  name: string;
  modality: number;
  sense: number;
}

/// One thing an analysis saw. The region is normalized; the span is equal at
/// both ends when it is one instant.
export interface GossSafetyObservation {
  category: number;
  score: number;
  calibration?: number;
  x?: number;
  y?: number;
  w?: number;
  h?: number;
  startUs?: bigint;
  endUs?: bigint;
  modelDigest?: bigint;
}

/// What a run holds for one category. `mixed` is true once two models have fed
/// it, in which case the digest is zero rather than naming one of them.
/**
 * What the last single-channel frame held. Counts are always there; the kelvin
 * fields are set only where calibrated is 1, so a reader never mistakes a
 * number derived from counts for a measured one. Positions are normalised.
 */
export interface GossMonoReading {
  lowCounts: number;
  highCounts: number;
  meanCounts: number;
  lowKelvin: number;
  highKelvin: number;
  meanKelvin: number;
  hotX: number;
  hotY: number;
  coldX: number;
  coldY: number;
  calibrated: number;
  frames: number;
}

/**
 * Where a site reference was taken and how far a later frame may stray and
 * still be read against it. A radius or tolerance of zero declares no limit.
 */
export interface GossSitePlace {
  lat: number;
  lon: number;
  radiusM: number;
  bearingDeg: number;
  bearingToleranceDeg: number;
}

/**
 * What changed at a site since its reference was taken. comparable is 0 when
 * the frame was refused and the readings are then unset; refusal says why.
 */
export interface GossSiteChange {
  elapsedUs: bigint;
  amount: number;
  worstAmount: number;
  resemblance: number;
  changedTiles: number;
  comparable: number;
  refusal: number;
  worstX: number;
  worstY: number;
  worstW: number;
  worstH: number;
}

export interface GossSafetyVerdict {
  category: number;
  presence: number;
  readings: number;
  calibration: number;
  mean: number;
  peak: number;
  beganUs: bigint;
  lastUs: bigint;
  modelDigest: bigint;
  mixed: boolean;
}

export const GOSS_ASSURANCE_CONFIG_BYTES = 96;
export const GOSS_ASSURANCE_MODEL_BYTES = 140;
export const GOSS_ASSURANCE_STATE_BYTES = 36;
export const GOSS_ASSURANCE_RESULT_BYTES = 120;
export const GOSS_ASSURANCE_REASON_SUBJECT_CHANGED = 7;
export const GOSS_ASSURANCE_REASON_NO_PASSIVE_EVIDENCE = 8;
export const GOSS_ASSURANCE_REASON_PASSIVE_SCORES = 9;
export const GOSS_ASSURANCE_INCONCLUSIVE = 0;
export const GOSS_ASSURANCE_PASS = 1;
export const GOSS_ASSURANCE_FAIL = 2;
export const GOSS_ASSURANCE_CHALLENGE_NONE = 0;
export const GOSS_ASSURANCE_CHALLENGE_BLINK = 1;
export const GOSS_ASSURANCE_CHALLENGE_TURN_LEFT = 2;
export const GOSS_ASSURANCE_CHALLENGE_TURN_RIGHT = 3;
export const GOSS_ASSURANCE_CHALLENGE_SMILE = 4;
export const GOSS_ASSURANCE_CHALLENGE_NOD = 5;
export const GOSS_ASSURANCE_PHASE_IDLE = 0;
export const GOSS_ASSURANCE_PHASE_QUALITY = 1;
export const GOSS_ASSURANCE_PHASE_CHALLENGE = 2;
export const GOSS_ASSURANCE_PHASE_ESTIMATING = 3;
export const GOSS_ASSURANCE_PHASE_DONE = 4;
export const GOSS_ASSURANCE_REASON_NONE = 0;
export const GOSS_ASSURANCE_REASON_CHALLENGES_MET = 1;
export const GOSS_ASSURANCE_REASON_STILL_PICTURE = 2;
export const GOSS_ASSURANCE_REASON_TIMED_OUT = 3;
export const GOSS_ASSURANCE_REASON_SPOOF_SCORE = 4;
export const GOSS_ASSURANCE_REASON_FACE_LOST = 5;
export const GOSS_ASSURANCE_REASON_NOT_ASKED = 6;
export const GOSS_ASSURANCE_MODEL_AGE = 0;
export const GOSS_ASSURANCE_MODEL_LIVENESS = 1;
export const GOSS_ASSURANCE_QUALITY_NO_FACE = 1;
export const GOSS_ASSURANCE_QUALITY_MANY_FACES = 2;
export const GOSS_ASSURANCE_QUALITY_TOO_SMALL = 4;
export const GOSS_ASSURANCE_QUALITY_TOO_BLURRY = 8;
export const GOSS_ASSURANCE_QUALITY_TOO_DARK = 16;
export const GOSS_ASSURANCE_QUALITY_TOO_BRIGHT = 32;
export const GOSS_ASSURANCE_QUALITY_TURNED_AWAY = 64;
/// Which hint an attached model's output feeds.
export const GOSS_AUTOCUT_HINT_SCORE = 0;
export const GOSS_AUTOCUT_HINT_FOCUS_X = 1;
export const GOSS_AUTOCUT_HINT_FOCUS_Y = 2;
export const GOSS_AUTOCUT_HINT_ENERGY = 3;
export const GOSS_AUTOCUT_HINT_PACE = 4;
export const GOSS_AUTOCUT_HINT_BRIGHTNESS = 5;
export const GOSS_AUTOCUT_HINT_WARMTH = 6;
export const GOSS_AUTOCUT_HINT_COUNT = 7;
/// Passed as the sound index to let the engine choose the track itself.
export const GOSS_AUTOCUT_NO_SOUND = 0xffffffff;

/// A regular grid over a track. Beat i starts at firstBeatUs + i *
/// beatPeriodUs, and bars fall on downbeatIndex and every beatsPerBar after.
export interface GossBeatGrid {
  tempoBpm: number;
  confidence: number;
  firstBeatUs: bigint;
  beatPeriodUs: bigint;
  durationUs: bigint;
  beatCount: number;
  beatsPerBar: number;
  downbeatIndex: number;
  sectionCount: number;
}

/// The four axes a picture and a track both answer to, each 0 to 1.
export interface GossVibe {
  energy: number;
  pace: number;
  brightness: number;
  warmth: number;
}

/// One shot of a clip and what choosing it depends on.
export interface GossShot {
  startUs: bigint;
  endUs: bigint;
  bestUs: bigint;
  score: number;
  sharpness: number;
  motion: number;
  exposure: number;
  focusX: number;
  focusY: number;
}

export interface GossEditTemplate {
  id: string;
  displayName: string;
  cadence: number[];
  transitions: number[];
  transitionBeats: number[];
  minClips: number;
  maxClips: number;
  photoMotion: number;
  start: number;
  motionAmount: number;
  speed: number;
  tempoMin: number;
  tempoMax: number;
  energyMin: number;
  energyMax: number;
  /** The author's revision, as the dotted number they wrote. */
  version: string;
}

export interface GossEditItem {
  sourceStartUs: bigint;
  sourceEndUs: bigint;
  bestUs: bigint;
  kind: number;
  score: number;
  focusX: number;
  focusY: number;
  look: GossVibe;
  /** Where the subject sits as x, y, width, height in 0..1. A point cannot say
   * how much of the frame a subject holds, which is what decides whether a cut
   * may push in. */
  subject: number[];
  /** GOSS_AUTOCUT_SHOT_*. */
  shotType: number;
  facePresent: boolean;
  /** What similarity between two shots is measured on; empty when a model read
   * none, and neighbours are never called alike on nothing. */
  embedding: number[];
}

/// A track as its descriptor rather than its audio: about eighty bytes, so a
/// catalogue ships one per track and never the samples.
export interface GossSoundDescriptor {
  grid: GossBeatGrid;
  firstSectionUs: bigint;
  look: GossVibe;
  id: number;
  sections?: bigint[];
  /** Every section change the analysis found, not just the first. */
  sectionsUs: bigint[];
  /** How many bars a phrase runs, zero when none was detectable. */
  phraseBars: number;
  /** How hard each bar is struck, 0 to 1 against the loudest. */
  accent: number[];
}

/// One cut of the finished edit. fromRect and toRect are the normalized
/// source rectangles the frame is read through at its start and end.
export interface GossCut {
  sourceInUs: bigint;
  sourceOutUs: bigint;
  startUs: bigint;
  endUs: bigint;
  transitionUs: bigint;
  item: number;
  transition: number;
  speed: number;
  /** Rate at the cut's start and end, the host interpolating between them, so
   * a cut can run into a beat and snap back. */
  speedIn: number;
  speedOut: number;
  /** Bounded stops that pull neighbouring shots toward each other, so a reel
   * from mixed light reads as one piece. Not a look and not a grade. */
  exposure: number;
  whiteBalance: number;
  /** Gain on this cut's own sound, so speech is not lost under the track. */
  gain: number;
  fromRect: number[];
  toRect: number[];
  /** Where the frame is read between the two ends, already smoothed. Empty
   * when the cut walks a straight line. */
  viaRect: number[][];
}

/** A caption span on the finished reel's clock. */
export interface GossCaptionSpan {
  cut: number;
  startUs: bigint;
  endUs: bigint;
  text: string;
  confidence: number;
  language: string;
  clipped: boolean;
}

/// How an age-assurance run is configured: thresholds are ages in years,
/// challenges GOSS_ASSURANCE_CHALLENGE_* values asked for in order, and a zero
/// margin takes the attached model's own stated error.
export interface GossAssuranceConfig {
  thresholds: number[];
  challenges?: number[];
  marginYears?: number;
  window?: number;
  minFaceFraction?: number;
  minSharpness?: number;
  challengeFrames?: number;
  stillFrames?: number;
  spoofFloor?: number;
  /// Tracked frames between the ones the models read; zero takes four.
  inferEvery?: number;
  /// Liveness may not pass on challenges alone: a passive model's readings are
  /// required, and too few leave the run inconclusive.
  requirePassive?: boolean;
  /// The fewest passive readings and age estimates a decision may rest on.
  minLiveScores?: number;
  minEstimates?: number;
  /// The whole run's frame budget, zero for none.
  maxFrames?: number;
  /// How sure a banded estimate must be before it decides a threshold.
  confidence?: number;
  /// How far the face may move between frames, as a fraction of its own side.
  subjectJump?: number;
}

/// How an attached assurance model's output is read: `count` entries from
/// `index` of `tensor`, `map` 0 as they are, 1 through a logistic, 2 as a
/// softmax; an age model with `mode` 1 is the expectation over `binCentre`,
/// otherwise entry `pick` times `scale` plus `offset`.
export interface GossAssuranceModel {
  tensor?: number;
  index?: number;
  count?: number;
  pick?: number;
  map?: number;
  mode?: number;
  scale?: number;
  offset?: number;
  errorYears?: number;
  binCentre?: number[];
  inputRange?: number;
  bgr?: boolean;
  threads?: number;
  inputMean?: number[];
  inputStd?: number[];
  /// The face box is grown by this before sampling; zero takes the run's own crop.
  cropScale?: number;
}

/// Where an assurance run stands, for prompting the person.
export interface GossAssuranceState {
  phase: number;
  challenge: number;
  challengeIndex: number;
  quality: number;
  frames: number;
  faceFrames: number;
  estimateCount: number;
  liveness: number;
  reason: number;
}

/// What an assurance run concluded: an outcome per threshold, the estimate and
/// the margin it was judged under, liveness with its reason, and the digests of
/// the models that produced it.
export interface GossAssuranceResult {
  outcomes: number[];
  thresholds: number[];
  estimateYears: number | null;
  marginYears: number;
  liveness: number;
  reason: number;
  quality: number;
  frames: number;
  faceFrames: number;
  estimateCount: number;
  ageModelDigest: bigint;
  liveModelDigest: bigint;
  liveScores: number;
  liveLow: number;
  /// True once the run is over: a decision rests on a final result.
  final: boolean;
  /// How likely the person is at least each threshold's age, from a banded
  /// model's own distribution; zero where the model reports no bands.
  probabilities: number[];
}

/** What a translator a host attached claims: where the encoder's memory sits,
 * the tokens that bracket a sentence, how long one may run, the language it
 * comes out in, and how sure it is. The confidence compounds with what the
 * recogniser heard rather than replacing it. */
export interface GossAutoCutTranslator {
  memoryTensor: number;
  language: string;
  confidence?: number;
  bos?: number;
  eos?: number;
  maxTokens?: number;
}

/** Windows a clip's audio reaches an attached recogniser in. A model states its
 * own rate, window and hop; the engine guesses none of them. */
export interface GossAutoCutRecognizer {
  /// Which output carries the class scores.
  logitsTensor: number;
  /// How many classes that output holds, the blank included.
  classCount: number;
  /// How many steps one window decodes into.
  timeSteps: number;
  sampleRate?: number;
  windowSamples?: number;
  hopSamples?: number;
}

/// Where an attached model's outputs go. Each hint names an output tensor and
/// the element to read; a tensor of -1 leaves that hint as measured.
export interface GossAutoCutModel {
  tensor: number[];
  index: number[];
  /// Per hint: 0 clamps the output, 1 puts it through a logistic curve
  /// first, which is what a model emitting logits needs.
  map?: number[];
  /// 0 samples the image into 0..1, 1 into -1..1.
  inputRange?: number;
  threads?: number;
  inputMean?: number[];
  inputStd?: number[];
  /// Where the richer reads live, each left out or -1 when the model does not
  /// emit it. A subject box says how much of the frame a subject holds, which
  /// a point cannot.
  subjectTensor?: number[];
  subjectIndex?: number[];
  /// Three class scores read from this index on, taken as wide, medium and
  /// close. The largest wins; unknown stays zero.
  shotTypeTensor?: number;
  shotTypeIndex?: number;
  /// Whether a face is in frame. A nonzero faceLogit puts the value through a
  /// logistic curve first, as the hint slots do.
  faceTensor?: number;
  faceIndex?: number;
  faceLogit?: number;
  /// A small embedding, read from this index on, that similarity between two
  /// shots is measured on.
  embeddingTensor?: number;
  embeddingIndex?: number;
  embeddingCount?: number;
}

export interface GossPlan {
  durationUs: bigint;
  soundStartUs: bigint;
  tempoBpm: number;
  sound: number;
  soundId: number;
  cutCount: number;
  match: number;
  seed: number;
  /** Which template cut this, an index into the row templateAt walks. */
  templateIndex: number;
}

export function parseBeatGrid(buffer: ArrayBufferLike, ptr: number): GossBeatGrid {
  const v = new DataView(buffer, ptr, GOSS_BEAT_GRID_BYTES);
  return {
    tempoBpm: v.getFloat32(0, true),
    confidence: v.getFloat32(4, true),
    firstBeatUs: v.getBigInt64(8, true),
    beatPeriodUs: v.getBigInt64(16, true),
    durationUs: v.getBigInt64(24, true),
    beatCount: v.getUint32(32, true),
    beatsPerBar: v.getUint32(36, true),
    downbeatIndex: v.getUint32(40, true),
    sectionCount: v.getUint32(44, true),
  };
}

export function parseVibe(buffer: ArrayBufferLike, ptr: number): GossVibe {
  const v = new DataView(buffer, ptr, GOSS_VIBE_BYTES);
  return { energy: v.getFloat32(0, true), pace: v.getFloat32(4, true), brightness: v.getFloat32(8, true), warmth: v.getFloat32(12, true) };
}

export function parseShot(buffer: ArrayBufferLike, ptr: number): GossShot {
  const v = new DataView(buffer, ptr, GOSS_SHOT_BYTES);
  return {
    startUs: v.getBigInt64(0, true),
    endUs: v.getBigInt64(8, true),
    bestUs: v.getBigInt64(16, true),
    score: v.getFloat32(24, true),
    sharpness: v.getFloat32(28, true),
    motion: v.getFloat32(32, true),
    exposure: v.getFloat32(36, true),
    focusX: v.getFloat32(40, true),
    focusY: v.getFloat32(44, true),
  };
}

function readName(buffer: ArrayBufferLike, ptr: number, length: number): string {
  const bytes = new Uint8Array(buffer, ptr, length);
  let end = 0;
  while (end < length && bytes[end] !== 0) end += 1;
  return new TextDecoder().decode(bytes.subarray(0, end));
}

export function parseProjectClip(buffer: ArrayBufferLike, ptr: number): GossProjectClip {
  const v = new DataView(buffer, ptr, GOSS_PROJECT_CLIP_BYTES);
  const nameLen = v.getUint32(64, true);
  const mediaLen = v.getUint32(216, true);
  return {
    name: new TextDecoder().decode(new Uint8Array(buffer, ptr, nameLen)),
    kind: v.getUint32(68, true),
    sourceStartValue: v.getBigInt64(72, true),
    sourceEndValue: v.getBigInt64(80, true),
    sourceRate: v.getBigInt64(88, true),
    media: new TextDecoder().decode(new Uint8Array(buffer, ptr + 96, mediaLen)),
    mediaPresent: v.getUint32(220, true) !== 0,
  };
}

export function parseAutoCutFrame(buffer: ArrayBufferLike, ptr: number): GossAutoCutFrame {
  const v = new DataView(buffer, ptr, GOSS_AUTOCUT_FRAME_BYTES);
  const side = (valid: boolean, item: number, cut: number, sourceUs: bigint, rectAt: number, speedAt: number) =>
    valid
      ? {
          item,
          cut,
          sourceUs,
          rect: [
            v.getFloat32(rectAt, true),
            v.getFloat32(rectAt + 4, true),
            v.getFloat32(rectAt + 8, true),
            v.getFloat32(rectAt + 12, true),
          ] as [number, number, number, number],
          speed: v.getFloat32(speedAt, true),
        }
      : null;
  return {
    from: side(v.getUint32(0, true) !== 0, v.getUint32(8, true), v.getUint32(12, true), v.getBigInt64(24, true), 40, 72),
    to: side(v.getUint32(4, true) !== 0, v.getUint32(16, true), v.getUint32(20, true), v.getBigInt64(32, true), 56, 76),
    transition: v.getUint32(80, true),
    progress: v.getFloat32(84, true),
  };
}

export function parseEditTemplate(buffer: ArrayBufferLike, ptr: number): GossEditTemplate {
  const v = new DataView(buffer, ptr, GOSS_EDIT_TEMPLATE_BYTES);
  const cadenceLen = Math.min(v.getUint32(224, true), 16);
  const transitionLen = Math.min(v.getUint32(228, true), 8);
  const cadence: number[] = [];
  for (let i = 0; i < cadenceLen; i += 1) cadence.push(v.getFloat32(96 + i * 4, true));
  const transitions: number[] = [];
  const transitionBeats: number[] = [];
  for (let i = 0; i < transitionLen; i += 1) {
    transitions.push(v.getUint32(160 + i * 4, true));
    transitionBeats.push(v.getFloat32(192 + i * 4, true));
  }
  return {
    id: readName(buffer, ptr, 48),
    displayName: readName(buffer, ptr + 48, 48),
    cadence,
    transitions,
    transitionBeats,
    minClips: v.getUint32(232, true),
    maxClips: v.getUint32(236, true),
    photoMotion: v.getUint32(240, true),
    start: v.getUint32(244, true),
    motionAmount: v.getFloat32(248, true),
    speed: v.getFloat32(252, true),
    tempoMin: v.getFloat32(256, true),
    tempoMax: v.getFloat32(260, true),
    energyMin: v.getFloat32(264, true),
    energyMax: v.getFloat32(268, true),
    version: readName(buffer, ptr + 312, 16),
  };
}

export function parseEditItem(buffer: ArrayBufferLike, ptr: number): GossEditItem {
  const v = new DataView(buffer, ptr, GOSS_EDIT_ITEM_BYTES);
  return {
    sourceStartUs: v.getBigInt64(0, true),
    sourceEndUs: v.getBigInt64(8, true),
    bestUs: v.getBigInt64(16, true),
    kind: v.getUint32(24, true),
    score: v.getFloat32(28, true),
    focusX: v.getFloat32(32, true),
    focusY: v.getFloat32(36, true),
    look: parseVibe(buffer, ptr + 40),
    subject: [v.getFloat32(56, true), v.getFloat32(60, true), v.getFloat32(64, true), v.getFloat32(68, true)],
    shotType: v.getUint32(72, true),
    facePresent: v.getUint32(76, true) !== 0,
    embedding: Array.from({ length: Math.min(v.getUint32(336, true), GOSS_EDIT_EMBEDDING_LEN) }, (_, i) => v.getFloat32(80 + i * 4, true)),
  };
}

export function parseSoundDescriptor(buffer: ArrayBufferLike, ptr: number): GossSoundDescriptor {
  const v = new DataView(buffer, ptr, GOSS_SOUND_BYTES);
  return {
    grid: parseBeatGrid(buffer, ptr),
    firstSectionUs: v.getBigInt64(48, true),
    look: parseVibe(buffer, ptr + 56),
    id: v.getUint32(72, true),
    sectionsUs: Array.from({ length: Math.min(v.getUint32(336, true), GOSS_MAX_SECTIONS) }, (_, i) => v.getBigInt64(80 + i * 8, true)),
    phraseBars: v.getUint32(340, true),
    accent: Array.from({ length: Math.min(v.getUint32(856, true), GOSS_EDIT_MAX_ACCENT) }, (_, i) => v.getFloat32(344 + i * 4, true)),
  };
}

export function parseCut(buffer: ArrayBufferLike, ptr: number): GossCut {
  const v = new DataView(buffer, ptr, GOSS_CUT_BYTES);
  const rect = (at: number) => [v.getFloat32(at, true), v.getFloat32(at + 4, true), v.getFloat32(at + 8, true), v.getFloat32(at + 12, true)];
  return {
    sourceInUs: v.getBigInt64(0, true),
    sourceOutUs: v.getBigInt64(8, true),
    startUs: v.getBigInt64(16, true),
    endUs: v.getBigInt64(24, true),
    transitionUs: v.getBigInt64(32, true),
    item: v.getUint32(40, true),
    transition: v.getUint32(44, true),
    speed: v.getFloat32(48, true),
    fromRect: rect(56),
    toRect: rect(72),
    speedIn: v.getFloat32(88, true),
    speedOut: v.getFloat32(92, true),
    exposure: v.getFloat32(96, true),
    whiteBalance: v.getFloat32(100, true),
    gain: v.getFloat32(104, true),
    viaRect: Array.from({ length: Math.min(v.getUint32(236, true), GOSS_EDIT_MAX_VIA) }, (_, i) => rect(108 + i * 16)),
  };
}

/** A caption span on the finished reel's clock, naming the cut that carries
 * it. clipped is set where the cut's end cut the span short, so a host draws a
 * continuation rather than a sentence that stops mid-word. */
export function parseCaptionSpan(buffer: ArrayBufferLike, ptr: number): GossCaptionSpan {
  const v = new DataView(buffer, ptr, GOSS_AUTOCUT_CAPTION_SPAN_BYTES);
  const bytes = new Uint8Array(buffer, ptr, GOSS_AUTOCUT_CAPTION_SPAN_BYTES);
  const decoder = new TextDecoder();
  const textLen = Math.min(v.getUint32(216, true), GOSS_CAPTION_MAX_TEXT);
  const tagLen = Math.min(v.getUint32(240, true), GOSS_CAPTION_MAX_LANGUAGE);
  return {
    cut: v.getUint32(0, true),
    startUs: v.getBigInt64(8, true),
    endUs: v.getBigInt64(16, true),
    text: decoder.decode(bytes.subarray(24, 24 + textLen)),
    confidence: v.getFloat32(220, true),
    language: decoder.decode(bytes.subarray(224, 224 + tagLen)),
    clipped: v.getUint32(244, true) !== 0,
  };
}

export function parsePlan(buffer: ArrayBufferLike, ptr: number): GossPlan {
  const v = new DataView(buffer, ptr, GOSS_PLAN_BYTES);
  return {
    durationUs: v.getBigInt64(0, true),
    soundStartUs: v.getBigInt64(8, true),
    tempoBpm: v.getFloat32(16, true),
    sound: v.getUint32(20, true),
    soundId: v.getUint32(24, true),
    cutCount: v.getUint32(28, true),
    match: v.getFloat32(32, true),
    seed: v.getUint32(36, true),
    templateIndex: v.getUint32(40, true),
  };
}

/// One automatic edit. It holds what it measured until it is closed, so
/// asking for another template re-plans without touching a pixel again.
export class GossAutoCut {
  private closed = false;

  constructor(
    private mod: EngineModule,
    private engine: number,
    readonly handle: number,
  ) {}

  private alloc(bytes: number): number {
    return this.mod.ccall("goss_alloc", "number", ["number"], [bytes || 4]) as number;
  }

  private free(ptr: number, bytes: number): void {
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes || 4]);
  }

  /// Adds a still, measured as it arrives. Returns the item index, which is
  /// what a cut names and what a hint addresses.
  addPhoto(rgba: Uint8Array, width: number, height: number): number {
    const ptr = this.alloc(rgba.length);
    const outPtr = this.alloc(4);
    this.mod.HEAPU8.set(rgba, ptr);
    const status = this.mod.ccall(
      "goss_engine_autocut_add_photo",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.engine, this.handle, ptr, width, height, outPtr],
    );
    const item = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : -1;
    this.free(ptr, rgba.length);
    this.free(outPtr, 4);
    return item;
  }

  /// Opens a clip item; its frames go in through clipFrame in time order.
  addClip(): number {
    const outPtr = this.alloc(4);
    const status = this.mod.ccall(
      "goss_engine_autocut_add_clip",
      "number",
      ["number", "number", "number"],
      [this.engine, this.handle, outPtr],
    );
    const item = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : -1;
    this.free(outPtr, 4);
    return item;
  }

  /// Feeds one decoded frame of a clip item.
  clipFrame(item: number, rgba: Uint8Array, width: number, height: number, timestampUs: bigint): boolean {
    const ptr = this.alloc(rgba.length);
    this.mod.HEAPU8.set(rgba, ptr);
    const status = this.mod.ccall(
      "goss_engine_autocut_clip_frame",
      "number",
      ["number", "number", "number", "number", "number", "number", "bigint"],
      [this.engine, this.handle, item, ptr, width, height, timestampUs],
    );
    this.free(ptr, rgba.length);
    return status === 0;
  }

  /// Overrides what the engine measured, which is where a model's answer
  /// goes. A negative focus or score leaves that one as measured.
  setHint(item: number, focusX: number, focusY: number, score: number, look?: GossVibe): boolean {
    let lookPtr = 0;
    if (look) {
      lookPtr = this.alloc(GOSS_VIBE_BYTES);
      const v = new DataView(this.mod.HEAPU8.buffer, lookPtr, GOSS_VIBE_BYTES);
      v.setFloat32(0, look.energy, true);
      v.setFloat32(4, look.pace, true);
      v.setFloat32(8, look.brightness, true);
      v.setFloat32(12, look.warmth, true);
    }
    const status = this.mod.ccall(
      "goss_engine_autocut_set_hint",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.engine, this.handle, item, focusX, focusY, score, lookPtr],
    );
    if (lookPtr !== 0) this.free(lookPtr, GOSS_VIBE_BYTES);
    return status === 0;
  }

  /// Offers a track as raw samples, analysed on the spot.
  addSound(id: number, samples: Float32Array, sampleRate: number, channels: number): number {
    const frameCount = Math.floor(samples.length / Math.max(channels, 1));
    const bytes = samples.length * 4;
    const ptr = this.alloc(bytes);
    const outPtr = this.alloc(4);
    this.mod.HEAPF32.set(samples, ptr >> 2);
    const status = this.mod.ccall(
      "goss_engine_autocut_add_sound",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number"],
      [this.engine, this.handle, id, ptr, frameCount, sampleRate, channels, outPtr],
    );
    const index = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : -1;
    this.free(ptr, bytes);
    this.free(outPtr, 4);
    return index;
  }

  /// Offers a track as the descriptor analyzeSound produced, which is how a
  /// catalogue of thousands is ranked with no audio on the device.
  addSoundDescriptor(sound: GossSoundDescriptor): number {
    const ptr = this.alloc(GOSS_SOUND_BYTES);
    const outPtr = this.alloc(4);
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_SOUND_BYTES);
    v.setFloat32(0, sound.grid.tempoBpm, true);
    v.setFloat32(4, sound.grid.confidence, true);
    v.setBigInt64(8, sound.grid.firstBeatUs, true);
    v.setBigInt64(16, sound.grid.beatPeriodUs, true);
    v.setBigInt64(24, sound.grid.durationUs, true);
    v.setUint32(32, sound.grid.beatCount, true);
    v.setUint32(36, sound.grid.beatsPerBar, true);
    v.setUint32(40, sound.grid.downbeatIndex, true);
    v.setUint32(44, sound.grid.sectionCount, true);
    v.setBigInt64(48, sound.firstSectionUs, true);
    v.setFloat32(56, sound.look.energy, true);
    v.setFloat32(60, sound.look.pace, true);
    v.setFloat32(64, sound.look.brightness, true);
    v.setFloat32(68, sound.look.warmth, true);
    v.setUint32(72, sound.id, true);
    v.setUint32(76, 0, true);
    const status = this.mod.ccall(
      "goss_engine_autocut_add_sound_descriptor",
      "number",
      ["number", "number", "number", "number"],
      [this.engine, this.handle, ptr, outPtr],
    );
    const index = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : -1;
    this.free(ptr, GOSS_SOUND_BYTES);
    this.free(outPtr, 4);
    return index;
  }

  /// Reads back a track's descriptor, so a host caches what the engine worked
  /// out and never analyses that track again.
  soundAt(index: number): GossSoundDescriptor | null {
    const outPtr = this.alloc(GOSS_SOUND_BYTES);
    const status = this.mod.ccall(
      "goss_engine_autocut_sound_at",
      "number",
      ["number", "number", "number", "number"],
      [this.engine, this.handle, index, outPtr],
    );
    const out = status === 0 ? parseSoundDescriptor(this.mod.HEAPU8.buffer, outPtr) : null;
    this.free(outPtr, GOSS_SOUND_BYTES);
    return out;
  }

  /// Reads back what the engine measured for one item, hints included.
  itemAt(index: number): GossEditItem | null {
    const outPtr = this.alloc(GOSS_EDIT_ITEM_BYTES);
    const status = this.mod.ccall(
      "goss_engine_autocut_item_at",
      "number",
      ["number", "number", "number", "number"],
      [this.engine, this.handle, index, outPtr],
    );
    const out = status === 0 ? parseEditItem(this.mod.HEAPU8.buffer, outPtr) : null;
    this.free(outPtr, GOSS_EDIT_ITEM_BYTES);
    return out;
  }

  /// How many shots a clip item was found to hold. A photo item holds none.
  shotCount(item: number): number {
    const outPtr = this.alloc(4);
    const status = this.mod.ccall(
      "goss_engine_autocut_shot_count",
      "number",
      ["number", "number", "number", "number"],
      [this.engine, this.handle, item, outPtr],
    );
    const count = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : 0;
    this.free(outPtr, 4);
    return count;
  }

  /// One shot of a clip item, so an editor builds a shot list without
  /// planning a cut.
  shotAt(item: number, index: number): GossShot | null {
    const outPtr = this.alloc(GOSS_SHOT_BYTES);
    const status = this.mod.ccall(
      "goss_engine_autocut_shot_at",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.engine, this.handle, item, index, outPtr],
    );
    const out = status === 0 ? parseShot(this.mod.HEAPU8.buffer, outPtr) : null;
    this.free(outPtr, GOSS_SHOT_BYTES);
    return out;
  }

  /// Builds the edit. An empty template id lets the engine choose the
  /// template, and GOSS_AUTOCUT_NO_SOUND lets it choose the track.
  plan(templateId = "", soundIndex = GOSS_AUTOCUT_NO_SOUND, seed = 0): GossPlan | null {
    const idBytes = new TextEncoder().encode(templateId);
    const idPtr = this.alloc(idBytes.length);
    const outPtr = this.alloc(GOSS_PLAN_BYTES);
    if (idBytes.length > 0) this.mod.HEAPU8.set(idBytes, idPtr);
    const status = this.mod.ccall(
      "goss_engine_autocut_plan",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.engine, this.handle, idPtr, idBytes.length, soundIndex, seed, outPtr],
    );
    const out = status === 0 ? parsePlan(this.mod.HEAPU8.buffer, outPtr) : null;
    this.free(idPtr, idBytes.length);
    this.free(outPtr, GOSS_PLAN_BYTES);
    return out;
  }

  /// One cut of the plan the last call built.
  cutAt(index: number): GossCut | null {
    const outPtr = this.alloc(GOSS_CUT_BYTES);
    const status = this.mod.ccall(
      "goss_engine_autocut_cut_at",
      "number",
      ["number", "number", "number", "number"],
      [this.engine, this.handle, index, outPtr],
    );
    const out = status === 0 ? parseCut(this.mod.HEAPU8.buffer, outPtr) : null;
    this.free(outPtr, GOSS_CUT_BYTES);
    return out;
  }

  /// Every cut of the plan, in order.
  cuts(count: number): GossCut[] {
    const out: GossCut[] = [];
    for (let i = 0; i < count; i += 1) {
      const cut = this.cutAt(i);
      if (cut) out.push(cut);
    }
    return out;
  }

  /// Attaches a model that measures what the engine cannot: a learned
  /// aesthetic score, where a subject actually is, a tagger's read of the
  /// feel. It runs on every still added after this and on a clip's sharpest
  /// frame, writing only the hints the binding names.
  attachModel(model: Uint8Array, binding: GossAutoCutModel): boolean {
    const ptr = this.alloc(model.length);
    const bindPtr = this.alloc(GOSS_AUTOCUT_MODEL_BYTES);
    this.mod.HEAPU8.set(model, ptr);
    const v = new DataView(this.mod.HEAPU8.buffer, bindPtr, GOSS_AUTOCUT_MODEL_BYTES);
    for (let i = 0; i < GOSS_AUTOCUT_HINT_COUNT; i += 1) {
      v.setInt32(i * 4, binding.tensor[i] ?? -1, true);
      v.setInt32(28 + i * 4, binding.index[i] ?? 0, true);
      v.setInt32(56 + i * 4, binding.map?.[i] ?? 0, true);
    }
    v.setUint32(84, binding.inputRange ?? 0, true);
    v.setInt32(88, binding.threads ?? 1, true);
    for (let i = 0; i < 3; i += 1) {
      v.setFloat32(92 + i * 4, binding.inputMean?.[i] ?? 0, true);
      v.setFloat32(104 + i * 4, binding.inputStd?.[i] ?? 1, true);
    }
    // A slot left at zero would name tensor zero, so what a model does not
    // emit is written as -1 rather than left to the buffer.
    for (let i = 0; i < 4; i += 1) {
      v.setInt32(116 + i * 4, binding.subjectTensor?.[i] ?? -1, true);
      v.setInt32(132 + i * 4, binding.subjectIndex?.[i] ?? 0, true);
    }
    v.setInt32(148, binding.shotTypeTensor ?? -1, true);
    v.setInt32(152, binding.shotTypeIndex ?? 0, true);
    v.setInt32(156, binding.faceTensor ?? -1, true);
    v.setInt32(160, binding.faceIndex ?? 0, true);
    v.setInt32(164, binding.faceLogit ?? 0, true);
    v.setInt32(168, binding.embeddingTensor ?? -1, true);
    v.setInt32(172, binding.embeddingIndex ?? 0, true);
    v.setUint32(176, binding.embeddingCount ?? 0, true);
    v.setUint32(180, 0, true);
    const status = this.mod.ccall(
      "goss_engine_autocut_attach_model",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.engine, this.handle, ptr, model.length, bindPtr],
    );
    this.free(ptr, model.length);
    this.free(bindPtr, GOSS_AUTOCUT_MODEL_BYTES);
    return status === 0;
  }

  /// Gives one item the richer read a learned pass would otherwise fill: the
  /// subject box, the shot type, whether a face is in frame, and the embedding
  /// similarity between shots is measured on.
  setShotHint(item: number, subject: number[], shotType = 0, facePresent = false, embedding: number[] = []): boolean {
    const ptr = this.alloc(GOSS_AUTOCUT_SHOT_HINT_BYTES);
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_AUTOCUT_SHOT_HINT_BYTES);
    for (let i = 0; i < 4; i += 1) v.setFloat32(i * 4, subject[i] ?? (i < 2 ? 0 : 1), true);
    v.setUint32(16, shotType, true);
    v.setUint32(20, facePresent ? 1 : 0, true);
    const used = Math.min(embedding.length, GOSS_EDIT_EMBEDDING_LEN);
    for (let i = 0; i < GOSS_EDIT_EMBEDDING_LEN; i += 1) v.setFloat32(24 + i * 4, embedding[i] ?? 0, true);
    v.setUint32(280, used, true);
    v.setUint32(284, 0, true);
    const status = this.mod.ccall(
      "goss_engine_autocut_set_shot_hint",
      "number",
      ["number", "number", "number", "number"],
      [this.engine, this.handle, item, ptr],
    );
    this.free(ptr, GOSS_AUTOCUT_SHOT_HINT_BYTES);
    return status === 0;
  }

  /// Attaches a recogniser that hears a clip's own sound, with the dictionary
  /// its classes name, one token a line and the blank left out. What it says is
  /// decoded and placed as caption spans; a host that already has a recogniser
  /// calls addCaption instead.
  attachRecognizer(model: Uint8Array, dictionary: string, binding: GossAutoCutRecognizer): boolean {
    const tokens = new TextEncoder().encode(dictionary);
    const modelPtr = this.alloc(model.length);
    const dictPtr = this.alloc(Math.max(tokens.length, 1));
    const bindPtr = this.alloc(GOSS_AUTOCUT_RECOGNIZER_BYTES);
    this.mod.HEAPU8.set(model, modelPtr);
    this.mod.HEAPU8.set(tokens, dictPtr);
    const v = new DataView(this.mod.HEAPU8.buffer, bindPtr, GOSS_AUTOCUT_RECOGNIZER_BYTES);
    v.setInt32(0, binding.logitsTensor ?? -1, true);
    v.setUint32(4, binding.classCount ?? 0, true);
    v.setUint32(8, binding.timeSteps ?? 0, true);
    v.setUint32(12, binding.sampleRate ?? 16000, true);
    v.setUint32(16, binding.windowSamples ?? 16000, true);
    v.setUint32(20, binding.hopSamples ?? 8000, true);
    v.setUint32(24, 0, true);
    const status = this.mod.ccall(
      "goss_engine_autocut_attach_recognizer",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.engine, this.handle, modelPtr, model.length, dictPtr, tokens.length, bindPtr],
    );
    this.free(modelPtr, model.length);
    this.free(dictPtr, Math.max(tokens.length, 1));
    this.free(bindPtr, GOSS_AUTOCUT_RECOGNIZER_BYTES);
    return status === 0;
  }

  /// Attaches the second graph of a recogniser that ships in two: a frontend
  /// over the waveform and a head that answers the class scores.
  attachRecognizerHead(model: Uint8Array): boolean {
    const ptr = this.alloc(model.length);
    this.mod.HEAPU8.set(model, ptr);
    const status = this.mod.ccall(
      "goss_engine_autocut_attach_recognizer_head",
      "number",
      ["number", "number", "number", "number"],
      [this.engine, this.handle, ptr, model.length],
    );
    this.free(ptr, model.length);
    return status === 0;
  }

  /// Attaches a translator over the recogniser already attached: a decoder
  /// model and the tokens it emits, one a line. Each window the recogniser
  /// hears is then written in the translator's language, and the two
  /// confidences compound.
  attachTranslator(model: Uint8Array, tokens: string, binding: GossAutoCutTranslator): boolean {
    const vocab = new TextEncoder().encode(tokens);
    const tag = new TextEncoder().encode(binding.language ?? "").subarray(0, GOSS_CAPTION_MAX_LANGUAGE);
    const modelPtr = this.alloc(model.length);
    const tokenPtr = this.alloc(Math.max(vocab.length, 1));
    const bindPtr = this.alloc(GOSS_AUTOCUT_TRANSLATOR_BYTES);
    this.mod.HEAPU8.set(model, modelPtr);
    this.mod.HEAPU8.set(vocab, tokenPtr);
    this.mod.HEAPU8.fill(0, bindPtr, bindPtr + GOSS_AUTOCUT_TRANSLATOR_BYTES);
    const v = new DataView(this.mod.HEAPU8.buffer, bindPtr, GOSS_AUTOCUT_TRANSLATOR_BYTES);
    v.setInt32(0, binding.memoryTensor, true);
    v.setUint32(4, binding.bos ?? 0, true);
    v.setUint32(8, binding.eos ?? 0, true);
    v.setUint32(12, binding.maxTokens ?? 64, true);
    v.setFloat32(16, binding.confidence ?? 1, true);
    this.mod.HEAPU8.set(tag, bindPtr + 20);
    v.setUint32(36, tag.length, true);
    v.setUint32(40, 0, true);
    const status = this.mod.ccall(
      "goss_engine_autocut_attach_translator",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.engine, this.handle, modelPtr, model.length, tokenPtr, vocab.length, bindPtr],
    );
    this.free(modelPtr, model.length);
    this.free(tokenPtr, Math.max(vocab.length, 1));
    this.free(bindPtr, GOSS_AUTOCUT_TRANSLATOR_BYTES);
    return status === 0;
  }

  /// Feeds one item's own sound, in whatever pieces a host has it.
  clipAudio(item: number, samples: Float32Array, sampleRate: number, channels: number): boolean {
    const bytes = samples.length * 4;
    const ptr = this.alloc(bytes);
    this.mod.HEAPU8.set(new Uint8Array(samples.buffer, samples.byteOffset, bytes), ptr);
    const frames = Math.floor(samples.length / Math.max(channels, 1));
    const status = this.mod.ccall(
      "goss_engine_autocut_clip_audio",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.engine, this.handle, item, ptr, frames, sampleRate, channels],
    );
    this.free(ptr, bytes);
    return status === 0;
  }

  /// Declares what a caption must clear before it is drawn: the recogniser's
  /// own confidence compounded with a translator's, and the languages this
  /// deployment has measured itself against. An empty list takes any tag,
  /// which is honest and is not the same as having measured one.
  requireCaption(floor: number, languages: string[] = []): boolean {
    if (languages.length === 0) {
      return this.mod.ccall(
        "goss_engine_autocut_require_caption",
        "number",
        ["number", "number", "number", "number", "number"],
        [this.engine, this.handle, floor, 0, 0],
      ) === 0;
    }
    const bytes = new TextEncoder().encode(languages.join(","));
    const ptr = this.alloc(bytes.length);
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_engine_autocut_require_caption",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.engine, this.handle, floor, ptr, bytes.length],
    );
    this.free(ptr, bytes.length);
    return status === 0;
  }

  /// Adds what a recogniser heard against one item, on that item's own clock.
  /// A translation confidence above zero says the text is a translator's, and
  /// the two compound.
  addCaption(item: number, startUs: bigint, endUs: bigint, text: string, confidence: number, language = "", translation = 0): boolean {
    const said = new TextEncoder().encode(text).subarray(0, GOSS_CAPTION_MAX_TEXT);
    const tag = new TextEncoder().encode(language).subarray(0, GOSS_CAPTION_MAX_LANGUAGE);
    const ptr = this.alloc(GOSS_AUTOCUT_CAPTION_BYTES);
    this.mod.HEAPU8.fill(0, ptr, ptr + GOSS_AUTOCUT_CAPTION_BYTES);
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_AUTOCUT_CAPTION_BYTES);
    v.setUint32(0, item, true);
    v.setBigInt64(8, startUs, true);
    v.setBigInt64(16, endUs, true);
    this.mod.HEAPU8.set(said, ptr + 24);
    v.setUint32(216, said.length, true);
    v.setFloat32(220, confidence, true);
    this.mod.HEAPU8.set(tag, ptr + 224);
    v.setUint32(240, tag.length, true);
    v.setFloat32(244, translation, true);
    const status = this.mod.ccall(
      "goss_engine_autocut_add_caption",
      "number",
      ["number", "number", "number"],
      [this.engine, this.handle, ptr],
    );
    this.free(ptr, GOSS_AUTOCUT_CAPTION_BYTES);
    return status === 0;
  }

  /// The caption spans the plan placed, each on the reel's own clock and
  /// naming the cut it belongs to.
  captions(): GossCaptionSpan[] {
    const countPtr = this.alloc(4);
    const sized = this.mod.ccall(
      "goss_engine_autocut_captions",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.engine, this.handle, 0, 0, countPtr],
    );
    const total = sized === 0 ? new DataView(this.mod.HEAPU8.buffer, countPtr, 4).getUint32(0, true) : 0;
    const out: GossCaptionSpan[] = [];
    if (total > 0) {
      const bytes = total * GOSS_AUTOCUT_CAPTION_SPAN_BYTES;
      const ptr = this.alloc(bytes);
      const status = this.mod.ccall(
        "goss_engine_autocut_captions",
        "number",
        ["number", "number", "number", "number", "number"],
        [this.engine, this.handle, ptr, total, countPtr],
      );
      if (status === 0) {
        for (let i = 0; i < total; i += 1) {
          out.push(parseCaptionSpan(this.mod.HEAPU8.buffer, ptr + i * GOSS_AUTOCUT_CAPTION_SPAN_BYTES));
        }
      }
      this.free(ptr, bytes);
    }
    this.free(countPtr, 4);
    return out;
  }

  /// The plan last built, written as a lens the engine draws itself: one
  /// sprite per cut reads the host source named `<prefix><item>`, and the
  /// lens's own `reel` timer ramps each cut in at its time. Define and feed
  /// those sources, then activate the lens.
  /// The plan as an OpenTimelineIO document, with the count of what the
  /// vocabulary could not carry.
  timeline(sourcePrefix = "item"): { document: string; losses: number } | null {
    const prefix = new TextEncoder().encode(sourcePrefix);
    const prefixPtr = this.alloc(prefix.length);
    this.mod.HEAPU8.set(prefix, prefixPtr);
    const lenPtr = this.alloc(4);
    const lossPtr = this.alloc(4);
    const signature = ["number", "number", "number", "number", "number", "number", "number", "number"];
    const sized = this.mod.ccall("goss_engine_autocut_to_otio", "number", signature, [this.engine, this.handle, prefixPtr, prefix.length, 0, 0, lenPtr, lossPtr]);
    const needed = sized === 0 ? new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true) : 0;
    let result: { document: string; losses: number } | null = null;
    if (needed > 0) {
      const outPtr = this.alloc(needed);
      if (this.mod.ccall("goss_engine_autocut_to_otio", "number", signature, [this.engine, this.handle, prefixPtr, prefix.length, outPtr, needed, lenPtr, lossPtr]) === 0) {
        result = {
          document: new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed)),
          losses: new DataView(this.mod.HEAPU8.buffer, lossPtr, 4).getUint32(0, true),
        };
      }
      this.free(outPtr, needed);
    }
    this.free(prefixPtr, prefix.length);
    this.free(lenPtr, 4);
    this.free(lossPtr, 4);
    return result;
  }

  /// Compares one reading to a threshold, or abstains. 0 below, 1 above,
  /// 2 abstain; a reading nothing measured always abstains.
  readingDecide(score: number, calibrated: boolean, threshold: number): number {
    return this.mod.ccall("goss_reading_decide", "number", ["number", "number", "number"], [score, calibrated ? 1 : 0, threshold]) >>> 0;
  }

  /// A whole RGBA8 frame moved between colour spaces and transfer functions,
  /// alpha carried untouched.
  colorConvertFrame(fromSpace: number, fromTransfer: number, toSpace: number, toTransfer: number, toneMapPeak: number, width: number, height: number, rgba: Uint8Array): Uint8Array | null {
    const count = width * height * 4;
    if (count === 0 || rgba.length !== count) return null;
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count]) as number;
    this.mod.HEAPU8.set(rgba, inPtr);
    const status = this.mod.ccall(
      "goss_color_convert_frame",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number"],
      [fromSpace, fromTransfer, toSpace, toTransfer, toneMapPeak, width, height, inPtr, outPtr],
    );
    const out = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + count)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, count]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, count]);
    return out;
  }

  /// A subsampled chroma plane read back at full resolution, at the siting the
  /// standard states.
  colorUpsampleChroma(width: number, height: number, sampling: number, siting: number, plane: Uint8Array): Uint8Array | null {
    const full = width * height;
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [plane.length || 4]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [full]) as number;
    this.mod.HEAPU8.set(plane, inPtr);
    const status = this.mod.ccall(
      "goss_color_upsample_chroma",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [width, height, sampling, siting, inPtr, outPtr],
    );
    const out = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + full)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, plane.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, full]);
    return out;
  }

  /// A chroma plane written at its subsampled size.
  colorDownsampleChroma(width: number, height: number, sampling: number, plane: Uint8Array): Uint8Array | null {
    const planeWidth = sampling === 0 ? width : Math.ceil(width / 2);
    const planeHeight = sampling === 2 ? Math.ceil(height / 2) : height;
    const needed = planeWidth * planeHeight;
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [plane.length || 4]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
    this.mod.HEAPU8.set(plane, inPtr);
    const status = this.mod.ccall(
      "goss_color_downsample_chroma",
      "number",
      ["number", "number", "number", "number", "number"],
      [width, height, sampling, inPtr, outPtr],
    );
    const out = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + needed)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, plane.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    return out;
  }

  /// A frame drawn the way it is meant to be seen, by the arrangement a file
  /// carries. A quarter turn swaps the frame's own axes.
  colorOrientFrame(width: number, height: number, orientation: number, rgba: Uint8Array): { pixels: Uint8Array; width: number; height: number } | null {
    const sizePtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    const sized = this.mod.ccall(
      "goss_color_orient_frame",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [width, height, orientation, 0, 0, sizePtr, sizePtr + 4],
    );
    const sizes = new DataView(this.mod.HEAPU8.buffer, sizePtr, 8);
    const outWidth = sizes.getUint32(0, true);
    const outHeight = sizes.getUint32(4, true);
    if (sized !== 0 || outWidth === 0) {
      this.mod.ccall("goss_free", null, ["number", "number"], [sizePtr, 8]);
      return null;
    }
    const count = outWidth * outHeight * 4;
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count]) as number;
    this.mod.HEAPU8.set(rgba, inPtr);
    const status = this.mod.ccall(
      "goss_color_orient_frame",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [width, height, orientation, inPtr, outPtr, sizePtr, sizePtr + 4],
    );
    const pixels = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + count)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, count]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, count]);
    this.mod.ccall("goss_free", null, ["number", "number"], [sizePtr, 8]);
    return pixels ? { pixels, width: outWidth, height: outHeight } : null;
  }

  /// One RGB triple moved between colour spaces and transfer functions
  /// through linear light. Values are 0..1 and clamped to the destination.
  colorConvert(fromSpace: number, fromTransfer: number, toSpace: number, toTransfer: number, rgb: number[]): number[] | null {
    if (rgb.length !== 3) return null;
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    new Float32Array(this.mod.HEAPU8.buffer, inPtr, 3).set(rgb);
    const status = this.mod.ccall(
      "goss_color_convert",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [fromSpace, fromTransfer, toSpace, toTransfer, inPtr, outPtr],
    );
    const out = status === 0 ? Array.from(new Float32Array(this.mod.HEAPU8.buffer, outPtr, 3)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, 12]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 12]);
    return out;
  }

  /// Joins two defined sources at the head of the composite: the frame draws
  /// as the transition says instead of as a layout.
  setJoin(session: number, from: string, to: string, transition: number, progress: number): boolean {
    const fromBytes = new TextEncoder().encode(from);
    const toBytes = new TextEncoder().encode(to);
    const fromPtr = this.alloc(fromBytes.length || 4);
    const toPtr = this.alloc(toBytes.length || 4);
    this.mod.HEAPU8.set(fromBytes, fromPtr);
    this.mod.HEAPU8.set(toBytes, toPtr);
    const status = this.mod.ccall(
      "goss_session_set_join",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [session, fromPtr, fromBytes.length, toPtr, toBytes.length, transition, progress],
    );
    this.free(fromPtr, fromBytes.length || 4);
    this.free(toPtr, toBytes.length || 4);
    return status === 0;
  }

  /// What each side of a join reads and wears: its own rectangle, exposure in
  /// stops and white balance.
  setJoinLayers(session: number, fromRect: number[] | null, toRect: number[] | null, fromExposure: number, fromWhiteBalance: number, toExposure: number, toWhiteBalance: number): boolean {
    const fromPtr = fromRect ? this.alloc(16) : 0;
    const toPtr = toRect ? this.alloc(16) : 0;
    if (fromRect) new Float32Array(this.mod.HEAPU8.buffer, fromPtr, 4).set(fromRect.slice(0, 4));
    if (toRect) new Float32Array(this.mod.HEAPU8.buffer, toPtr, 4).set(toRect.slice(0, 4));
    const status = this.mod.ccall(
      "goss_session_set_join_layers",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [session, fromPtr, toPtr, fromExposure, fromWhiteBalance, toExposure, toWhiteBalance],
    );
    if (fromRect) this.free(fromPtr, 16);
    if (toRect) this.free(toPtr, 16);
    return status === 0;
  }

  /// Draws the join through one of the imported transitions, with the knob its
  /// author declared. The id is one-based in import order, and zero goes back
  /// to the registry's own drawing.
  setJoinImport(session: number, importId: number, knob: number[] | null): boolean {
    const knobPtr = knob ? this.alloc(16) : 0;
    if (knob) new Float32Array(this.mod.HEAPU8.buffer, knobPtr, 4).set(knob.slice(0, 4));
    const status = this.mod.ccall(
      "goss_session_set_join_import",
      "number",
      ["number", "number", "number"],
      [session, importId >>> 0, knobPtr],
    );
    if (knob) this.free(knobPtr, 16);
    return status === 0;
  }

  /// Binds a defined source as the texture an imported transition named for
  /// itself. An empty name unbinds it.
  setJoinTexture(session: number, name: string): boolean {
    const bytes = new TextEncoder().encode(name);
    const ptr = bytes.length > 0 ? this.alloc(bytes.length) : 0;
    if (bytes.length > 0) this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_session_set_join_texture",
      "number",
      ["number", "number", "number"],
      [session, ptr, bytes.length],
    );
    if (bytes.length > 0) this.free(ptr, bytes.length);
    return status === 0;
  }

  /// Ends the join, so the composite goes back to its layout.
  clearJoin(session: number): void {
    this.mod.ccall("goss_session_clear_join", null, ["number"], [session]);
  }

  /// One frame of a join composed on the CPU, as RGBA8. Either side may be
  /// null, which is what the ends of a join look like.
  compositeJoin(transition: number, progress: number, width: number, height: number, from: Uint8Array | null, to: Uint8Array | null): Uint8Array | null {
    const count = width * height * 4;
    if (count === 0) return null;
    const fromPtr = from ? this.alloc(count) : 0;
    const toPtr = to ? this.alloc(count) : 0;
    const outPtr = this.alloc(count);
    if (from) this.mod.HEAPU8.set(from, fromPtr);
    if (to) this.mod.HEAPU8.set(to, toPtr);
    const status = this.mod.ccall(
      "goss_composite_join",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [transition, progress, width, height, fromPtr, toPtr, outPtr],
    );
    const out = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + count)) : null;
    if (from) this.free(fromPtr, count);
    if (to) this.free(toPtr, count);
    this.free(outPtr, count);
    return out;
  }

  /// One source colour over one backdrop colour, by the W3C compositing and
  /// blending formulas. Colours are non-premultiplied RGBA in 0..1.
  compositeBlend(mode: number, backdrop: number[], source: number[]): number[] | null {
    if (backdrop.length !== 4 || source.length !== 4) return null;
    const bPtr = this.alloc(16);
    const sPtr = this.alloc(16);
    const oPtr = this.alloc(16);
    new Float32Array(this.mod.HEAPU8.buffer, bPtr, 4).set(backdrop);
    new Float32Array(this.mod.HEAPU8.buffer, sPtr, 4).set(source);
    const status = this.mod.ccall(
      "goss_composite_blend",
      "number",
      ["number", "number", "number", "number"],
      [mode, bPtr, sPtr, oPtr],
    );
    const out = status === 0 ? Array.from(new Float32Array(this.mod.HEAPU8.buffer, oPtr, 4)) : null;
    this.free(bPtr, 16);
    this.free(sPtr, 16);
    this.free(oPtr, 16);
    return out;
  }

  /// One frame of an offline export from rendered pixels and the timestamp it
  /// belongs at. A stride of zero means tightly packed.
  recordingSubmitRgba(rgba: Uint8Array, stride: number, timestampUs: bigint): boolean {
    if (rgba.length === 0) return false;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [rgba.length]) as number;
    this.mod.HEAPU8.set(rgba, ptr);
    const status = this.mod.ccall(
      "goss_engine_recording_submit_rgba",
      "number",
      ["number", "number", "number", "bigint"],
      [this.handle, ptr, stride, timestampUs],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, rgba.length]);
    return status === 0;
  }

  /// How much of a material document this engine draws: nodes held, nodes
  /// mapped onto a node this engine has, and nodes not.
  /// Whether a package is the one its author signed, which is what a host asks
  /// before anything inside it runs.
  verifyPackage(bytes: Uint8Array, publicKey: Uint8Array, signature: Uint8Array): boolean {
    const dataPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const keyPtr = this.mod.ccall("goss_alloc", "number", ["number"], [publicKey.length || 4]) as number;
    const sigPtr = this.mod.ccall("goss_alloc", "number", ["number"], [signature.length || 4]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.HEAPU8.set(bytes, dataPtr);
    this.mod.HEAPU8.set(publicKey, keyPtr);
    this.mod.HEAPU8.set(signature, sigPtr);
    const status = this.mod.ccall(
      "goss_lens_verify_package",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [dataPtr, bytes.length, keyPtr, publicKey.length, sigPtr, signature.length, outPtr],
    );
    const verified = status === 0 && new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) !== 0;
    this.mod.ccall("goss_free", null, ["number", "number"], [dataPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [keyPtr, publicKey.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [sigPtr, signature.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return verified;
  }

  /// A drawing drawn: every shape it carries, placed by the view box into the
  /// pixels asked for, in its own colour or the gradient it names.
  renderDrawing(document: string, width: number, height: number): Uint8Array | null {
    const bytes = new TextEncoder().encode(document);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const count = width * height * 4;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count || 4]) as number;
    const status = this.mod.ccall(
      "goss_svg_render",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, width, height, outPtr],
    );
    const out = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + count)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, count || 4]);
    return out;
  }

  /// One frame of an animation document, drawn: every shape layer live at that
  /// frame, through its own transform, in the colour its author gave.
  renderAnimationFrame(document: string, frame: number, width: number, height: number): Uint8Array | null {
    const bytes = new TextEncoder().encode(document);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const count = width * height * 4;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count || 4]) as number;
    const status = this.mod.ccall(
      "goss_lottie_render_frame",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, frame, width, height, outPtr],
    );
    const out = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + count)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, count || 4]);
    return out;
  }

  /// How many animations a dotLottie archive carries, and one of them as the
  /// document it is.
  lottieArchiveCount(bytes: Uint8Array): number | null {
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall("goss_lottie_archive_count", "number", ["number", "number", "number"], [inPtr, bytes.length, outPtr]);
    const count = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return count;
  }

  lottieArchiveAnimation(bytes: Uint8Array, index: number): string | null {
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    let json: string | null = null;
    if (this.mod.ccall("goss_lottie_archive_animation", "number", ["number", "number", "number", "number", "number", "number", "number"], [this.handle, inPtr, bytes.length, index, 0, 0, lenPtr]) === 0) {
      const needed = new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed || 4]) as number;
      if (this.mod.ccall("goss_lottie_archive_animation", "number", ["number", "number", "number", "number", "number", "number", "number"], [this.handle, inPtr, bytes.length, index, outPtr, needed, lenPtr]) === 0) {
        json = new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed));
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed || 4]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    return json;
  }

  /// The garment in one picture drawn onto the person in another, through the
  /// learned transfer. Every picture is the same size, straight RGBA.
  wardrobeTransfer(model: Uint8Array, wearer: Uint8Array, garment: Uint8Array, garmentMask: Uint8Array, width: number, height: number, occluder?: Uint8Array): Uint8Array | null {
    const count = width * height * 4;
    const ptrs = [model.length, count, count, count, count, count].map((size) => this.mod.ccall("goss_alloc", "number", ["number"], [size || 4]) as number);
    this.mod.HEAPU8.set(model, ptrs[0]);
    this.mod.HEAPU8.set(wearer, ptrs[1]);
    this.mod.HEAPU8.set(garment, ptrs[2]);
    this.mod.HEAPU8.set(garmentMask, ptrs[3]);
    if (occluder) this.mod.HEAPU8.set(occluder, ptrs[5]);
    const status = this.mod.ccall(
      "goss_wardrobe_transfer",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, ptrs[0], model.length, ptrs[1], ptrs[2], ptrs[3], occluder ? ptrs[5] : 0, width, height, ptrs[4]],
    ) as number;
    const out = status === 0 ? this.mod.HEAPU8.slice(ptrs[4], ptrs[4] + count) : null;
    for (const [at, size] of [[0, model.length], [1, count], [2, count], [3, count], [4, count], [5, count]] as const) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptrs[at], size || 4]);
    }
    return out;
  }

  /// A colour decision list read into the slopes, offsets and powers it
  /// carries plus its saturation, and a count of what this engine has no
  /// place for.
  readGrade(document: string): { slope: Float32Array; offset: Float32Array; power: Float32Array; saturation: number; unsupported: number } | null {
    const bytes = new TextEncoder().encode(document);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [44]) as number;
    const status = this.mod.ccall(
      "goss_grade_cdl_read",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, outPtr, outPtr + 12, outPtr + 24, outPtr + 36, outPtr + 40],
    ) as number;
    const view = new DataView(this.mod.HEAPU8.buffer, outPtr, 44);
    const held = status === 0
      ? {
          slope: new Float32Array([view.getFloat32(0, true), view.getFloat32(4, true), view.getFloat32(8, true)]),
          offset: new Float32Array([view.getFloat32(12, true), view.getFloat32(16, true), view.getFloat32(20, true)]),
          power: new Float32Array([view.getFloat32(24, true), view.getFloat32(28, true), view.getFloat32(32, true)]),
          saturation: view.getFloat32(36, true),
          unsupported: view.getUint32(40, true),
        }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 44]);
    return held;
  }

  /// The same grade written back as the published document.
  writeGrade(slope: ArrayLike<number>, offset: ArrayLike<number>, power: ArrayLike<number>, saturation: number): string | null {
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [36]) as number;
    const held = new Float32Array(9);
    for (let i = 0; i < 3; i += 1) {
      held[i] = slope[i];
      held[3 + i] = offset[i];
      held[6 + i] = power[i];
    }
    this.mod.HEAPU8.set(new Uint8Array(held.buffer), inPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const sized = this.mod.ccall(
      "goss_grade_cdl_write",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, inPtr + 12, inPtr + 24, saturation, 0, 0, lenPtr],
    ) as number;
    const needed = sized === 0 ? new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true) : 0;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed || 4]) as number;
    const status = this.mod.ccall(
      "goss_grade_cdl_write",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, inPtr + 12, inPtr + 24, saturation, outPtr, needed, lenPtr],
    ) as number;
    const text = status === 0 ? new TextDecoder().decode(this.mod.HEAPU8.slice(outPtr, outPtr + needed)) : null;
    for (const [ptr, size] of [[inPtr, 36], [lenPtr, 4], [outPtr, needed || 4]] as const) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
    }
    return text;
  }

  /// One colour through a grade, in the published order.
  applyGrade(slope: ArrayLike<number>, offset: ArrayLike<number>, power: ArrayLike<number>, saturation: number, rgb: ArrayLike<number>): Float32Array | null {
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [48]) as number;
    const held = new Float32Array(12);
    for (let i = 0; i < 3; i += 1) {
      held[i] = slope[i];
      held[3 + i] = offset[i];
      held[6 + i] = power[i];
      held[9 + i] = rgb[i];
    }
    this.mod.HEAPU8.set(new Uint8Array(held.buffer), inPtr);
    const status = this.mod.ccall(
      "goss_grade_cdl_apply",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [inPtr, inPtr + 12, inPtr + 24, saturation, inPtr + 36, inPtr + 36],
    ) as number;
    const out = status === 0 ? new Float32Array(this.mod.HEAPU8.buffer.slice(inPtr + 36, inPtr + 48)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, 48]);
    return out;
  }

  /// A colour through a published look-up document.
  applyLookDocument(document: string, rgb: ArrayLike<number>): Float32Array | null {
    const bytes = new TextEncoder().encode(document);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const colourPtr = this.mod.ccall("goss_alloc", "number", ["number"], [24]) as number;
    this.mod.HEAPU8.set(new Uint8Array(new Float32Array([rgb[0], rgb[1], rgb[2]]).buffer), colourPtr);
    const status = this.mod.ccall(
      "goss_grade_clf_apply",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, colourPtr, colourPtr + 12, 0],
    ) as number;
    const out = status === 0 ? new Float32Array(this.mod.HEAPU8.buffer.slice(colourPtr + 12, colourPtr + 24)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [colourPtr, 24]);
    return out;
  }

  /// A colour from one space of a published colour configuration to another, the files it
  /// names handed in by name. Null when a space is not in the configuration.
  applyColorConfig(config: string, src: string, dst: string, references: Record<string, string>, rgb: ArrayLike<number>): Float32Array | null {
    const enc = new TextEncoder();
    const bytes = enc.encode(config);
    const srcBytes = enc.encode(src);
    const dstBytes = enc.encode(dst);
    const names = Object.keys(references);
    if (names.length > 256) return null;
    const freed: Array<[number, number]> = [];
    const alloc = (size: number): number => {
      const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [size || 4]) as number;
      freed.push([ptr, size || 4]);
      return ptr;
    };
    const put = (data: Uint8Array): number => {
      const ptr = alloc(data.length);
      this.mod.HEAPU8.set(data, ptr);
      return ptr;
    };
    const inPtr = put(bytes);
    const srcPtr = put(srcBytes);
    const dstPtr = put(dstBytes);
    const pathsPtr = alloc(names.length * 4);
    const docsPtr = alloc(names.length * 4);
    const lensPtr = alloc(names.length * 4);
    names.forEach((name, i) => {
      const d = enc.encode(references[name]!);
      this.mod.HEAPU32[(pathsPtr >> 2) + i] = put(enc.encode(name + "\0"));
      this.mod.HEAPU32[(docsPtr >> 2) + i] = put(d);
      this.mod.HEAPU32[(lensPtr >> 2) + i] = d.length;
    });
    const colourPtr = alloc(24);
    this.mod.HEAPU8.set(new Uint8Array(new Float32Array([rgb[0], rgb[1], rgb[2]]).buffer), colourPtr);
    const status = this.mod.ccall(
      "goss_grade_config_apply",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, srcPtr, srcBytes.length, dstPtr, dstBytes.length, pathsPtr, docsPtr, lensPtr, names.length, colourPtr, colourPtr + 12, 0],
    ) as number;
    const out = status === 0 ? new Float32Array(this.mod.HEAPU8.buffer.slice(colourPtr + 12, colourPtr + 24)) : null;
    for (const [ptr, size] of freed) this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
    return out;
  }

  /// A colour through a published look-up document whose references the host resolved,
  /// each path the document names paired with the document it names.
  applyLookDocumentWith(document: string, references: Record<string, string>, rgb: ArrayLike<number>): Float32Array | null {
    const enc = new TextEncoder();
    const bytes = enc.encode(document);
    const names = Object.keys(references);
    if (names.length > 256) return null;
    const freed: Array<[number, number]> = [];
    const alloc = (size: number): number => {
      const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [size || 4]) as number;
      freed.push([ptr, size || 4]);
      return ptr;
    };
    const inPtr = alloc(bytes.length);
    this.mod.HEAPU8.set(bytes, inPtr);
    const pathsPtr = alloc(names.length * 4);
    const docsPtr = alloc(names.length * 4);
    const lensPtr = alloc(names.length * 4);
    names.forEach((name, i) => {
      const n = enc.encode(name + "\0");
      const d = enc.encode(references[name]!);
      const nPtr = alloc(n.length);
      const dPtr = alloc(d.length);
      this.mod.HEAPU8.set(n, nPtr);
      this.mod.HEAPU8.set(d, dPtr);
      this.mod.HEAPU32[(pathsPtr >> 2) + i] = nPtr;
      this.mod.HEAPU32[(docsPtr >> 2) + i] = dPtr;
      this.mod.HEAPU32[(lensPtr >> 2) + i] = d.length;
    });
    const colourPtr = alloc(24);
    this.mod.HEAPU8.set(new Uint8Array(new Float32Array([rgb[0], rgb[1], rgb[2]]).buffer), colourPtr);
    const status = this.mod.ccall(
      "goss_grade_clf_apply_with",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, pathsPtr, docsPtr, lensPtr, names.length, colourPtr, colourPtr + 12, 0],
    ) as number;
    const out = status === 0 ? new Float32Array(this.mod.HEAPU8.buffer.slice(colourPtr + 12, colourPtr + 24)) : null;
    for (const [ptr, size] of freed) this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
    return out;
  }

  /// A colour through the ACES reference gamut compression, or back out of it; seven
  /// parameters, thresholds, limits and the power, or none for the published ones.
  compressGamut(rgb: ArrayLike<number>, params?: ArrayLike<number>, invert = false): Float32Array | null {
    if (rgb.length !== 3 || (params !== undefined && params.length !== 7)) return null;
    const colourPtr = this.mod.ccall("goss_alloc", "number", ["number"], [24]) as number;
    const paramPtr = params ? (this.mod.ccall("goss_alloc", "number", ["number"], [28]) as number) : 0;
    this.mod.HEAPU8.set(new Uint8Array(new Float32Array([rgb[0], rgb[1], rgb[2]]).buffer), colourPtr);
    if (params) this.mod.HEAPU8.set(new Uint8Array(Float32Array.from(params).buffer), paramPtr);
    const status = this.mod.ccall(
      "goss_grade_gamut_compress",
      "number",
      ["number", "number", "number", "number"],
      [colourPtr, colourPtr + 12, paramPtr, invert ? 1 : 0],
    ) as number;
    const out = status === 0 ? new Float32Array(this.mod.HEAPU8.buffer.slice(colourPtr + 12, colourPtr + 24)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [colourPtr, 24]);
    if (paramPtr) this.mod.ccall("goss_free", null, ["number", "number"], [paramPtr, 28]);
    return out;
  }

  /// The projection a headset's own field of view asks for.
  viewProjection(left: number, right: number, up: number, down: number, near: number, far: number): Float32Array | null {
    const anglePtr = this.mod.ccall("goss_alloc", "number", ["number"], [16]) as number;
    this.mod.HEAPU8.set(new Uint8Array(new Float32Array([left, right, up, down]).buffer), anglePtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [64]) as number;
    const status = this.mod.ccall(
      "goss_xr_view_projection",
      "number",
      ["number", "number", "number", "number"],
      [anglePtr, near, far, outPtr],
    ) as number;
    const out = status === 0 ? new Float32Array(this.mod.HEAPU8.buffer.slice(outPtr, outPtr + 64)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [anglePtr, 16]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 64]);
    return out;
  }

  /// A pose as the matrix a renderer multiplies by.
  poseMatrix(orientation: ArrayLike<number>, position: ArrayLike<number>): Float32Array | null {
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [32]) as number;
    this.mod.HEAPU8.set(new Uint8Array(new Float32Array([orientation[0], orientation[1], orientation[2], orientation[3], position[0], position[1], position[2]]).buffer), inPtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [64]) as number;
    const status = this.mod.ccall("goss_xr_pose_matrix", "number", ["number", "number", "number"], [inPtr, inPtr + 16, outPtr]) as number;
    const out = status === 0 ? new Float32Array(this.mod.HEAPU8.buffer.slice(outPtr, outPtr + 64)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, 32]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 64]);
    return out;
  }

  /// Which person in frame heard speech belongs to. Nobody placed reads as a
  /// null speaker, which is not a speaker with no confidence.
  associateSound(level: number, mouths: ArrayLike<number>, ids: ArrayLike<number>): { speaker: number | null; confidence: number; ambiguous: boolean } {
    const count = mouths.length;
    const mouthPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count * 4 || 4]) as number;
    this.mod.HEAPU8.set(new Uint8Array(Float32Array.from(mouths as ArrayLike<number>).buffer), mouthPtr);
    const idPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count * 4 || 4]) as number;
    this.mod.HEAPU8.set(new Uint8Array(Uint32Array.from(ids as ArrayLike<number>).buffer), idPtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const status = this.mod.ccall(
      "goss_fusion_associate_sound",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [level, mouthPtr, idPtr, count, outPtr, outPtr + 4, outPtr + 8],
    ) as number;
    const view = new DataView(this.mod.HEAPU8.buffer, outPtr, 12);
    const held = { speaker: status === 0 ? view.getUint32(0, true) : null, confidence: view.getFloat32(4, true), ambiguous: view.getUint32(8, true) !== 0 };
    for (const [ptr, size] of [[mouthPtr, count * 4 || 4], [idPtr, count * 4 || 4], [outPtr, 12]] as const) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
    }
    return held;
  }

  /// How strange a reading is, and whether that is strange enough to say
  /// nothing at all.
  readingStrangeness(reading: ArrayLike<number>, mean: ArrayLike<number>, spread: ArrayLike<number>, past: number): { strangeness: number; abstains: boolean } | null {
    const count = reading.length;
    const size = count * 4 || 4;
    const readPtr = this.mod.ccall("goss_alloc", "number", ["number"], [size]) as number;
    this.mod.HEAPU8.set(new Uint8Array(Float32Array.from(reading as ArrayLike<number>).buffer), readPtr);
    const meanPtr = this.mod.ccall("goss_alloc", "number", ["number"], [size]) as number;
    this.mod.HEAPU8.set(new Uint8Array(Float32Array.from(mean as ArrayLike<number>).buffer), meanPtr);
    const spreadPtr = this.mod.ccall("goss_alloc", "number", ["number"], [size]) as number;
    this.mod.HEAPU8.set(new Uint8Array(Float32Array.from(spread as ArrayLike<number>).buffer), spreadPtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    const status = this.mod.ccall(
      "goss_fusion_reading_strangeness",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [readPtr, meanPtr, spreadPtr, count, past, outPtr, outPtr + 4],
    ) as number;
    const view = new DataView(this.mod.HEAPU8.buffer, outPtr, 8);
    const held = status === 0 ? { strangeness: view.getFloat32(0, true), abstains: view.getUint32(4, true) !== 0 } : null;
    for (const [ptr, length] of [[readPtr, size], [meanPtr, size], [spreadPtr, size], [outPtr, 8]] as const) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, length]);
    }
    return held;
  }

  /// How many effects a published plugin bundle carries. A browser has no
  /// loader for somebody else's compiled code, so this reads zero there.
  effectBundleCount(path: string): number {
    const bytes = new TextEncoder().encode(path);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall("goss_fx_bundle_count", "number", ["number", "number", "number"], [inPtr, bytes.length, outPtr]) as number;
    const count = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : 0;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return count;
  }

  /// One effect's own identifier out of a bundle.
  effectBundleIdentifier(path: string, index: number): string | null {
    const bytes = new TextEncoder().encode(path);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const sized = this.mod.ccall("goss_fx_bundle_identifier", "number", ["number", "number", "number", "number", "number", "number"], [inPtr, bytes.length, index, 0, 0, lenPtr]) as number;
    const needed = sized === 0 ? new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true) : 0;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed || 4]) as number;
    const status = this.mod.ccall("goss_fx_bundle_identifier", "number", ["number", "number", "number", "number", "number", "number"], [inPtr, bytes.length, index, outPtr, needed, lenPtr]) as number;
    const text = status === 0 ? new TextDecoder().decode(this.mod.HEAPU8.slice(outPtr, outPtr + needed)) : null;
    for (const [ptr, size] of [[inPtr, bytes.length || 4], [lenPtr, 4], [outPtr, needed || 4]] as const) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
    }
    return text;
  }

  /// A frame through one effect of a published bundle.
  effectBundleRender(path: string, index: number, width: number, height: number, rgba: Uint8Array): Uint8Array | null {
    const bytes = new TextEncoder().encode(path);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const count = width * height * 4;
    const fromPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count || 4]) as number;
    this.mod.HEAPU8.set(rgba, fromPtr);
    const intoPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count || 4]) as number;
    const status = this.mod.ccall(
      "goss_fx_bundle_render",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, index, width, height, fromPtr, intoPtr],
    ) as number;
    const out = status === 0 ? this.mod.HEAPU8.slice(intoPtr, intoPtr + count) : null;
    for (const [ptr, size] of [[inPtr, bytes.length || 4], [fromPtr, count || 4], [intoPtr, count || 4]] as const) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
    }
    return out;
  }

  /// A frame through one effect of a published bundle over a window of the caller's, cut to
  /// the frame and walked in tiles of the side given, or whole with a side of zero.
  effectBundleRenderWindow(path: string, index: number, width: number, height: number, rgba: Uint8Array, window: ArrayLike<number>, tile: number): Uint8Array | null {
    if (window.length !== 4) return null;
    const bytes = new TextEncoder().encode(path);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const count = width * height * 4;
    const fromPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count || 4]) as number;
    this.mod.HEAPU8.set(rgba, fromPtr);
    const intoPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count || 4]) as number;
    const boxPtr = this.mod.ccall("goss_alloc", "number", ["number"], [16]) as number;
    this.mod.HEAPU8.set(new Uint8Array(Int32Array.from(window).buffer), boxPtr);
    const status = this.mod.ccall(
      "goss_fx_bundle_render_window",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, index, width, height, fromPtr, intoPtr, boxPtr, tile],
    ) as number;
    const out = status === 0 ? this.mod.HEAPU8.slice(intoPtr, intoPtr + count) : null;
    for (const [ptr, size] of [[inPtr, bytes.length || 4], [fromPtr, count || 4], [intoPtr, count || 4], [boxPtr, 16]] as const) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
    }
    return out;
  }

  /// Whether one effect of a published bundle carries an overlay interact, which this host
  /// names rather than draws. Null when the bundle cannot be read.
  effectBundleOverlay(path: string, index: number): boolean | null {
    const bytes = new TextEncoder().encode(path);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const metaPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall(
      "goss_fx_bundle_overlay",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, index, metaPtr],
    ) as number;
    const out = status === 0 ? this.mod.HEAPU32[metaPtr >> 2]! !== 0 : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [metaPtr, 4]);
    return out;
  }

  /// One mesh a scene document carries, as the points, face corners and
  /// indices a builder needs, with the transform the prim carries.
  sceneMesh(document: string, index: number): GossSceneMesh | null {
    const bytes = new TextEncoder().encode(document);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const countsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const transformPtr = this.mod.ccall("goss_alloc", "number", ["number"], [64]) as number;
    const sized = this.mod.ccall(
      "goss_scene_usd_mesh",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, index, 0, 0, countsPtr, 0, 0, countsPtr + 4, 0, 0, countsPtr + 8, transformPtr],
    ) as number;
    if (sized !== 0) {
      this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [countsPtr, 12]);
      this.mod.ccall("goss_free", null, ["number", "number"], [transformPtr, 64]);
      return null;
    }
    const counts = new DataView(this.mod.HEAPU8.buffer, countsPtr, 12);
    const pointCount = counts.getUint32(0, true);
    const faceCount = counts.getUint32(4, true);
    const indexCount = counts.getUint32(8, true);
    const pointsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [pointCount * 4 || 4]) as number;
    const facesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [faceCount * 4 || 4]) as number;
    const indicesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [indexCount * 4 || 4]) as number;
    const status = this.mod.ccall(
      "goss_scene_usd_mesh",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, index, pointsPtr, pointCount, countsPtr, facesPtr, faceCount, countsPtr + 4, indicesPtr, indexCount, countsPtr + 8, transformPtr],
    ) as number;
    const held: GossSceneMesh | null = status === 0
      ? {
          points: new Float32Array(this.mod.HEAPF32.buffer.slice(pointsPtr, pointsPtr + pointCount * 4)),
          faceCounts: new Uint32Array(this.mod.HEAPU8.buffer.slice(facesPtr, facesPtr + faceCount * 4)),
          indices: new Uint32Array(this.mod.HEAPU8.buffer.slice(indicesPtr, indicesPtr + indexCount * 4)),
          transform: new Float32Array(this.mod.HEAPF32.buffer.slice(transformPtr, transformPtr + 64)),
        }
      : null;
    for (const [ptr, size] of [[inPtr, bytes.length || 4], [countsPtr, 12], [transformPtr, 64], [pointsPtr, pointCount * 4 || 4], [facesPtr, faceCount * 4 || 4], [indicesPtr, indexCount * 4 || 4]] as const) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
    }
    return held;
  }

  /// What a scene document holds: the prims carried, the geometry they state,
  /// the layers they point at, and what the reader did not carry.
  /** Gives the engine a scene layer by the name other layers use for it, so a stage read
   *  afterwards composes its sublayers, references and payloads from it. A name given twice
   *  keeps the later text. */
  provideSceneLayer(name: string, document: string): boolean {
    const nameBytes = new TextEncoder().encode(name);
    const bytes = new TextEncoder().encode(document);
    const namePtr = this.mod.ccall("goss_alloc", "number", ["number"], [nameBytes.length || 4]) as number;
    this.mod.HEAPU8.set(nameBytes, namePtr);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const status = this.mod.ccall(
      "goss_scene_usd_layer",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, namePtr, nameBytes.length, inPtr, bytes.length],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [namePtr, nameBytes.length || 4]);
    return status === 0;
  }

  /** One camera out of a scene document: eight numbers in the schema's units and its transform.
   *  Null when there is no such camera. */
  sceneCamera(document: string, index: number): { values: Float32Array; transform: Float32Array } | null {
    return this.scenePrim(document, index, "goss_scene_usd_camera");
  }

  /** One light out of a scene document: its shape, intensity, exposure, colour, radius and cone
   *  angle, with its transform. Null when there is no such light. */
  sceneLight(document: string, index: number): { values: Float32Array; transform: Float32Array } | null {
    return this.scenePrim(document, index, "goss_scene_usd_light");
  }

  private scenePrim(document: string, index: number, symbol: string): { values: Float32Array; transform: Float32Array } | null {
    const bytes = new TextEncoder().encode(document);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const valuesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [32]) as number;
    const transformPtr = this.mod.ccall("goss_alloc", "number", ["number"], [64]) as number;
    try {
      this.mod.HEAPU8.set(bytes, inPtr);
      const status = this.mod.ccall(symbol, "number", ["number", "number", "number", "number", "number", "number"], [this.handle, inPtr, bytes.length, index, valuesPtr, transformPtr]) as number;
      if (status !== 0) return null;
      return {
        values: new Float32Array(this.mod.HEAPU8.buffer.slice(valuesPtr, valuesPtr + 32)),
        transform: new Float32Array(this.mod.HEAPU8.buffer.slice(transformPtr, transformPtr + 64)),
      };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [valuesPtr, 32]);
      this.mod.ccall("goss_free", null, ["number", "number"], [transformPtr, 64]);
    }
  }

  /** One skinned mesh's binding: joint indices and weights, so many per point, with how many
   *  influences each point carries. Null when there is no such mesh. */
  sceneSkin(document: string, index: number): { indices: Uint32Array; weights: Float32Array; influences: number } | null {
    const bytes = new TextEncoder().encode(document);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const countsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    let indicesPtr = 0;
    let weightsPtr = 0;
    let indexCount = 0;
    let weightCount = 0;
    try {
      this.mod.HEAPU8.set(bytes, inPtr);
      const args = ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number"];
      if (this.mod.ccall("goss_scene_usd_skin", "number", args, [this.handle, inPtr, bytes.length, index, 0, 0, countsPtr, 0, 0, countsPtr + 4, countsPtr + 8]) !== 0) return null;
      indexCount = this.mod.HEAPU32[countsPtr >> 2]!;
      weightCount = this.mod.HEAPU32[(countsPtr >> 2) + 1]!;
      indicesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [indexCount * 4 || 4]) as number;
      weightsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [weightCount * 4 || 4]) as number;
      if (this.mod.ccall("goss_scene_usd_skin", "number", args, [this.handle, inPtr, bytes.length, index, indicesPtr, indexCount, countsPtr, weightsPtr, weightCount, countsPtr + 4, countsPtr + 8]) !== 0) return null;
      return {
        indices: new Uint32Array(this.mod.HEAPU8.buffer.slice(indicesPtr, indicesPtr + indexCount * 4)),
        weights: new Float32Array(this.mod.HEAPU8.buffer.slice(weightsPtr, weightsPtr + weightCount * 4)),
        influences: this.mod.HEAPU32[(countsPtr >> 2) + 2]!,
      };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [countsPtr, 12]);
      if (indicesPtr) this.mod.ccall("goss_free", null, ["number", "number"], [indicesPtr, indexCount * 4 || 4]);
      if (weightsPtr) this.mod.ccall("goss_free", null, ["number", "number"], [weightsPtr, weightCount * 4 || 4]);
    }
  }

  /** One skeleton: the rest and bind transforms of every joint, sixteen numbers each, and the
   *  skeleton's own transform. Null when there is no such skeleton. */
  sceneSkeleton(document: string, index: number): { joints: number; rest: Float32Array; bind: Float32Array; transform: Float32Array } | null {
    const bytes = new TextEncoder().encode(document);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const transformPtr = this.mod.ccall("goss_alloc", "number", ["number"], [64]) as number;
    let restPtr = 0;
    let bindPtr = 0;
    let joints = 0;
    try {
      this.mod.HEAPU8.set(bytes, inPtr);
      const args = ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number"];
      if (this.mod.ccall("goss_scene_usd_skeleton", "number", args, [this.handle, inPtr, bytes.length, index, countPtr, 0, 0, 0, 0, transformPtr]) !== 0) return null;
      joints = this.mod.HEAPU32[countPtr >> 2]!;
      const size = joints * 64 || 4;
      restPtr = this.mod.ccall("goss_alloc", "number", ["number"], [size]) as number;
      bindPtr = this.mod.ccall("goss_alloc", "number", ["number"], [size]) as number;
      if (this.mod.ccall("goss_scene_usd_skeleton", "number", args, [this.handle, inPtr, bytes.length, index, countPtr, restPtr, joints * 16, bindPtr, joints * 16, transformPtr]) !== 0) return null;
      return {
        joints,
        rest: new Float32Array(this.mod.HEAPU8.buffer.slice(restPtr, restPtr + joints * 64)),
        bind: new Float32Array(this.mod.HEAPU8.buffer.slice(bindPtr, bindPtr + joints * 64)),
        transform: new Float32Array(this.mod.HEAPU8.buffer.slice(transformPtr, transformPtr + 64)),
      };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [transformPtr, 64]);
      if (restPtr) this.mod.ccall("goss_free", null, ["number", "number"], [restPtr, joints * 64 || 4]);
      if (bindPtr) this.mod.ccall("goss_free", null, ["number", "number"], [bindPtr, joints * 64 || 4]);
    }
  }

  /** Lets every provided scene layer go, so the next stage read composes from nothing but its
   *  own text. */
  forgetSceneLayers(): boolean {
    return this.mod.ccall("goss_scene_usd_forget_layers", "number", ["number"], [this.handle]) === 0;
  }

  /** A stage read from its text, binary crate or package with the layers provided, written as
   *  a binary crate layer. Null when the document cannot be read. */
  writeSceneCrate(document: Uint8Array): Uint8Array | null {
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [document.length || 4]) as number;
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    let outPtr = 0;
    let needed = 0;
    try {
      this.mod.HEAPU8.set(document, inPtr);
      const args = ["number", "number", "number", "number", "number", "number"];
      if (this.mod.ccall("goss_scene_usd_write", "number", args, [this.handle, inPtr, document.length, 0, 0, lenPtr]) !== 0) return null;
      needed = this.mod.HEAPU32[lenPtr >> 2]!;
      if (needed === 0) return null;
      outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      if (this.mod.ccall("goss_scene_usd_write", "number", args, [this.handle, inPtr, document.length, outPtr, needed, lenPtr]) !== 0) return null;
      return this.mod.HEAPU8.slice(outPtr, outPtr + needed);
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, document.length || 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 8]);
      if (outPtr) this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    }
  }

  readScene(document: string): GossSceneRead | null {
    const bytes = new TextEncoder().encode(document);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_SCENE_READ_BYTES]) as number;
    const status = this.mod.ccall(
      "goss_scene_read_usd",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, inPtr, bytes.length, outPtr],
    );
    const view = new DataView(this.mod.HEAPU8.buffer, outPtr, GOSS_SCENE_READ_BYTES);
    const read: GossSceneRead | null = status === 0
      ? {
          prims: view.getUint32(0, true),
          meshes: view.getUint32(4, true),
          points: view.getUint32(8, true),
          faces: view.getUint32(12, true),
          references: view.getUint32(16, true),
          payloads: view.getUint32(20, true),
          bound: view.getUint32(24, true),
          instanced: view.getUint32(28, true),
          variantSets: view.getUint32(32, true),
          hidden: view.getUint32(36, true),
          unsupported: view.getUint32(40, true),
          upAxis: view.getUint32(44, true),
          metresPerUnit: view.getFloat32(48, true),
        }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_SCENE_READ_BYTES]);
    return read;
  }

  /// The imported material as the JSON a lens carries, so a document is
  /// packaged and drawn the way an authored material is.
  materialXToGlf(document: string): string | null {
    const bytes = new TextEncoder().encode(document);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, inPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    let json: string | null = null;
    if (this.mod.ccall("goss_material_materialx_to_glf", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, inPtr, bytes.length, 0, 0, lenPtr]) === 0) {
      const needed = new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed || 4]) as number;
      if (this.mod.ccall("goss_material_materialx_to_glf", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, inPtr, bytes.length, outPtr, needed, lenPtr]) === 0) {
        json = new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed));
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed || 4]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    return json;
  }

  readMaterialX(document: string): { nodes: number; mapped: number; unmapped: number; imported: boolean } | null {
    const bytes = new TextEncoder().encode(document);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const nodesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [16]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_material_read_materialx",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.handle, ptr, bytes.length, nodesPtr, nodesPtr + 4, nodesPtr + 8, nodesPtr + 12],
    );
    const view = new DataView(this.mod.HEAPU8.buffer);
    const held = status === 0
      ? {
          nodes: view.getUint32(nodesPtr, true),
          mapped: view.getUint32(nodesPtr + 4, true),
          unmapped: view.getUint32(nodesPtr + 8, true),
          imported: view.getUint32(nodesPtr + 12, true) !== 0,
        }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [nodesPtr, 16]);
    return held;
  }

  /// A time resolved against a timing: whether the animation applies, the
  /// eased progress to read a value at, and the iteration it fell in.
  timingProgress(timing: GossTiming, localUs: bigint): { applies: boolean; progress: number; iteration: number } | null {
    const timingPtr = this.alloc(GOSS_TIMING_BYTES);
    const progressPtr = this.alloc(4);
    const iterationPtr = this.alloc(4);
    const appliesPtr = this.alloc(4);
    const view = new DataView(this.mod.HEAPU8.buffer, timingPtr, GOSS_TIMING_BYTES);
    view.setBigInt64(0, timing.delayUs, true);
    view.setBigInt64(8, timing.durationUs, true);
    view.setBigInt64(16, timing.endDelayUs, true);
    view.setFloat32(24, timing.iterations, true);
    view.setUint32(28, timing.direction, true);
    view.setUint32(32, timing.fill, true);
    view.setUint32(36, timing.easing, true);
    for (let i = 0; i < 4; i += 1) view.setFloat32(40 + i * 4, timing.cubic[i], true);
    view.setUint32(56, timing.steps, true);
    view.setUint32(60, timing.stepPosition, true);
    const status = this.mod.ccall(
      "goss_timing_progress",
      "number",
      ["number", "bigint", "number", "number", "number"],
      [timingPtr, localUs, progressPtr, iterationPtr, appliesPtr],
    );
    const held = new DataView(this.mod.HEAPU8.buffer);
    const out = status === 0
      ? {
          applies: held.getUint32(appliesPtr, true) !== 0,
          progress: held.getFloat32(progressPtr, true),
          iteration: held.getUint32(iterationPtr, true),
        }
      : null;
    this.free(timingPtr, GOSS_TIMING_BYTES);
    this.free(progressPtr, 4);
    this.free(iterationPtr, 4);
    this.free(appliesPtr, 4);
    return out;
  }

  /// Adds a transition by name and recipe. A name already registered is
  /// refused rather than shadowed.
  registerTransition(name: string, otioType = "Custom", overlaps = true, behaviour = 1, angle = 0, reach = 0.3, color: number[] = [1, 1, 1]): number | null {
    const nameBytes = new TextEncoder().encode(name);
    const typeBytes = new TextEncoder().encode(otioType);
    const namePtr = this.alloc(nameBytes.length || 4);
    const typePtr = this.alloc(typeBytes.length || 4);
    const colorPtr = this.alloc(12);
    const outPtr = this.alloc(4);
    this.mod.HEAPU8.set(nameBytes, namePtr);
    this.mod.HEAPU8.set(typeBytes, typePtr);
    new Float32Array(this.mod.HEAPU8.buffer, colorPtr, 3).set(color.slice(0, 3));
    const status = this.mod.ccall(
      "goss_edit_transition_register",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number"],
      [namePtr, nameBytes.length, typePtr, typeBytes.length, overlaps ? 1 : 0, behaviour, angle, reach, colorPtr, outPtr],
    );
    const id = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : -1;
    this.free(namePtr, nameBytes.length || 4);
    this.free(typePtr, typeBytes.length || 4);
    this.free(colorPtr, 12);
    this.free(outPtr, 4);
    return id < 0 ? null : id;
  }

  /// What the transition draws at one point and one instant: where each frame
  /// is read, how much of the incoming frame shows, and how much white is
  /// thrown over the result. Null when this build draws no such transition.
  transitionSample(id: number, u: number, v: number, progress: number): GossTransitionSample | null {
    const outPtr = this.alloc(GOSS_TRANSITION_SAMPLE_BYTES);
    const status = this.mod.ccall(
      "goss_edit_transition_sample",
      "number",
      ["number", "number", "number", "number", "number"],
      [id, u, v, progress, outPtr],
    );
    const view = new DataView(this.mod.HEAPU8.buffer, outPtr, GOSS_TRANSITION_SAMPLE_BYTES);
    const sample: GossTransitionSample | null = status === 0
      ? {
          fromUV: [view.getFloat32(0, true), view.getFloat32(4, true)],
          toUV: [view.getFloat32(8, true), view.getFloat32(12, true)],
          mix: view.getFloat32(16, true),
          flash: view.getFloat32(20, true),
        }
      : null;
    this.free(outPtr, GOSS_TRANSITION_SAMPLE_BYTES);
    return sample;
  }

  /// Every transition this build draws, by the stable name a template and a
  /// document carry. The id is an index into this build alone.
  transitionNames(): string[] {
    const names: string[] = [];
    const total = this.mod.ccall("goss_edit_transition_count", "number", [], []) >>> 0;
    const lenPtr = this.alloc(4);
    for (let id = 0; id < total; id += 1) {
      const sized = this.mod.ccall("goss_edit_transition_name", "number", ["number", "number", "number", "number"], [id, 0, 0, lenPtr]);
      const needed = sized === 0 ? new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true) : 0;
      if (needed === 0) continue;
      const outPtr = this.alloc(needed);
      if (this.mod.ccall("goss_edit_transition_name", "number", ["number", "number", "number", "number"], [id, outPtr, needed, lenPtr]) === 0) {
        names.push(new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed)));
      }
      this.free(outPtr, needed);
    }
    this.free(lenPtr, 4);
    return names;
  }

  /// Every transition this build imported from an upstream-contract file, in
  /// the order the ids a session takes follow.
  importedTransitionNames(): string[] {
    const names: string[] = [];
    const total = this.mod.ccall("goss_edit_imported_transition_count", "number", [], []) >>> 0;
    const lenPtr = this.alloc(4);
    for (let id = 1; id <= total; id += 1) {
      const sized = this.mod.ccall("goss_edit_imported_transition_name", "number", ["number", "number", "number", "number"], [id, 0, 0, lenPtr]);
      const needed = sized === 0 ? new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true) : 0;
      if (needed === 0) continue;
      const outPtr = this.alloc(needed);
      if (this.mod.ccall("goss_edit_imported_transition_name", "number", ["number", "number", "number", "number"], [id, outPtr, needed, lenPtr]) === 0) {
        names.push(new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed)));
      }
      this.free(outPtr, needed);
    }
    this.free(lenPtr, 4);
    return names;
  }

  /// The id a name resolves to in this build, or null when it draws none.
  transitionId(name: string): number | null {
    const bytes = new TextEncoder().encode(name);
    const namePtr = this.alloc(bytes.length);
    this.mod.HEAPU8.set(bytes, namePtr);
    const idPtr = this.alloc(4);
    const status = this.mod.ccall("goss_edit_transition_by_name", "number", ["number", "number", "number"], [namePtr, bytes.length, idPtr]);
    const id = status === 0 ? new DataView(this.mod.HEAPU8.buffer, idPtr, 4).getUint32(0, true) : null;
    this.free(namePtr, bytes.length);
    this.free(idPtr, 4);
    return id;
  }

  /// Frees what the edit measured. Closing twice does nothing.
  close(): void {
    if (this.closed) return;
    this.closed = true;
    this.mod.ccall("goss_engine_autocut_close", null, ["number", "number"], [this.engine, this.handle]);
  }
}

export class GossEngine {
  private captureInFlight = false;
  private canvas: HTMLCanvasElement | null = null;
  /// The canvas's own WebGL2 context once the renderer is up, which a page-made
  /// texture must be created in, and null on the WebGPU build: a canvas binds
  /// one context type for its lifetime. capturePixels() branches on it, reading
  /// pixels when set and asking the engine for the frame otherwise.
  gl: WebGL2RenderingContext | null = null;
  /// bgfx's HTML5 backend keeps referencing the canvas selector string
  /// for the renderer's life, so the engine owns it and frees it in
  /// destroy() once goss_engine_destroy has torn the renderer down.
  private selectorPtr = 0;
  private selectorCapacity = 0;

  private constructor(
    private readonly mod: EngineModule,
    readonly handle: number,
  ) {}

  static create(gosslens: Gosslens, config?: GossEngineConfig): GossEngine {
    const mod = gosslens.module;
    let configPtr = 0;
    if (config) {
      configPtr = mod.ccall("goss_alloc", "number", ["number"], [8]);
      mod.setValue(configPtr, config.texturePoolCapacity ?? 0, "i32");
      mod.setValue(configPtr + 4, config.stagingPoolCapacity ?? 0, "i32");
    }
    const engineOut = mod.ccall("goss_alloc", "number", ["number"], [4]);
    const engineStatus = mod.ccall("goss_engine_create", "number", ["number", "number"], [configPtr, engineOut]);
    const handle = mod.getValue(engineOut, "i32");
    mod.ccall("goss_free", null, ["number", "number"], [engineOut, 4]);
    if (configPtr !== 0) mod.ccall("goss_free", null, ["number", "number"], [configPtr, 8]);
    if (engineStatus !== GOSS_OK) throw new Error(`engine create failed: ${engineStatus}`);
    return new GossEngine(mod, handle);
  }

  /// @internal - GossSession needs the raw module to reach the ABI; nothing
  /// outside this file should call ccall directly.
  get module(): EngineModule {
    return this.mod;
  }

  /// Brings the render backend up against canvas, which needs a stable
  /// id: bgfx's own HTML5 backend resolves it via a #id selector string
  /// (glcontext_html5.cpp), separate from the Module.canvas binding
  /// Gosslens.load already made - both must agree.
  async initRenderer(canvas: HTMLCanvasElement): Promise<void> {
    if (!canvas.id) throw new Error("canvas needs a stable id for bgfx's own selector lookup");
    const mod = this.mod;
    // Encode the selector into engine-owned heap so its lifetime matches
    // the renderer, not this call; a re-init frees the prior one first.
    const selectorBytes = new TextEncoder().encode(`#${canvas.id}`);
    if (this.selectorPtr !== 0) mod.ccall("goss_free", null, ["number", "number"], [this.selectorPtr, this.selectorCapacity]);
    this.selectorCapacity = selectorBytes.length + 1;
    this.selectorPtr = mod.ccall("goss_alloc", "number", ["number"], [this.selectorCapacity]);
    mod.HEAPU8.set(selectorBytes, this.selectorPtr);
    mod.HEAPU8[this.selectorPtr + selectorBytes.length] = 0;
    const rendererDescPtr = mod.ccall("goss_alloc", "number", ["number"], [12]);
    mod.setValue(rendererDescPtr, this.selectorPtr, "i32");
    mod.setValue(rendererDescPtr + 4, canvas.width, "i32");
    mod.setValue(rendererDescPtr + 8, canvas.height, "i32");
    // bgfx's own HTML5 backend creates this canvas's WebGL2 context
    // itself, via emscripten_webgl_create_context - passing
    // webGLContextAttributes here has no effect regardless,
    // preserveDrawingBuffer stays false. Worked around in capturePixels.
    let rendererStatus: number;
    try {
      rendererStatus = await mod.ccall("goss_engine_init_renderer", "number", ["number", "number"], [this.handle, rendererDescPtr], { async: true });
    } finally {
      mod.ccall("goss_free", null, ["number", "number"], [rendererDescPtr, 12]);
    }
    if (rendererStatus !== GOSS_OK) throw new Error(`renderer init failed: ${rendererStatus}`);

    // Emscripten's C++ side just created this canvas's own rendering
    // context; a repeat getContext returns that same context. webgpu
    // first: a webgpu-bound canvas answers a mismatched
    // getContext("webgl2") with null, never the wrong context.
    this.canvas = canvas;
    this.gl = canvas.getContext("webgpu") ? null : canvas.getContext("webgl2");
  }

  /// Registers a texture the page created in this canvas's own WebGL2 context
  /// in emscripten's GL table, and returns the name the engine knows it by:
  /// the plane handle submitFrameTexture takes. The page keeps the texture
  /// alive until the next submitted frame has rendered.
  adoptTexture(texture: WebGLTexture): number {
    const table = this.mod.GL;
    const id = table.getNewId(table.textures);
    table.textures[id] = texture;
    return id;
  }

  /// Removes regions from an RGBA picture in place and answers how many it
  /// removed. What should be hidden is the caller's; this draws it. A region
  /// nobody can read is skipped rather than widened.
  redact(pixels: Uint8Array, width: number, height: number, stride: number, regions: GossSafetyRedaction[]): number {
    const bytes = GOSS_SAFETY_REDACTION_BYTES * Math.max(regions.length, 1);
    const pixelPtr = this.mod.ccall("goss_alloc", "number", ["number"], [pixels.length]) as number;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    this.mod.HEAPU8.set(pixels, pixelPtr);
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, bytes);
    regions.forEach((r, i) => {
      const at = i * GOSS_SAFETY_REDACTION_BYTES;
      v.setFloat32(at, r.x, true);
      v.setFloat32(at + 4, r.y, true);
      v.setFloat32(at + 8, r.w, true);
      v.setFloat32(at + 12, r.h, true);
      v.setUint32(at + 16, r.style ?? GOSS_REDACT_BLUR, true);
      v.setUint32(at + 20, r.strength ?? 50, true);
      const rgba = r.rgba ?? [0, 0, 0, 255];
      for (let c = 0; c < 4; c += 1) v.setUint8(at + 24 + c, rgba[c]);
    });
    const done = this.mod.ccall(
      "goss_safety_redact",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.handle, pixelPtr, width, height, stride, ptr, regions.length],
    ) as number;
    pixels.set(this.mod.HEAPU8.subarray(pixelPtr, pixelPtr + pixels.length));
    this.mod.ccall("goss_free", null, ["number", "number"], [pixelPtr, pixels.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
    return done;
  }

  /// Forgets a name adoptTexture handed out. The page deletes the texture itself.
  releaseTexture(name: number): void {
    const table = this.mod.GL;
    if (table.textures[name] !== undefined) table.textures[name] = null;
  }

  resize(width: number, height: number): void {
    if (!this.canvas) throw new Error("initRenderer first");
    this.canvas.width = width;
    this.canvas.height = height;
    this.mod.ccall("goss_engine_resize", null, ["number", "number", "number"], [this.handle, width, height]);
  }

  /// A null session presents the clear color, matching every other
  /// SDK's own goss_engine_render_frame contract.
  renderFrame(session: GossSession | null): number {
    return this.mod.ccall("goss_engine_render_frame", "number", ["number", "number"], [this.handle, session?.handle ?? 0]);
  }

  /// Compiles a text prompt into a GLF lens manifest on device. The result is
  /// ordinary GLF the caller can inspect or pass to activateLens, and needs no
  /// assets. A length probe sizes the buffer, then a fill call writes it.
  compilePrompt(prompt: string): string {
    const bytes = new TextEncoder().encode(prompt);
    const promptPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 1]) as number;
    this.mod.HEAPU8.set(bytes, promptPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const view = () => new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    this.mod.ccall("goss_compile_prompt", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, promptPtr, bytes.length, 0, 0, lenPtr]);
    const needed = view();
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed || 1]) as number;
    this.mod.ccall("goss_compile_prompt", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, promptPtr, bytes.length, outPtr, needed, lenPtr]);
    const written = view();
    const json = new TextDecoder().decode(this.mod.HEAPU8.slice(outPtr, outPtr + written));
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed || 1]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [promptPtr, bytes.length || 1]);
    return json;
  }

  /// Composes an on-device generative-music track from a text prompt and returns
  /// it as a mono 16-bit WAV. A non-zero seed varies the take; bars 0 uses the
  /// default length. Deterministic, no model and no network.
  generateSong(prompt: string, sampleRate = 48000, seed = 0, bars = 0): Uint8Array {
    const bytes = new TextEncoder().encode(prompt);
    const promptPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 1]) as number;
    this.mod.HEAPU8.set(bytes, promptPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const view = () => new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    const args = ["number", "number", "number", "number", "number", "number", "number", "number", "number"];
    this.mod.ccall("goss_engine_generate_song", "number", args, [this.handle, promptPtr, bytes.length, sampleRate, seed, bars, 0, 0, lenPtr]);
    const needed = view();
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed || 1]) as number;
    this.mod.ccall("goss_engine_generate_song", "number", args, [this.handle, promptPtr, bytes.length, sampleRate, seed, bars, outPtr, needed, lenPtr]);
    const written = view();
    const wav = this.mod.HEAPU8.slice(outPtr, outPtr + written);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed || 1]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [promptPtr, bytes.length || 1]);
    return wav;
  }

  /// Scans a width*height 8-bit luminance frame for an EAN-13 / UPC-A barcode,
  /// returning its 13 digits or null when no checksum-valid symbol is found.
  /// Purely algorithmic and deterministic, no model.
  scanBarcode(luminance: Uint8Array, width: number, height: number): Uint8Array | null {
    const lumPtr = this.mod.ccall("goss_alloc", "number", ["number"], [luminance.length || 1]) as number;
    this.mod.HEAPU8.set(luminance, lumPtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [13]) as number;
    const status = this.mod.ccall("goss_engine_scan_barcode", "number", ["number", "number", "number", "number", "number"], [this.handle, lumPtr, width, height, outPtr]) as number;
    const digits = status === 0 ? this.mod.HEAPU8.slice(outPtr, outPtr + 13) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [lumPtr, luminance.length || 1]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 13]);
    return digits;
  }

  /// Scans a width*height 8-bit luminance frame for a QR code and returns its
  /// decoded payload bytes, or null when no QR decodes. Reed-Solomon error
  /// correction, algorithmic and deterministic, no model.
  scanQR(luminance: Uint8Array, width: number, height: number): Uint8Array | null {
    const lumPtr = this.mod.ccall("goss_alloc", "number", ["number"], [luminance.length || 1]) as number;
    this.mod.HEAPU8.set(luminance, lumPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const view = () => new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    const args = ["number", "number", "number", "number", "number", "number", "number"];
    const probe = this.mod.ccall("goss_engine_scan_qr", "number", args, [this.handle, lumPtr, width, height, 0, 0, lenPtr]) as number;
    let out: Uint8Array | null = null;
    if (probe === 0) {
      const needed = view();
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed || 1]) as number;
      const fill = this.mod.ccall("goss_engine_scan_qr", "number", args, [this.handle, lumPtr, width, height, outPtr, needed, lenPtr]) as number;
      if (fill === 0) out = this.mod.HEAPU8.slice(outPtr, outPtr + view());
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed || 1]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lumPtr, luminance.length || 1]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    return out;
  }

  /// Generates a QR code for a payload and renders it into a square 8-bit
  /// luminance image (0 dark, 255 light); returns the pixels and the side
  /// length. Algorithmic and deterministic, no model.
  generateQR(payload: Uint8Array, moduleScale = 6, quietModules = 4): { image: Uint8Array; dim: number } | null {
    const payPtr = this.mod.ccall("goss_alloc", "number", ["number"], [payload.length || 1]) as number;
    this.mod.HEAPU8.set(payload, payPtr);
    const dimPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const dimOf = () => new DataView(this.mod.HEAPU8.buffer, dimPtr, 4).getUint32(0, true);
    const args = ["number", "number", "number", "number", "number", "number", "number", "number"];
    let result: { image: Uint8Array; dim: number } | null = null;
    if ((this.mod.ccall("goss_engine_generate_qr", "number", args, [this.handle, payPtr, payload.length, moduleScale, quietModules, 0, 0, dimPtr]) as number) === 0) {
      const dim = dimOf();
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [dim * dim || 1]) as number;
      if ((this.mod.ccall("goss_engine_generate_qr", "number", args, [this.handle, payPtr, payload.length, moduleScale, quietModules, outPtr, dim * dim, dimPtr]) as number) === 0) {
        result = { image: this.mod.HEAPU8.slice(outPtr, outPtr + dim * dim), dim };
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, dim * dim || 1]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [payPtr, payload.length || 1]);
    this.mod.ccall("goss_free", null, ["number", "number"], [dimPtr, 4]);
    return result;
  }

  /// Ranks a media archive by semantic similarity. corpus holds count embedding
  /// vectors of length dim contiguously and query is one dim-vector, all from
  /// your own embedding model; returns the top k hits by cosine similarity. The
  /// engine owns the exact search; any embedder feeds it.
  mediaSearch(corpus: Float32Array, count: number, dim: number, query: Float32Array, k: number): { index: number; score: number }[] {
    const corpusPtr = this.mod.ccall("goss_alloc", "number", ["number"], [corpus.length * 4 || 4]) as number;
    this.mod.HEAPF32.set(corpus, corpusPtr / 4);
    const queryPtr = this.mod.ccall("goss_alloc", "number", ["number"], [query.length * 4 || 4]) as number;
    this.mod.HEAPF32.set(query, queryPtr / 4);
    const idxPtr = this.mod.ccall("goss_alloc", "number", ["number"], [k * 4 || 4]) as number;
    const scorePtr = this.mod.ccall("goss_alloc", "number", ["number"], [k * 4 || 4]) as number;
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const args = ["number", "number", "number", "number", "number", "number", "number", "number", "number"];
    const hits: { index: number; score: number }[] = [];
    if ((this.mod.ccall("goss_engine_media_search", "number", args, [this.handle, corpusPtr, count, dim, queryPtr, k, idxPtr, scorePtr, countPtr]) as number) === 0) {
      const n = new DataView(this.mod.HEAPU8.buffer, countPtr, 4).getUint32(0, true);
      for (let i = 0; i < n; i++) {
        const index = new DataView(this.mod.HEAPU8.buffer, idxPtr + i * 4, 4).getUint32(0, true);
        const score = new DataView(this.mod.HEAPU8.buffer, scorePtr + i * 4, 4).getFloat32(0, true);
        hits.push({ index, score });
      }
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [corpusPtr, corpus.length * 4 || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [queryPtr, query.length * 4 || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [idxPtr, k * 4 || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [scorePtr, k * 4 || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
    return hits;
  }

  /// Seals a media blob for the on-device vault with ChaCha20-Poly1305 under a
  /// 32-byte key and 12-byte nonce, binding aad; returns ciphertext then the
  /// 16-byte tag. Keep the key in the platform keystore.
  sealMedia(key: Uint8Array, nonce: Uint8Array, plaintext: Uint8Array, aad: Uint8Array = new Uint8Array(0)): Uint8Array | null {
    return this.aeadMedia("goss_seal_media", key, nonce, plaintext, aad);
  }

  /// Opens a sealed vault blob back to plaintext under the same key, nonce and
  /// aad. Returns null if authentication fails, so a tampered blob never decodes.
  openMedia(key: Uint8Array, nonce: Uint8Array, sealed: Uint8Array, aad: Uint8Array = new Uint8Array(0)): Uint8Array | null {
    return this.aeadMedia("goss_open_media", key, nonce, sealed, aad);
  }

  private aeadMedia(fn: string, key: Uint8Array, nonce: Uint8Array, input: Uint8Array, aad: Uint8Array): Uint8Array | null {
    const keyPtr = this.mod.ccall("goss_alloc", "number", ["number"], [key.length || 1]) as number;
    this.mod.HEAPU8.set(key, keyPtr);
    const noncePtr = this.mod.ccall("goss_alloc", "number", ["number"], [nonce.length || 1]) as number;
    this.mod.HEAPU8.set(nonce, noncePtr);
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [input.length || 1]) as number;
    this.mod.HEAPU8.set(input, inPtr);
    const aadPtr = this.mod.ccall("goss_alloc", "number", ["number"], [aad.length || 1]) as number;
    this.mod.HEAPU8.set(aad, aadPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const lenOf = () => new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    const args = ["number", "number", "number", "number", "number", "number", "number", "number", "number"];
    let out: Uint8Array | null = null;
    if ((this.mod.ccall(fn, "number", args, [keyPtr, noncePtr, inPtr, input.length, aadPtr, aad.length, 0, 0, lenPtr]) as number) === 0) {
      const needed = lenOf();
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed || 1]) as number;
      if ((this.mod.ccall(fn, "number", args, [keyPtr, noncePtr, inPtr, input.length, aadPtr, aad.length, outPtr, needed, lenPtr]) as number) === 0) {
        out = this.mod.HEAPU8.slice(outPtr, outPtr + lenOf());
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed || 1]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [keyPtr, key.length || 1]);
    this.mod.ccall("goss_free", null, ["number", "number"], [noncePtr, nonce.length || 1]);
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, input.length || 1]);
    this.mod.ccall("goss_free", null, ["number", "number"], [aadPtr, aad.length || 1]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    return out;
  }

  /// Picks the best frame of a burst: count luminance frames of width*height
  /// frameStride bytes apart, scored by sharpness blended with a per-frame
  /// openness score weighted by opennessWeight in 0..1. Returns the winning
  /// frame index for best-take fusion.
  bestTake(frames: Uint8Array, frameStride: number, count: number, width: number, height: number, openness: Float32Array, opennessWeight: number): number {
    const framesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [frames.length || 1]) as number;
    this.mod.HEAPU8.set(frames, framesPtr);
    const opennessPtr = this.mod.ccall("goss_alloc", "number", ["number"], [openness.length * 4 || 4]) as number;
    this.mod.HEAPF32.set(openness, opennessPtr / 4);
    const indexPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const args = ["number", "number", "number", "number", "number", "number", "number", "number", "number"];
    let index = 0;
    if ((this.mod.ccall("goss_engine_best_take", "number", args, [this.handle, framesPtr, frameStride, count, width, height, opennessPtr, opennessWeight, indexPtr]) as number) === 0) {
      index = new DataView(this.mod.HEAPU8.buffer, indexPtr, 4).getUint32(0, true);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [framesPtr, frames.length || 1]);
    this.mod.ccall("goss_free", null, ["number", "number"], [opennessPtr, openness.length * 4 || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [indexPtr, 4]);
    return index;
  }

  /// Fingerprints a reference recording and registers it under trackId in the
  /// engine's on-device music catalog. Samples are interleaved f32; re-adding a
  /// trackId layers more landmarks in.
  addMusicReference(trackId: number, samples: Float32Array, frameCount: number, sampleRate: number, channels: number): boolean {
    const bytes = samples.length * 4;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes || 4]) as number;
    this.mod.HEAPF32.set(samples, ptr >> 2);
    const status = this.mod.ccall(
      "goss_engine_music_add_reference",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.handle, trackId >>> 0, ptr, frameCount, sampleRate, channels],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes || 4]);
    return status === 0;
  }

  /// Empties the engine's music catalog.
  clearMusicReferences(): void {
    this.mod.ccall("goss_engine_music_clear_references", null, ["number"], [this.handle]);
  }

  /// Fingerprints a captured snippet and matches it against the catalog,
  /// returning the best track and its landmark-agreement vote count, or null
  /// below minVotes. A few seconds of noisy audio still identifies.
  identifyMusic(samples: Float32Array, frameCount: number, sampleRate: number, channels: number, minVotes = 5): MusicMatch | null {
    const bytes = samples.length * 4;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes || 4]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    this.mod.HEAPF32.set(samples, ptr >> 2);
    const status = this.mod.ccall(
      "goss_engine_music_identify",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, ptr, frameCount, sampleRate, channels, minVotes >>> 0, outPtr, outPtr + 4],
    );
    const dv = new DataView(this.mod.HEAPU8.buffer, outPtr, 8);
    const trackId = dv.getUint32(0, true);
    const votes = dv.getUint32(4, true);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 8]);
    if (status !== 0 || votes === 0) return null;
    return { trackId, votes };
  }

  /// The times, in seconds from the buffer's start, of every beat in a piece of
  /// audio, from the same onset detector a lens's beat trigger rides. Samples are
  /// interleaved f32, and a montage cut to these meets its sound on the beat.
  beatMap(samples: Float32Array, frameCount: number, sampleRate: number, channels: number): number[] {
    const bytes = samples.length * 4;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes || 4]) as number;
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.HEAPF32.set(samples, ptr >> 2);
    const sized = this.mod.ccall(
      "goss_engine_beat_map",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, ptr, frameCount, sampleRate, channels, 0, 0, countPtr],
    );
    const count = sized === 0 ? new DataView(this.mod.HEAPU8.buffer, countPtr, 4).getUint32(0, true) : 0;
    const out: number[] = [];
    if (count > 0) {
      const timesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count * 8]) as number;
      const status = this.mod.ccall(
        "goss_engine_beat_map",
        "number",
        ["number", "number", "number", "number", "number", "number", "number", "number"],
        [this.handle, ptr, frameCount, sampleRate, channels, timesPtr, count, countPtr],
      );
      if (status === 0) {
        const view = new DataView(this.mod.HEAPU8.buffer, timesPtr, count * 8);
        for (let i = 0; i < count; i += 1) out.push(Number(view.getBigInt64(i * 8, true)) / 1_000_000);
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [timesPtr, count * 8]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
    return out;
  }

  /// Measures a track once into a descriptor: its beat grid, where its
  /// passages change and how it feels. Run this at ingest and keep the
  /// descriptor beside the track; choosing a song later needs no audio.
  analyzeSound(samples: Float32Array, sampleRate: number, channels: number, id: number): GossSoundDescriptor | null {
    const frameCount = Math.floor(samples.length / Math.max(channels, 1));
    const bytes = samples.length * 4 || 4;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_SOUND_BYTES]) as number;
    const secPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_MAX_SECTIONS * 8]) as number;
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.HEAPF32.set(samples, ptr >> 2);
    const status = this.mod.ccall(
      "goss_engine_analyze_sound",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, ptr, frameCount, sampleRate, channels, id, outPtr, secPtr, GOSS_MAX_SECTIONS, countPtr],
    );
    let out: GossSoundDescriptor | null = null;
    if (status === 0) {
      out = parseSoundDescriptor(this.mod.HEAPU8.buffer, outPtr);
      const held = Math.min(new DataView(this.mod.HEAPU8.buffer, countPtr, 4).getUint32(0, true), GOSS_MAX_SECTIONS);
      const view = new DataView(this.mod.HEAPU8.buffer, secPtr, held * 8);
      out.sections = [];
      for (let i = 0; i < held; i += 1) out.sections.push(view.getBigInt64(i * 8, true));
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_SOUND_BYTES]);
    this.mod.ccall("goss_free", null, ["number", "number"], [secPtr, GOSS_MAX_SECTIONS * 8]);
    this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
    return out;
  }

  /// The quality, focus point and feel of one still, so a camera roll is
  /// ranked without opening an edit.
  measurePhoto(rgba: Uint8Array, width: number, height: number): GossEditItem | null {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [rgba.length || 4]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_EDIT_ITEM_BYTES]) as number;
    this.mod.HEAPU8.set(rgba, ptr);
    const status = this.mod.ccall(
      "goss_engine_measure_photo",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, ptr, width, height, outPtr],
    );
    const out = status === 0 ? parseEditItem(this.mod.HEAPU8.buffer, outPtr) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, rgba.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_EDIT_ITEM_BYTES]);
    return out;
  }

  /// How many edit templates this engine can cut with.
  templateCount(): number {
    return this.mod.ccall("goss_engine_template_count", "number", ["number"], [this.handle]) >>> 0;
  }

  /// One template by index, which is how a host draws the row a viewer picks
  /// from.
  templateAt(index: number): GossEditTemplate | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_EDIT_TEMPLATE_BYTES]) as number;
    const status = this.mod.ccall(
      "goss_engine_template_at",
      "number",
      ["number", "number", "number"],
      [this.handle, index, outPtr],
    );
    const out = status === 0 ? parseEditTemplate(this.mod.HEAPU8.buffer, outPtr) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_EDIT_TEMPLATE_BYTES]);
    return out;
  }

  /// Adds an authored template from its JSON and returns the index it took,
  /// or -1 when the template was refused.
  registerTemplate(json: string): number {
    const bytes = new TextEncoder().encode(json);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_engine_template_register",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, ptr, bytes.length, outPtr],
    );
    const index = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : -1;
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return index;
  }

  /// The index of the template registered under this id, or -1 when none is.
  templateById(id: string): number {
    const bytes = new TextEncoder().encode(id);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_engine_template_by_id",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, ptr, bytes.length, outPtr],
    );
    const index = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : -1;
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return index;
  }

  /// The digest of the template at this index, over the template as parsed, so
  /// two spellings of one template answer alike. Zero when there is none.
  templateDigest(index: number): bigint {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    const status = this.mod.ccall(
      "goss_engine_template_digest",
      "number",
      ["number", "number", "number"],
      [this.handle, index, outPtr],
    );
    const digest = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 8).getBigUint64(0, true) : 0n;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 8]);
    return digest;
  }

  /// The canonical editable object: tracks of clips on one clock.
  openProject(): number | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall("goss_project_open", "number", ["number", "number"], [this.handle, outPtr]);
    const project = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : 0;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return project === 0 ? null : project;
  }

  closeProject(project: number): void {
    this.mod.ccall("goss_project_close", null, ["number", "number"], [this.handle, project]);
  }

  /// The plan an automatic edit built, as a project a person can open.
  projectFromAutoCut(autocut: number, sourcePrefix = "item"): number | null {
    const bytes = new TextEncoder().encode(sourcePrefix);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_project_from_autocut",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, autocut, ptr, bytes.length, outPtr],
    );
    const project = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : 0;
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return project === 0 ? null : project;
  }

  /// A project read from an interchange document, with the losses counted.
  projectFromOtio(json: string): { project: number; losses: number } | null {
    const bytes = new TextEncoder().encode(json);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const lossPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_project_from_otio",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, ptr, bytes.length, outPtr, lossPtr],
    );
    const view = new DataView(this.mod.HEAPU8.buffer);
    const held = status === 0
      ? { project: view.getUint32(outPtr, true), losses: view.getUint32(lossPtr, true) }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lossPtr, 4]);
    return held;
  }

  /// The project as an interchange document.
  projectToOtio(project: number): { json: string; losses: number } | null {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const lossPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.ccall("goss_project_to_otio", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, project, 0, 0, lenPtr, lossPtr]);
    const needed = new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    let held: { json: string; losses: number } | null = null;
    if (needed > 0) {
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      const status = this.mod.ccall(
        "goss_project_to_otio",
        "number",
        ["number", "number", "number", "number", "number", "number"],
        [this.handle, project, outPtr, needed, lenPtr, lossPtr],
      );
      if (status === 0) {
        held = {
          json: new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed)),
          losses: new DataView(this.mod.HEAPU8.buffer, lossPtr, 4).getUint32(0, true),
        };
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lossPtr, 4]);
    return held;
  }

  /// The template a project was drawn by, and the digest it had then.
  projectTemplatePin(project: number): { id: string; digest: bigint } | null {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const digestPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    const sized = this.mod.ccall(
      "goss_project_template_pin",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.handle, project, 0, 0, lenPtr, digestPtr],
    );
    const needed = sized === 0 ? new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true) : 0;
    let held: { id: string; digest: bigint } | null = null;
    if (needed > 0) {
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      const status = this.mod.ccall(
        "goss_project_template_pin",
        "number",
        ["number", "number", "number", "number", "number", "number"],
        [this.handle, project, outPtr, needed, lenPtr, digestPtr],
      );
      if (status === 0) {
        held = {
          id: new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed)),
          digest: new DataView(this.mod.HEAPU8.buffer, digestPtr, 8).getBigUint64(0, true),
        };
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [digestPtr, 8]);
    return held;
  }

  /// A package or an asset a project resolved, with the digest it had then.
  projectPinResource(project: number, kind: number, name: string, digest: bigint): boolean {
    const bytes = new TextEncoder().encode(name);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_project_pin_resource",
      "number",
      ["number", "number", "number", "number", "number", "bigint"],
      [this.handle, project, kind, ptr, bytes.length, digest],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length || 4]);
    return status === 0;
  }

  /// What a project was built from, so drift in a registry is visible.
  projectResourceCount(project: number): number {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall("goss_project_resource_count", "number", ["number", "number", "number"], [this.handle, project, outPtr]);
    const count = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : 0;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return count;
  }

  projectResourceAt(project: number, index: number): { kind: number; name: string; digest: bigint } | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [144]) as number;
    const status = this.mod.ccall(
      "goss_project_resource_at",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, project, index, outPtr],
    );
    const view = new DataView(this.mod.HEAPU8.buffer, outPtr, 144);
    const held = status === 0
      ? {
          kind: view.getUint32(0, true),
          name: new TextDecoder().decode(new Uint8Array(this.mod.HEAPU8.buffer, outPtr + 16, view.getUint32(4, true))),
          digest: view.getBigUint64(8, true),
        }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 144]);
    return held;
  }

  /// A track of pictures or sound.
  projectAddTrack(project: number, kind: number, name: string): number | null {
    const bytes = new TextEncoder().encode(name);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_project_add_track",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.handle, project, kind, ptr, bytes.length, outPtr],
    );
    const track = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : -1;
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return track < 0 ? null : track;
  }

  /// A clip at a position, or at the end when index is the child count.
  projectAddClip(project: number, track: number, index: number, name: string, media: string, sourceStart: bigint, sourceEnd: bigint, sourceRate: bigint): boolean {
    const nameBytes = new TextEncoder().encode(name);
    const mediaBytes = new TextEncoder().encode(media);
    const namePtr = this.mod.ccall("goss_alloc", "number", ["number"], [nameBytes.length || 4]) as number;
    const mediaPtr = this.mod.ccall("goss_alloc", "number", ["number"], [mediaBytes.length || 4]) as number;
    this.mod.HEAPU8.set(nameBytes, namePtr);
    this.mod.HEAPU8.set(mediaBytes, mediaPtr);
    const status = this.mod.ccall(
      "goss_project_add_clip",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "bigint", "bigint", "bigint"],
      [this.handle, project, track, index, namePtr, nameBytes.length, mediaPtr, mediaBytes.length, sourceStart, sourceEnd, sourceRate],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [namePtr, nameBytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [mediaPtr, mediaBytes.length || 4]);
    return status === 0;
  }

  /// A text item on a text track, carrying the words to draw.
  projectAddText(project: number, track: number, index: number, text: string, start: bigint, end: bigint, rate: bigint): boolean {
    const bytes = new TextEncoder().encode(text);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_project_add_text",
      "number",
      ["number", "number", "number", "number", "number", "number", "bigint", "bigint", "bigint"],
      [this.handle, project, track, index, ptr, bytes.length, start, end, rate],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length || 4]);
    return status === 0;
  }

  /// An effect on the clip at index, with the scalar a linear retime reads.
  projectAddEffect(project: number, track: number, index: number, effect: string, timeScalar: number): boolean {
    const bytes = new TextEncoder().encode(effect);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_project_add_effect",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.handle, project, track, index, ptr, bytes.length, timeScalar],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length || 4]);
    return status === 0;
  }

  /// The reel the project describes at an instant, from its own tracks.
  projectFrameAt(project: number, timeValue: bigint, timeRate: bigint): GossAutoCutFrame | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_AUTOCUT_FRAME_BYTES]) as number;
    const status = this.mod.ccall(
      "goss_project_frame_at",
      "number",
      ["number", "number", "bigint", "bigint", "number"],
      [this.handle, project, timeValue, timeRate, outPtr],
    );
    const frame = status === 0 ? parseAutoCutFrame(this.mod.HEAPU8.buffer, outPtr) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_AUTOCUT_FRAME_BYTES]);
    return frame;
  }

  /// How many frames and samples an export of the project covers.
  projectExportWalk(project: number, rateNumerator: bigint, rateDenominator: bigint, sampleRate: bigint): GossExportWalk | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_EXPORT_WALK_BYTES]) as number;
    const status = this.mod.ccall(
      "goss_project_export_walk",
      "number",
      ["number", "number", "bigint", "bigint", "bigint", "number"],
      [this.handle, project, rateNumerator, rateDenominator, sampleRate, outPtr],
    );
    const view = new DataView(this.mod.HEAPU8.buffer, outPtr, GOSS_EXPORT_WALK_BYTES);
    const walk: GossExportWalk | null = status === 0
      ? {
          frames: view.getBigInt64(0, true),
          samples: view.getBigInt64(8, true),
          durationValue: view.getBigInt64(16, true),
          durationRate: view.getBigInt64(24, true),
          rateNumerator: view.getBigInt64(32, true),
          rateDenominator: view.getBigInt64(40, true),
        }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_EXPORT_WALK_BYTES]);
    return walk;
  }

  /// The media one item of the project reads.
  projectMediaAt(project: number, item: number): string | null {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const sized = this.mod.ccall("goss_project_media_at", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, project, item, 0, 0, lenPtr]);
    const needed = sized === 0 ? new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true) : 0;
    let name: string | null = null;
    if (needed > 0) {
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      if (this.mod.ccall("goss_project_media_at", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, project, item, outPtr, needed, lenPtr]) === 0) {
        name = new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed));
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    return name;
  }

  /// What a track carries: video, audio, text, graphics or effects.
  projectTrackRole(project: number, track: number): number | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall("goss_project_track_role", "number", ["number", "number", "number", "number"], [this.handle, project, track, outPtr]);
    const role = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return role;
  }

  /// What this build of the project API can do, so a host asks rather than
  /// assumes.
  projectCapabilities(): GossProjectCapabilities | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_PROJECT_CAPABILITIES_BYTES]) as number;
    const status = this.mod.ccall("goss_project_read_capabilities", "number", ["number", "number"], [this.handle, outPtr]);
    const view = new DataView(this.mod.HEAPU8.buffer, outPtr, GOSS_PROJECT_CAPABILITIES_BYTES);
    const out: GossProjectCapabilities | null = status === 0
      ? {
          trackRoles: view.getUint32(0, true),
          maxTracks: view.getUint32(4, true),
          maxChildrenPerTrack: view.getUint32(8, true),
          transitions: view.getUint32(12, true),
          importedTransitions: view.getUint32(16, true),
          interchangeMajor: view.getUint32(20, true),
          interchangeMinor: view.getUint32(24, true),
          interchangePatch: view.getUint32(28, true),
        }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_PROJECT_CAPABILITIES_BYTES]);
    return out;
  }

  /// A join before the clip at index, by the id the registry carries.
  projectSetTransition(project: number, track: number, index: number, transition: number, inValue: bigint, outValue: bigint, rate: bigint): boolean {
    return this.mod.ccall(
      "goss_project_set_transition",
      "number",
      ["number", "number", "number", "number", "number", "bigint", "bigint", "bigint"],
      [this.handle, project, track, index, transition, inValue, outValue, rate],
    ) === 0;
  }

  /// The two edits a timeline drag is made of.
  projectRemoveChild(project: number, track: number, index: number): boolean {
    return this.mod.ccall("goss_project_remove_child", "number", ["number", "number", "number", "number"], [this.handle, project, track, index]) === 0;
  }

  projectMoveChild(project: number, track: number, from: number, to: number): boolean {
    return this.mod.ccall("goss_project_move_child", "number", ["number", "number", "number", "number", "number"], [this.handle, project, track, from, to]) === 0;
  }

  /// How many tracks the project holds.
  projectTrackCount(project: number): number {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall("goss_project_track_count", "number", ["number", "number", "number"], [this.handle, project, outPtr]);
    const count = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : 0;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return count;
  }

  /// What one track carries, and how many children it holds.
  projectTrackAt(project: number, track: number): { kind: number; children: number } | null {
    const kindPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const childPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall(
      "goss_project_track_at",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, project, track, kindPtr, childPtr],
    );
    const view = new DataView(this.mod.HEAPU8.buffer);
    const held = status === 0 ? { kind: view.getUint32(kindPtr, true), children: view.getUint32(childPtr, true) } : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [kindPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [childPtr, 4]);
    return held;
  }

  /// One clip, gap or transition of a track.
  projectClipAt(project: number, track: number, index: number): GossProjectClip | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_PROJECT_CLIP_BYTES]) as number;
    const status = this.mod.ccall(
      "goss_project_clip_at",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, project, track, index, outPtr],
    );
    const held = status === 0 ? parseProjectClip(this.mod.HEAPU8.buffer, outPtr) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_PROJECT_CLIP_BYTES]);
    return held;
  }

  /// One part of a sound kept: harmonic holds a pitch, percussive does not.
  audioKeepPart(part: number, strength: number, channels: number, samples: Float32Array): Float32Array | null {
    if (channels === 0 || samples.length === 0 || samples.length % channels !== 0) return null;
    const bytes = samples.length * 4;
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    new Float32Array(this.mod.HEAPU8.buffer, inPtr, samples.length).set(samples);
    const status = this.mod.ccall(
      "goss_audio_keep_part",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [part, strength, channels, inPtr, samples.length / channels, outPtr],
    );
    const out = status === 0 ? new Float32Array(this.mod.HEAPU8.buffer.slice(outPtr, outPtr + bytes)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, bytes]);
    return out;
  }

  /// A reel's audio being assembled at a rate and a channel count.
  openAudioBed(autocut: number, sampleRate: number, channels: number): number | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall(
      "goss_engine_autocut_audio_open",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, autocut, sampleRate, channels, outPtr],
    );
    const bed = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : 0;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return bed === 0 ? null : bed;
  }

  closeAudioBed(bed: number): void {
    this.mod.ccall("goss_engine_autocut_audio_close", null, ["number", "number"], [this.handle, bed]);
  }

  /// One item's audio, interleaved at the bed's own rate. Pass 0xFFFFFFFF for
  /// the chosen track, which ducks under the clips.
  audioBedAdd(bed: number, item: number, samples: Float32Array, frames: number): boolean {
    if (samples.length === 0) return false;
    const bytes = samples.length * 4;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    new Float32Array(this.mod.HEAPU8.buffer, ptr, samples.length).set(samples);
    const status = this.mod.ccall(
      "goss_engine_autocut_audio_add",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, bed, item, ptr, frames],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
    return status === 0;
  }

  /// A bus the bed mixes through: its own level, and the bus it feeds, or -1
  /// for the mix itself.
  audioBedAddBus(bed: number, name: string, gain: number, outputBus = -1): number | null {
    const bytes = new TextEncoder().encode(name);
    const namePtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    this.mod.HEAPU8.set(bytes, namePtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall(
      "goss_engine_autocut_audio_add_bus",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.handle, bed, namePtr, bytes.length, gain, outputBus, outPtr],
    );
    const bus = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [namePtr, bytes.length || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return bus;
  }

  /// Where one item's audio goes, and a second bus it also feeds at a level.
  audioBedRoute(bed: number, item: number, outputBus: number, sendBus = -1, sendGain = 0): boolean {
    return this.mod.ccall(
      "goss_engine_autocut_audio_route",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.handle, bed, item, outputBus, sendBus, sendGain],
    ) === 0;
  }

  /// Where the music goes, which is a route of its own.
  audioBedRouteMusic(bed: number, outputBus: number): boolean {
    return this.mod.ccall(
      "goss_engine_autocut_audio_route_music",
      "number",
      ["number", "number", "number"],
      [this.handle, bed, outputBus],
    ) === 0;
  }

  /// The mixed bed and its programme loudness in LUFS.
  audioBedMix(bed: number, channels: number): { samples: Float32Array; lufs: number } | null {
    const framesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const lufsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    this.mod.ccall(
      "goss_engine_autocut_audio_mix",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.handle, bed, 0, 0, framesPtr, lufsPtr],
    );
    const frames = new DataView(this.mod.HEAPU8.buffer, framesPtr, 4).getUint32(0, true);
    let held: { samples: Float32Array; lufs: number } | null = null;
    if (frames > 0) {
      const bytes = frames * channels * 4;
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
      const status = this.mod.ccall(
        "goss_engine_autocut_audio_mix",
        "number",
        ["number", "number", "number", "number", "number", "number"],
        [this.handle, bed, outPtr, frames, framesPtr, lufsPtr],
      );
      if (status === 0) {
        held = {
          samples: new Float32Array(this.mod.HEAPU8.buffer.slice(outPtr, outPtr + bytes)),
          lufs: new DataView(this.mod.HEAPU8.buffer, lufsPtr, 8).getFloat64(0, true),
        };
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, bytes]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [framesPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lufsPtr, 8]);
    return held;
  }

  /// Where to start rendering, and how many frames to run first, when an
  /// effect depends on what came before.
  autoCutCheckpoint(autocut: number, timeValue: bigint, timeRate: bigint, warmupUs: bigint, frameUs: bigint): { startUs: bigint; warmupFrames: number } | null {
    const startPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    const framesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall(
      "goss_engine_autocut_checkpoint",
      "number",
      ["number", "number", "bigint", "bigint", "bigint", "bigint", "number", "number"],
      [this.handle, autocut, timeValue, timeRate, warmupUs, frameUs, startPtr, framesPtr],
    );
    const view = new DataView(this.mod.HEAPU8.buffer);
    const held = status === 0
      ? { startUs: view.getBigInt64(startPtr, true), warmupFrames: view.getUint32(framesPtr, true) }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [startPtr, 8]);
    this.mod.ccall("goss_free", null, ["number", "number"], [framesPtr, 4]);
    return held;
  }

  /// The reel's own frame at a time, as RGBA8: each side read through its
  /// cut's rectangle and wearing its cut's colour stops.
  autoCutRenderFrame(autocut: number, timeValue: bigint, timeRate: bigint, width: number, height: number, from: Uint8Array | null, to: Uint8Array | null): Uint8Array | null {
    const count = width * height * 4;
    if (count === 0) return null;
    const fromPtr = from ? (this.mod.ccall("goss_alloc", "number", ["number"], [count]) as number) : 0;
    const toPtr = to ? (this.mod.ccall("goss_alloc", "number", ["number"], [count]) as number) : 0;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [count]) as number;
    if (from) this.mod.HEAPU8.set(from, fromPtr);
    if (to) this.mod.HEAPU8.set(to, toPtr);
    const status = this.mod.ccall(
      "goss_engine_autocut_render_frame",
      "number",
      ["number", "number", "bigint", "bigint", "number", "number", "number", "number", "number"],
      [this.handle, autocut, timeValue, timeRate, width, height, fromPtr, toPtr, outPtr],
    );
    const out = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + count)) : null;
    if (from) this.mod.ccall("goss_free", null, ["number", "number"], [fromPtr, count]);
    if (to) this.mod.ccall("goss_free", null, ["number", "number"], [toPtr, count]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, count]);
    return out;
  }

  /// A file being written. Closing without finishing cancels the export and
  /// leaves no partial file behind.
  openMuxer(): number | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall("goss_muxer_open", "number", ["number", "number"], [this.handle, outPtr]);
    const muxer = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : 0;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return muxer === 0 ? null : muxer;
  }

  closeMuxer(muxer: number): void {
    this.mod.ccall("goss_muxer_close", null, ["number", "number"], [this.handle, muxer]);
  }

  /// Declares a track and the decoder configuration its samples need. The
  /// codec and configKind are four-character codes.
  muxerAddTrack(
    muxer: number,
    kind: number,
    timescale: number,
    codec: string,
    configKind: string,
    config: Uint8Array,
    width = 0,
    height = 0,
    channels = 0,
    sampleRate = 0,
  ): number | null {
    if (codec.length !== 4 || configKind.length !== 4) return null;
    const codecPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const kindPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const configPtr = this.mod.ccall("goss_alloc", "number", ["number"], [Math.max(config.length, 1)]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.HEAPU8.set(new TextEncoder().encode(codec), codecPtr);
    this.mod.HEAPU8.set(new TextEncoder().encode(configKind), kindPtr);
    if (config.length > 0) this.mod.HEAPU8.set(config, configPtr);
    const status = this.mod.ccall(
      "goss_muxer_add_track",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, muxer, kind, timescale, codecPtr, kindPtr, configPtr, config.length, width, height, channels, sampleRate, outPtr],
    );
    const track = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : -1;
    this.mod.ccall("goss_free", null, ["number", "number"], [codecPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [kindPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [configPtr, Math.max(config.length, 1)]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return track < 0 ? null : track;
  }

  /// One encoded sample, copied so an encoder may reuse its buffer at once.
  muxerAddSample(muxer: number, track: number, bytes: Uint8Array, duration: number, sync: boolean, compositionOffset = 0): boolean {
    if (bytes.length === 0) return false;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_muxer_add_sample",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, muxer, track, ptr, bytes.length, duration, sync ? 1 : 0, compositionOffset],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length]);
    return status === 0;
  }

  /// The finished container bytes, from the samples fed so far.
  muxerFinish(muxer: number): Uint8Array | null {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.ccall("goss_muxer_finish", "number", ["number", "number", "number", "number", "number"], [this.handle, muxer, 0, 0, lenPtr]);
    const needed = new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    let out: Uint8Array | null = null;
    if (needed > 0) {
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      const status = this.mod.ccall("goss_muxer_finish", "number", ["number", "number", "number", "number", "number"], [this.handle, muxer, outPtr, needed, lenPtr]);
      if (status === 0) out = new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + needed));
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    return out;
  }

  /// How many frames and samples an export of this reel covers at an exact
  /// cadence. A rate is a numerator over a denominator, never a decimal.
  autoCutExportWalk(autocut: number, rateNumerator: bigint, rateDenominator: bigint, sampleRate: bigint): GossExportWalk | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_EXPORT_WALK_BYTES]) as number;
    const status = this.mod.ccall(
      "goss_engine_autocut_export_walk",
      "number",
      ["number", "number", "bigint", "bigint", "bigint", "number"],
      [this.handle, autocut, rateNumerator, rateDenominator, sampleRate, outPtr],
    );
    const view = new DataView(this.mod.HEAPU8.buffer, outPtr, GOSS_EXPORT_WALK_BYTES);
    const walk: GossExportWalk | null = status === 0
      ? {
          frames: view.getBigInt64(0, true),
          samples: view.getBigInt64(8, true),
          durationValue: view.getBigInt64(16, true),
          durationRate: view.getBigInt64(24, true),
          rateNumerator: view.getBigInt64(32, true),
          rateDenominator: view.getBigInt64(40, true),
        }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_EXPORT_WALK_BYTES]);
    return walk;
  }

  /// Binds one item of the reel to the media it decodes from.
  autoCutBindMedia(autocut: number, item: number, path: string): boolean {
    const bytes = new TextEncoder().encode(path);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_engine_autocut_bind_media",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, autocut, item, ptr, bytes.length],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length]);
    return status === 0;
  }

  /// How many media may stay open at once, and how far ahead of the playhead
  /// the scheduler reads.
  autoCutSetDecoderBudget(autocut: number, capacity: number, prefetchUs: bigint): boolean {
    return this.mod.ccall(
      "goss_engine_autocut_set_decoder_budget",
      "number",
      ["number", "number", "number", "bigint"],
      [this.handle, autocut, capacity, prefetchUs],
    ) === 0;
  }

  /// Runs the scheduler at an instant on the reel, opening what the window
  /// needs and closing what it does not.
  autoCutAdvance(autocut: number, whenUs: bigint): GossReelStep | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_REEL_STEP_BYTES]) as number;
    const status = this.mod.ccall(
      "goss_engine_autocut_advance",
      "number",
      ["number", "number", "bigint", "number"],
      [this.handle, autocut, whenUs, outPtr],
    );
    const view = new DataView(this.mod.HEAPU8.buffer, outPtr, GOSS_REEL_STEP_BYTES);
    const step: GossReelStep | null = status === 0
      ? {
          opened: view.getUint32(0, true),
          closed: view.getUint32(4, true),
          starved: view.getUint32(8, true),
          resident: view.getUint32(12, true),
        }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_REEL_STEP_BYTES]);
    return step;
  }

  /// One frame of an item's media at an instant, decoded from what the
  /// scheduler holds open. The pixels are BGRA, as the decoder gives them.
  autoCutFrame(autocut: number, item: number, whenUs: bigint): { pixels: Uint8Array; width: number; height: number } | null {
    const sizePtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    const sized = this.mod.ccall(
      "goss_engine_autocut_frame_bgra",
      "number",
      ["number", "number", "number", "bigint", "number", "number", "number", "number"],
      [this.handle, autocut, item, whenUs, 0, 0, sizePtr, sizePtr + 4],
    );
    const sizes = new DataView(this.mod.HEAPU8.buffer, sizePtr, 8);
    const width = sizes.getUint32(0, true);
    const height = sizes.getUint32(4, true);
    if (sized !== 0 || width === 0 || height === 0) {
      this.mod.ccall("goss_free", null, ["number", "number"], [sizePtr, 8]);
      return null;
    }
    const needed = width * height * 4;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
    const status = this.mod.ccall(
      "goss_engine_autocut_frame_bgra",
      "number",
      ["number", "number", "number", "bigint", "number", "number", "number", "number"],
      [this.handle, autocut, item, whenUs, outPtr, needed, sizePtr, sizePtr + 4],
    );
    const pixels = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + needed)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    this.mod.ccall("goss_free", null, ["number", "number"], [sizePtr, 8]);
    return pixels ? { pixels, width, height } : null;
  }

  /// One side of the reel at an instant, decoded from media the scheduler
  /// holds open and read where the cut's own speed ramp puts it.
  autoCutReelFrame(autocut: number, whenUs: bigint, side: number): { pixels: Uint8Array; width: number; height: number } | null {
    const sizePtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    const sized = this.mod.ccall(
      "goss_engine_autocut_reel_frame_bgra",
      "number",
      ["number", "number", "bigint", "number", "number", "number", "number", "number"],
      [this.handle, autocut, whenUs, side, 0, 0, sizePtr, sizePtr + 4],
    );
    const sizes = new DataView(this.mod.HEAPU8.buffer, sizePtr, 8);
    const width = sizes.getUint32(0, true);
    const height = sizes.getUint32(4, true);
    if (sized !== 0 || width === 0 || height === 0) {
      this.mod.ccall("goss_free", null, ["number", "number"], [sizePtr, 8]);
      return null;
    }
    const needed = width * height * 4;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
    const status = this.mod.ccall(
      "goss_engine_autocut_reel_frame_bgra",
      "number",
      ["number", "number", "bigint", "number", "number", "number", "number", "number"],
      [this.handle, autocut, whenUs, side, outPtr, needed, sizePtr, sizePtr + 4],
    );
    const pixels = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(outPtr, outPtr + needed)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    this.mod.ccall("goss_free", null, ["number", "number"], [sizePtr, 8]);
    return pixels ? { pixels, width, height } : null;
  }

  /// The reel's captions as WebVTT, which a player reads with no knowledge of
  /// this engine.
  autoCutToVtt(autocut: number): string {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.ccall("goss_engine_autocut_to_vtt", "number", ["number", "number", "number", "number", "number"], [this.handle, autocut, 0, 0, lenPtr]);
    const needed = new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    let text = "";
    if (needed > 0) {
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      const status = this.mod.ccall("goss_engine_autocut_to_vtt", "number", ["number", "number", "number", "number", "number"], [this.handle, autocut, outPtr, needed, lenPtr]);
      if (status === 0) text = new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed));
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    return text;
  }

  /// The media the reel needs resident over a half-open time range, which is
  /// what a host binds textures for. A range needing more than `capacity`
  /// fills it, so a full array is not proof there was no more.
  autoCutLiveSources(autocut: number, fromValue: bigint, toValue: bigint, timeRate: bigint, capacity = 16): number[] {
    const itemsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [capacity * 4]) as number;
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall(
      "goss_engine_autocut_live_sources",
      "number",
      ["number", "number", "bigint", "bigint", "bigint", "number", "number", "number"],
      [this.handle, autocut, fromValue, toValue, timeRate, itemsPtr, capacity, countPtr],
    );
    const count = status === 0 ? new DataView(this.mod.HEAPU8.buffer, countPtr, 4).getUint32(0, true) : 0;
    const items = Array.from(new Uint32Array(this.mod.HEAPU8.buffer, itemsPtr, count));
    this.mod.ccall("goss_free", null, ["number", "number"], [itemsPtr, capacity * 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
    return items;
  }

  /// The reel at an explicit time, as a value over a rate so a frame at 29.97
  /// lands where it belongs. A seek answers the same whatever order the times
  /// are asked in.
  autoCutFrameAt(autocut: number, timeValue: bigint, timeRate: bigint): GossAutoCutFrame | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [GOSS_AUTOCUT_FRAME_BYTES]) as number;
    const status = this.mod.ccall(
      "goss_engine_autocut_frame_at",
      "number",
      ["number", "number", "bigint", "bigint", "number"],
      [this.handle, autocut, timeValue, timeRate, outPtr],
    );
    const frame = status === 0 ? parseAutoCutFrame(this.mod.HEAPU8.buffer, outPtr) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, GOSS_AUTOCUT_FRAME_BYTES]);
    return frame;
  }

  /// Opens an automatic edit, which holds what it measured until it is closed.
  openAutoCut(): GossAutoCut | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall("goss_engine_autocut_open", "number", ["number", "number"], [this.handle, outPtr]);
    const handle = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 4).getUint32(0, true) : 0;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return handle === 0 ? null : new GossAutoCut(this.mod, this.handle, handle);
  }

  /// Releases the persistent wrap the engine keeps per external live
  /// texture handle - the pair of the native SDKs' renderToLiveTexture,
  /// for a host retiring a publish surface before the engine goes away.
  /// False for a handle with no live wrap.
  releaseLiveTexture(nativeHandle: bigint): boolean {
    return this.mod.ccall("goss_engine_release_live_texture", "number", ["number", "number"], [this.handle, nativeHandle]) === 0;
  }

  /// The two ways this SDK reads pixels back: bgfx's WebGL2 context
  /// never preserves its drawing buffer, so readPixels runs right after
  /// a fresh render; WebGPU has no sync equivalent, so
  /// goss_engine_capture_frame runs async, mapping a GPU buffer.
  private async capturePixels(session: GossSession | null): Promise<{ pixels: Uint8Array; width: number; height: number }> {
    if (!this.canvas) throw new Error("initRenderer first");
    if (this.gl) {
      const gl = this.gl;
      this.renderFrame(session);
      const width = this.canvas.width;
      const height = this.canvas.height;
      const pixels = new Uint8Array(width * height * 4);
      gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
      return { pixels, width, height };
    }

    const capacity = this.canvas.width * this.canvas.height * 4;
    const dataPtr = this.mod.ccall("goss_alloc", "number", ["number"], [capacity]);
    const outWidthPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]);
    const outHeightPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]);
    this.captureInFlight = true;
    try {
      const status = await this.mod.ccall(
        "goss_engine_capture_frame",
        "number",
        ["number", "number", "number", "number", "number", "number"],
        [this.handle, session?.handle ?? 0, dataPtr, capacity, outWidthPtr, outHeightPtr],
        { async: true },
      );
      if (status !== GOSS_OK) throw new Error(`goss_engine_capture_frame failed: status ${status}`);
      const width = this.mod.getValue(outWidthPtr, "i32");
      const height = this.mod.getValue(outHeightPtr, "i32");
      const pixels = this.mod.HEAPU8.slice(dataPtr, dataPtr + width * height * 4);
      return { pixels, width, height };
    } finally {
      this.captureInFlight = false;
      this.mod.ccall("goss_free", null, ["number", "number"], [dataPtr, capacity]);
      this.mod.ccall("goss_free", null, ["number", "number"], [outWidthPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [outHeightPtr, 4]);
    }
  }

  /// goss_engine_capture_frame on the WebGPU build is an async
  /// (Asyncify-suspending) ccall - calling renderFrame while one is in
  /// flight would reenter the wasm module synchronously, which
  /// Asyncify does not support while already suspended.
  get isCaptureInFlight(): boolean {
    return this.captureInFlight;
  }

  /// PNG-encodes the current frame. Test/debug tooling: a real image
  /// beats a frame-sum heuristic for verifying a landmark-driven effect
  /// actually landed where it should, not just that something changed
  /// somewhere.
  async captureFrame(session: GossSession | null): Promise<string> {
    const { pixels, width: w, height: h } = await this.capturePixels(session);
    const out = document.createElement("canvas");
    out.width = w;
    out.height = h;
    const ctx = out.getContext("2d")!;
    const imageData = ctx.createImageData(w, h);
    if (this.gl) {
      const rowBytes = w * 4;
      for (let y = 0; y < h; y += 1) {
        const srcStart = (h - 1 - y) * rowBytes;
        imageData.data.set(pixels.subarray(srcStart, srcStart + rowBytes), y * rowBytes);
      }
    } else {
      imageData.data.set(pixels);
    }
    ctx.putImageData(imageData, 0, 0);
    return out.toDataURL("image/png");
  }

  /// The composited frame as packed bytes in a WebRTC format (BGRA or RGBA),
  /// the supported per-frame output for a live source. On the web the canvas is
  /// already a zero-copy source through captureStream(); reach for this only for
  /// raw pixels. NV12 is the native encoders' path - captureStream handles web.
  async captureLiveFrame(session: GossSession | null, format: GossPixelFormat = GossPixelFormat.Bgra8): Promise<{ pixels: Uint8Array; width: number; height: number }> {
    if (format !== GossPixelFormat.Bgra8 && format !== GossPixelFormat.Rgba8) {
      throw new Error("captureLiveFrame on web supports Bgra8 or Rgba8; use captureStream for a live track");
    }
    const { pixels, width, height } = await this.capturePixels(session);
    if (format === GossPixelFormat.Bgra8) {
      for (let i = 0; i + 3 < pixels.length; i += 4) {
        const red = pixels[i];
        pixels[i] = pixels[i + 2];
        pixels[i + 2] = red;
      }
    }
    return { pixels, width, height };
  }

  /// A high-resolution still of the composited frame at its own resolution
  /// (width and height 0) or a requested one, decoupled from the preview
  /// size, returned as the encoded image bytes. Wasm core only: the pure
  /// WebGL path renders in JS and has no core encoder to reach.
  async captureStill(session: GossSession | null, config: GossStillConfig = {}): Promise<Uint8Array> {
    if (this.gl) throw new Error("captureStill needs the wasm renderer");
    const cfgPtr = this.mod.ccall("goss_alloc", "number", ["number"], [28]);
    this.mod.setValue(cfgPtr, config.width ?? 0, "i32");
    this.mod.setValue(cfgPtr + 4, config.height ?? 0, "i32");
    this.mod.setValue(cfgPtr + 8, config.supersample ?? 0, "i32");
    this.mod.setValue(cfgPtr + 12, config.format ?? 0, "i32");
    this.mod.setValue(cfgPtr + 16, config.quality ?? 0, "i32");
    this.mod.setValue(cfgPtr + 20, config.colorSpace ?? 0, "i32");
    this.mod.setValue(cfgPtr + 24, config.bitDepth ?? 8, "i32");
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]);
    const widthPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]);
    const heightPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]);
    let dataPtr = 0;
    let capacity = 0;
    this.captureInFlight = true;
    try {
      // Probe for the encoded size, then capture into a buffer of that size.
      const probeArgs = ["number", "number", "number", "number", "number", "number", "number", "number"];
      const probeStatus = await this.mod.ccall(
        "goss_engine_capture_still",
        "number",
        probeArgs,
        [this.handle, session?.handle ?? 0, cfgPtr, 0, 0, lenPtr, widthPtr, heightPtr],
        { async: true },
      );
      capacity = this.mod.getValue(lenPtr, "i32");
      if (probeStatus === GOSS_OK && capacity === 0) return new Uint8Array(0);
      if (capacity <= 0) throw new Error(`goss_engine_capture_still probe failed: status ${probeStatus}`);
      dataPtr = this.mod.ccall("goss_alloc", "number", ["number"], [capacity]);
      const status = await this.mod.ccall(
        "goss_engine_capture_still",
        "number",
        probeArgs,
        [this.handle, session?.handle ?? 0, cfgPtr, dataPtr, capacity, lenPtr, widthPtr, heightPtr],
        { async: true },
      );
      if (status !== GOSS_OK) throw new Error(`goss_engine_capture_still failed: status ${status}`);
      const encoded = this.mod.getValue(lenPtr, "i32");
      return this.mod.HEAPU8.slice(dataPtr, dataPtr + encoded);
    } finally {
      this.captureInFlight = false;
      this.mod.ccall("goss_free", null, ["number", "number"], [cfgPtr, 28]);
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [widthPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [heightPtr, 4]);
      if (dataPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [dataPtr, capacity]);
    }
  }

  /// The composited frame encoded as a deterministic PNG - the same
  /// pixels, the same bytes - at the submitted frame's own resolution.
  /// captureStill is the configurable superset (a chosen size, JPEG, or a
  /// wider gamut); this is the plain PNG surface. Wasm core only.
  async capturePhoto(session: GossSession | null): Promise<Uint8Array> {
    return this.captureEncoded(
      "goss_engine_capture_photo",
      ["number", "number", "number", "number", "number", "number", "number"],
      (dataPtr, capacity, lenPtr, widthPtr, heightPtr) => [this.handle, session?.handle ?? 0, dataPtr, capacity, lenPtr, widthPtr, heightPtr],
    );
  }

  /// The composited frame as a platform photo: format 1 is JPEG at quality
  /// 1..100 (the engine's own encoder, present on web too), format 2 is HEIC
  /// (the native photo backend, GOSS_UNSUPPORTED on web). Lossy and not
  /// bit-stable across runs, so capturePhoto stays the deterministic path.
  async capturePhotoAs(session: GossSession | null, format: number, quality = 90): Promise<Uint8Array> {
    return this.captureEncoded(
      "goss_engine_capture_photo_as",
      ["number", "number", "number", "number", "number", "number", "number", "number", "number"],
      (dataPtr, capacity, lenPtr, widthPtr, heightPtr) => [this.handle, session?.handle ?? 0, format, quality, dataPtr, capacity, lenPtr, widthPtr, heightPtr],
    );
  }

  /// The probe-then-capture the encoded-photo ABI ops share: render and encode
  /// once into a one-byte buffer to learn the exact size (the encoders write
  /// out_len before rejecting a too-small capacity), then capture into a buffer
  /// of that size. Wasm core only, like captureStill; WebGL2 renders in JS.
  private async captureEncoded(
    callName: string,
    argTypes: string[],
    buildArgs: (dataPtr: number, capacity: number, lenPtr: number, widthPtr: number, heightPtr: number) => unknown[],
  ): Promise<Uint8Array> {
    if (this.gl) throw new Error(`${callName} needs the wasm renderer`);
    const mod = this.mod;
    const lenPtr = mod.ccall("goss_alloc", "number", ["number"], [4]);
    const widthPtr = mod.ccall("goss_alloc", "number", ["number"], [4]);
    const heightPtr = mod.ccall("goss_alloc", "number", ["number"], [4]);
    // A one-byte buffer keeps the probe past the ABI's null-pointer guard so
    // the encoder runs and reports the real size through lenPtr.
    const probePtr = mod.ccall("goss_alloc", "number", ["number"], [1]);
    let dataPtr = 0;
    let capacity = 0;
    this.captureInFlight = true;
    try {
      const probeStatus = await mod.ccall(callName, "number", argTypes, buildArgs(probePtr, 0, lenPtr, widthPtr, heightPtr), { async: true });
      capacity = mod.getValue(lenPtr, "i32");
      if (capacity === 0) return new Uint8Array(0);
      if (capacity < 0) throw new Error(`${callName} probe failed: status ${probeStatus}`);
      dataPtr = mod.ccall("goss_alloc", "number", ["number"], [capacity]);
      const status = await mod.ccall(callName, "number", argTypes, buildArgs(dataPtr, capacity, lenPtr, widthPtr, heightPtr), { async: true });
      if (status !== GOSS_OK) throw new Error(`${callName} failed: status ${status}`);
      const encoded = mod.getValue(lenPtr, "i32");
      return mod.HEAPU8.slice(dataPtr, dataPtr + encoded);
    } finally {
      this.captureInFlight = false;
      mod.ccall("goss_free", null, ["number", "number"], [probePtr, 1]);
      mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
      mod.ccall("goss_free", null, ["number", "number"], [widthPtr, 4]);
      mod.ccall("goss_free", null, ["number", "number"], [heightPtr, 4]);
      if (dataPtr !== 0) mod.ccall("goss_free", null, ["number", "number"], [dataPtr, capacity]);
    }
  }

  async readCenterPixel(session: GossSession | null): Promise<Uint8Array> {
    const { pixels, width, height } = await this.capturePixels(session);
    const offset = (Math.floor(height / 2) * width + Math.floor(width / 2)) * 4;
    return pixels.slice(offset, offset + 4);
  }

  /// Sums every RGBA byte over the whole canvas - courser but far more
  /// robust than one fixed pixel, since a synthetic test pattern
  /// (Chrome's fake capture device) is free to put its "lit" content
  /// anywhere, leaving any single coordinate dark for long stretches.
  async readFrameSum(session: GossSession | null): Promise<number> {
    const { pixels } = await this.capturePixels(session);
    let sum = 0;
    for (const value of pixels) sum += value;
    return sum;
  }



  /// What the engine is doing now, as against what it was asked for. Every
  /// field is measured. The u64 fields are read as their low word, which holds
  /// the whole count at any rate this engine reaches.
  /// What this build's media backend declares it encodes, as bit sets over the
  /// codec and container enums, so a page asks rather than assuming.
  mediaCapabilities(): GossMediaCapabilities | null {
    const bytes = 8 * 4;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    try {
      if (this.mod.ccall("goss_engine_media_capabilities", "number", ["number", "number"], [this.handle, ptr]) !== GOSS_OK) return null;
      const w = (offset: number) => this.mod.HEAPU32[(ptr + offset) >> 2];
      return {
        videoCodecs: w(0),
        audioCodecs: w(4),
        containers: w(8),
        maxWidth: w(12),
        maxHeight: w(16),
        maxBitDepth: w(20),
        hdr: w(24) !== 0,
        zeroCopy: w(28) !== 0,
      };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
    }
  }

  /// Everything capturable. Empty where permission has not been granted, so
  /// prompt rather than treating it as an error.
  screens(): GossScreenSurface[] {
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const entryPtr = this.mod.ccall("goss_alloc", "number", ["number"], [40]) as number;
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    const out: GossScreenSurface[] = [];
    try {
      if (this.mod.ccall("goss_engine_screen_count", "number", ["number", "number"], [this.handle, countPtr]) !== GOSS_OK) return out;
      const count = this.mod.HEAPU32[countPtr >> 2];
      for (let i = 0; i < count; i += 1) {
        if (this.mod.ccall("goss_engine_screen_at", "number", ["number", "number", "number"], [this.handle, i, entryPtr]) !== GOSS_OK) continue;
        const f = (off: number) => this.mod.HEAPF32[(entryPtr + off) >> 2];
        const u = (off: number) => this.mod.HEAPU32[(entryPtr + off) >> 2];
        this.mod.ccall("goss_engine_screen_title", "number", ["number", "number", "number", "number", "number"], [this.handle, i, 0, 0, lenPtr]);
        const needed = this.mod.HEAPU32[lenPtr >> 2];
        let title = "";
        if (needed > 0) {
          const titlePtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
          try {
            if (this.mod.ccall("goss_engine_screen_title", "number", ["number", "number", "number", "number", "number"], [this.handle, i, titlePtr, needed, lenPtr]) === GOSS_OK) {
              title = new TextDecoder().decode(this.mod.HEAPU8.subarray(titlePtr, titlePtr + needed));
            }
          } finally {
            this.mod.ccall("goss_free", null, ["number", "number"], [titlePtr, needed]);
          }
        }
        out.push({ id: u(0), kind: u(8), title, logicalWidth: f(12), logicalHeight: f(16), originX: f(20), originY: f(24), scale: f(28) });
      }
      return out;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [entryPtr, 40]);
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 8]);
    }
  }

  /// The operators a model needs that this build does not implement. An empty
  /// list means the model runs; anything in it names exactly what is missing.
  mlOpSupport(model: Uint8Array): string[] {
    const modelPtr = this.mod.ccall("goss_alloc", "number", ["number"], [model.length]) as number;
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    this.mod.HEAPU8.set(model, modelPtr);
    let capacity = 256;
    try {
      while (capacity <= 1 << 16) {
        const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [capacity]) as number;
        try {
          const status = this.mod.ccall(
            "goss_ml_op_support",
            "number",
            ["number", "number", "number", "number", "number"],
            [modelPtr, model.length, outPtr, capacity, lenPtr],
          ) as number;
          if (status !== GOSS_OK && status !== GOSS_AGAIN) return [];
          const needed = this.mod.HEAPU32[lenPtr >> 2];
          if (needed <= capacity) {
            const text = new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed));
            return text.split("\n").filter((line) => line.length !== 0);
          }
          capacity = needed;
        } finally {
          this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, capacity]);
        }
      }
      return [];
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [modelPtr, model.length]);
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 8]);
    }
  }

  engineReport(): GossEngineReport | null {
    const bytes = ENGINE_REPORT_BYTES;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    try {
      if (this.mod.ccall("goss_engine_read_report", "number", ["number", "number"], [this.handle, ptr]) !== 0) return null;
      // The low word of each u64 is the whole count at any size this engine
      // reaches, and reading it avoids a BigInt in the hot read.
      const w = (offset: number) => this.mod.HEAPU32[(ptr + offset) >> 2];
      return {
        rendererBackend: w(0),
        zeroCopyImport: w(4) !== 0,
        texturePoolCapacity: w(8),
        texturePoolLive: w(12),
        texturePoolPeak: w(16),
        texturePoolExhausted: w(20),
        stagingPoolCapacity: w(24),
        stagingPoolLive: w(28),
        stagingPoolPeak: w(32),
        stagingPoolExhausted: w(36),
        texturePoolBins: w(40),
        texturePoolBinsRefused: w(44),
        stagingPoolBins: w(48),
        bgfxLiveBytes: w(56),
        bgfxAllocCallsLastFrame: w(64),
        bgfxBytesLastFrame: w(72),
      };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
    }
  }

  destroy(): void {
    this.mod.ccall("goss_engine_destroy", null, ["number"], [this.handle]);
    // The renderer is gone now, so bgfx no longer references the selector.
    if (this.selectorPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [this.selectorPtr, this.selectorCapacity]);
    this.selectorPtr = 0;
    this.selectorCapacity = 0;
  }
}

/// Declarative camera-hardware intent. The engine normalizes every field; the
/// page reads it back and applies it via getUserMedia track constraints. Modes:
/// flash 0 off/1 on/2 auto; focus 0 auto/1 locked/2 point; exposure 0 auto/1
/// locked. Points normalized 0..1.
export interface GossCameraControls {
  flashMode: number;
  torch: number;
  focusMode: number;
  exposureMode: number;
  focusPointX: number;
  focusPointY: number;
  exposureLinked: number;
  exposurePointX: number;
  exposurePointY: number;
  exposureBiasEv: number;
  zoomFactor: number;
  maxZoomFactor: number;
  mirrorSavePolicy: number;
}

/// The temporal filter every landmark stream runs through; the defaults are the engine's.
export interface GossTrackingFilter {
  minCutoffHz: number;
  beta: number;
  derivativeCutoffHz: number;
  predictionMs: number;
  holdMs: number;
  enabled: number;
}

export interface GossRecordingPolicy {
  maxDurationMs: number;
  minClipMs: number;
  segmentMode: number;
  loopPlayback: number;
  speedPreset: number;
  micMuted: number;
  saveOriginal: number;
  stabilization: number;
}

export interface GossCaptureUi {
  gridMode: number;
  levelIndicator: number;
  shutterMode: number;
  countdownS: number;
  nightMode: number;
  screenFlashMode: number;
  screenFlashIntensity: number;
  screenFlashWarmth: number;
}

/// Per-preview runtime: frame submission, beauty, tracking, lens. Owns
/// its own scratch allocations (frame descriptor, pixel buffer,
/// landmarks) rather than one shared per-engine pool - matches every
/// other SDK's own per-session confinement.
/// What the engine is doing now, as against what it was asked for.
export interface GossEngineReport {
  rendererBackend: number;
  zeroCopyImport: boolean;
  texturePoolCapacity: number;
  texturePoolLive: number;
  texturePoolPeak: number;
  texturePoolExhausted: number;
  stagingPoolCapacity: number;
  stagingPoolLive: number;
  stagingPoolPeak: number;
  stagingPoolExhausted: number;
  texturePoolBins: number;
  texturePoolBinsRefused: number;
  stagingPoolBins: number;
  bgfxLiveBytes: number;
  bgfxAllocCallsLastFrame: number;
  bgfxBytesLastFrame: number;
}

/// The ABI major these bindings were generated against: handing the engine its own
/// version back would always match and test nothing. The major, not the whole version,
/// because only the major decides compatibility. Held to the header by the abi gate.
const GOSS_ABI_MAJOR = 0;
/** Advances with every approved incompatible change while the major stays at
 * zero. A build against another revision is refused. */
const GOSS_ABI_COMPAT = 3;

/// What a report struct measures, checked against the engine's own layout.
const ENGINE_REPORT_BYTES = 80;
const SESSION_REPORT_BYTES = 88;

/// This session's counters: work asked for against work done.
export interface GossSessionReport {
  framesSubmitted: number;
  framesRendered: number;
  degradeLevel: GossDegradeLevel;
  degradeTransitions: number;
  faceAnalysis: number;
  handAnalysis: number;
  poseAnalysis: number;
  segmentationAnalysis: number;
  mlAnalysis: number;
  nodesDegraded: number;
  nodeReportsLost: number;
  scriptFaults: number;
  /// A model rail's frame buffer growing mid-run; steady state is zero.
  mlPlanGrowths: number;
  mlPlanBytes: number;
}

/// What a lens node is doing, as against what its manifest asked for.
export enum GossNodeState {
  Ready = 0,
  Degraded = 1,
  Failed = 2,
}

/// Why a node is not ready.
export enum GossNodeReason {
  None = 0,
  OutOfMemory = 1,
  AssetMissing = 2,
  AssetMalformed = 3,
  AssetTooLarge = 4,
  ShaderMissing = 5,
  ShaderLinkFailed = 6,
  ModelRejected = 7,
  ModelUnsupported = 8,
  CapabilityUnavailable = 9,
  ConstraintFailed = 10,
}

/// One lens node that is not doing what its manifest asked.
export interface GossNodeReport {
  id: string;
  nodeIndex: number;
  state: GossNodeState;
  reason: GossNodeReason;
}

export class GossSession {
  private worldScratchPtr = 0;
  private worldScratchLen = 0;
  private frameWidth = 0;
  private frameHeight = 0;
  /// Some cameras (certain external/virtual devices on macOS) hand the
  /// browser frames pre-rotated 180 degrees. Carried as a quarter-turn
  /// count on the submitted frame's own flags, the same mechanism
  /// every other SDK uses for sensor orientation.
  private videoFlipped = false;
  private whitenLutsLoaded = 0;
  private lipstickTextureLoaded = false;
  private blushTextureLoaded = false;
  /// Reused across frames, grown on resize rather than alloc/freed every
  /// tick - the frame descriptor is a fixed 32 bytes, the pixel buffer
  /// tracks the video's current resolution.
  private frameDescPtr: number;
  private framePlanesPtr = 0;
  private framePixelsPtr = 0;
  private framePixelsCapacity = 0;
  /// Fixed capacity: GOSS_FACE_LANDMARK_COUNT never changes.
  private landmarksPtr: number;
  /// Fixed layout, reused every tick like the frame descriptor.
  private signalsPtr: number;
  /// Fixed capacity: the segmentation mask is always mask_side squared.
  private segmentationMaskPtr: number;
  /// A reusable wasm scratch the per-frame submit and readback paths slice
  /// instead of goss_alloc/goss_free each call; grown to the largest frame,
  /// freed in destroy() - no per-call wasm heap churn.
  private scratchPtr = 0;
  private scratchCapacity = 0;
  private lensChangeInFlight = false;

  private constructor(
    private readonly mod: EngineModule,
    readonly handle: number,
  ) {
    this.frameDescPtr = mod.ccall("goss_alloc", "number", ["number"], [32]);
    this.landmarksPtr = mod.ccall("goss_alloc", "number", ["number"], [GOSS_FACE_LANDMARK_COUNT * 3 * 4]);
    this.signalsPtr = mod.ccall("goss_alloc", "number", ["number"], [LENS_SIGNALS_BYTES]);
    this.segmentationMaskPtr = mod.ccall("goss_alloc", "number", ["number"], [GOSS_SEGMENTATION_MASK_SIDE * GOSS_SEGMENTATION_MASK_SIDE * 4]);
  }

  /// The reusable scratch grown to at least `bytes`, returning its wasm
  /// pointer. Grows only when a larger frame arrives, so the steady path
  /// never touches the wasm allocator.
  private scratch(bytes: number): number {
    if (bytes > this.scratchCapacity) {
      if (this.scratchPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [this.scratchPtr, this.scratchCapacity]);
      this.scratchPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
      this.scratchCapacity = this.scratchPtr === 0 ? 0 : bytes;
      if (this.scratchPtr === 0) throw new Error("wasm allocation failed");
    }
    return this.scratchPtr;
  }

  static create(engine: GossEngine, config?: GossSessionConfig): GossSession {
    const mod = engine.module;
    let configPtr = 0;
    if (config) {
      configPtr = mod.ccall("goss_alloc", "number", ["number"], [8]);
      mod.setValue(configPtr, config.frameBudgetUs ?? 0, "i32");
      mod.setValue(configPtr + 4, 0, "i32");
    }
    const sessionOut = mod.ccall("goss_alloc", "number", ["number"], [4]);
    const status = mod.ccall("goss_session_create", "number", ["number", "number", "number"], [engine.handle, configPtr, sessionOut]);
    const handle = mod.getValue(sessionOut, "i32");
    mod.ccall("goss_free", null, ["number", "number"], [sessionOut, 4]);
    if (configPtr !== 0) mod.ccall("goss_free", null, ["number", "number"], [configPtr, 8]);
    if (status !== GOSS_OK) throw new Error(`session create failed: ${status}`);
    return new GossSession(mod, handle);
  }

  setWhiten(amount: number): void {
    this.setBeauty(GossBeautyEffect.Whiten, this.whitenLutsLoaded === 4 ? amount : 0);
  }

  setSmooth(amount: number): void {
    this.setBeauty(GossBeautyEffect.Smooth, amount);
  }

  setThinFace(amount: number): void {
    this.setBeauty(GossBeautyEffect.ThinFace, amount);
  }

  setBigEye(amount: number): void {
    this.setBeauty(GossBeautyEffect.BigEye, amount);
  }

  setLipstick(amount: number): void {
    this.setBeauty(GossBeautyEffect.Lipstick, this.lipstickTextureLoaded ? amount : 0);
  }

  setBlush(amount: number): void {
    this.setBeauty(GossBeautyEffect.Blush, this.blushTextureLoaded ? amount : 0);
  }

  setBeauty(effect: GossBeautyEffect, amount: number): void {
    this.mod.ccall("goss_session_set_beauty", "number", ["number", "number", "number"], [this.handle, effect, amount]);
  }

  /// Activates a lens from its manifest JSON directly (goss_session_
  /// activate_lens, not the directory-based variant) - the only
  /// activation path this build actually supports: has_file_io is
  /// comptime-false for every wasm target, so goss_session_activate_lens_
  /// from_directory always reports unsupported here, and shader.pass/
  /// lut.pass/blend.pass nodes need compiled resources a bundle
  /// directory would provide that this SDK has no way to supply yet.
  /// A lens built entirely from beauty.* nodes (beauty-baseline, say)
  /// activates and runs for real regardless, since those go through
  /// applyWebBeautyChain's own embedded shaders, not a per-lens one.
  /// Activates a lens, resolving false when it is live but a node the manifest did
  /// not mark optional could not do what it asked; nodeReports says which and why.
  /// On the WebGPU build this suspends and creates work that reaches Dawn, so not
  /// awaiting left the module suspended and the next render reentered it.
  async activateLens(manifestJson: string): Promise<boolean> {
    const bytes = new TextEncoder().encode(manifestJson);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]);
    this.mod.HEAPU8.set(bytes, ptr);
    this.lensChangeInFlight = true;
    try {
      const status = (await this.mod.ccall(
        "goss_session_activate_lens",
        "number",
        ["number", "number", "number"],
        [this.handle, ptr, bytes.length],
        { async: true },
      )) as number;
      return status === GOSS_OK;
    } finally {
      this.lensChangeInFlight = false;
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length]);
    }
  }

  /// Deactivation destroys the same resources, so it suspends for the same
  /// reason and is awaited for the same reason.
  async deactivateLens(): Promise<void> {
    this.lensChangeInFlight = true;
    try {
      await this.mod.ccall("goss_session_deactivate_lens", null, ["number"], [this.handle], { async: true });
    } finally {
      this.lensChangeInFlight = false;
    }
  }

  /// True while an activation or deactivation is unwound. A render during that
  /// window reenters a suspended module, which Asyncify cannot do, so a caller
  /// driving its own frame loop skips the frame rather than calling in.
  get isLensChangeInFlight(): boolean {
    return this.lensChangeInFlight;
  }

  /// Advances the active lens's triggers/param ramps by dtUs, evaluating
  /// them against signals - omitted fields read as false/zero, so a bare
  /// tickLens(dtUs) only fires triggers with no `when` gate.
  tickLens(dtUs: number, signals: GossLensSignals = {}): void {
    const ptr = this.signalsPtr;
    this.mod.HEAPU8.fill(0, ptr, ptr + LENS_SIGNALS_BYTES);
    this.mod.HEAPU8[ptr] = signals.hasFace ? 1 : 0;
    this.mod.HEAPU8[ptr + 1] = signals.handsPresent ? 1 : 0;
    this.mod.HEAPU8[ptr + 2] = signals.tap ? 1 : 0;
    this.mod.setValue(ptr + 8, signals.worldTrackingState ?? 0, "double");
    this.mod.setValue(ptr + 16, signals.audioLevel ?? 0, "double");
    if (signals.blendshapes) {
      const base = (ptr + 24) >> 2;
      const count = Math.min(GOSS_FACE_BLENDSHAPE_COUNT, signals.blendshapes.length);
      for (let at = 0; at < count; at += 1) this.mod.HEAPF32[base + at] = signals.blendshapes[at]!;
    }
    this.mod.ccall("goss_session_tick_lens", "number", ["number", "number", "number"], [this.handle, dtUs, ptr]);
  }

  /// Reads a live parameter of the active lens by name, including whatever a
  /// script node last wrote. Null with no active lens or no such parameter.
  parameterValue(name: string): number | null {
    const bytes = new TextEncoder().encode(name);
    const namePtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]);
    this.mod.HEAPU8.set(bytes, namePtr);
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]);
    const status = this.mod.ccall("goss_session_parameter_value", "number", ["number", "number", "number", "number"], [this.handle, namePtr, bytes.length, outPtr]);
    const value = status === 0 ? this.mod.getValue(outPtr, "float") : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [namePtr, bytes.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return value;
  }

  /// Writes a live parameter of the active lens by name, clamped into the range
  /// the manifest declares: what a strength or amount dial calls as it moves.
  setParameter(name: string, value: number): boolean {
    const bytes = new TextEncoder().encode(name);
    const namePtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]);
    this.mod.HEAPU8.set(bytes, namePtr);
    const status = this.mod.ccall("goss_session_set_parameter", "number", ["number", "number", "number", "number"], [this.handle, namePtr, bytes.length, value]);
    this.mod.ccall("goss_free", null, ["number", "number"], [namePtr, bytes.length]);
    return status === 0;
  }

  /// What the lens worn now needs of its host before it can draw, as the
  /// GOSS_LENS_WANTS_* bits; null with no lens on, which is not the same as a
  /// lens that needs nothing.
  lensRequirements(): number | null {
    const ptr = this.scratch(4);
    const status = this.mod.ccall("goss_session_lens_requirements", "number", ["number", "number"], [this.handle, ptr]);
    if (status !== 0) return null;
    return new DataView(this.mod.HEAPU8.buffer, ptr, 4).getUint32(0, true);
  }

  /// Raycasts a normalized screen point (0..1, origin top-left) against the
  /// tracked ground plane, returning the world hit position [x, y, z], or null
  /// until world tracking is live and the ray meets the plane. A tap-to-place
  /// lens polls this and drops an anchor at the hit.
  hitTest(x: number, y: number): [number, number, number] | null {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]);
    const status = this.mod.ccall("goss_session_hit_test", "number", ["number", "number", "number", "number"], [this.handle, x, y, outPtr]);
    const w = outPtr >> 2;
    const hit: [number, number, number] | null = status === 0 ? [this.mod.HEAPF32[w]!, this.mod.HEAPF32[w + 1]!, this.mod.HEAPF32[w + 2]!] : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 12]);
    return hit;
  }

  /// Submits the device's pre-scanned world mesh (scene reconstruction, a VPS
  /// scan) in world space: vertices are xyz triples and indices name three
  /// vertices per triangle. Passing empty arrays clears the stored mesh.
  submitWorldMesh(vertices: Float32Array, indices: Uint32Array): void {
    const vPtr = this.mod.ccall("goss_alloc", "number", ["number"], [vertices.length * 4 || 4]) as number;
    this.mod.HEAPF32.set(vertices, vPtr / 4);
    const iPtr = this.mod.ccall("goss_alloc", "number", ["number"], [indices.length * 4 || 4]) as number;
    this.mod.HEAPU32.set(indices, iPtr / 4);
    const args = ["number", "number", "number", "number", "number"];
    this.mod.ccall("goss_session_submit_world_mesh", "number", args, [this.handle, vPtr, vertices.length / 3, iPtr, indices.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [vPtr, vertices.length * 4 || 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [iPtr, indices.length * 4 || 4]);
  }

  /// Casts a world-space ray against the submitted world mesh, returning the
  /// nearest surface hit `{ point, distance }`, or null when no mesh is
  /// submitted or the ray misses. A tap-to-place lens anchors content there.
  /// Decodes a PNG to packed RGBA8 through the decoder the engine already carries,
  /// for a caller holding an encoded image and none of its own.
  /** An OpenEXR scanline image as interleaved R G B A reals, through the reader the engine
   *  carries. Null when the bytes are not an image it reads. */
  decodeExr(bytes: Uint8Array): { rgba: Float32Array; width: number; height: number } | null {
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length || 4]) as number;
    const wPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const hPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    const unsupportedPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    let outPtr = 0;
    let needed = 0;
    try {
      this.mod.HEAPU8.set(bytes, inPtr);
      const args = ["number", "number", "number", "number", "number", "number", "number", "number"];
      this.mod.ccall("goss_engine_decode_exr", "number", args, [inPtr, bytes.length, 0, 0, wPtr, hPtr, lenPtr, unsupportedPtr]);
      needed = this.mod.HEAPU32[lenPtr >> 2]!;
      if (needed === 0) return null;
      outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed * 4]) as number;
      if (this.mod.ccall("goss_engine_decode_exr", "number", args, [inPtr, bytes.length, outPtr, needed, wPtr, hPtr, lenPtr, unsupportedPtr]) !== GOSS_OK) return null;
      return {
        rgba: new Float32Array(this.mod.HEAPU8.buffer, outPtr, needed).slice(),
        width: this.mod.HEAPU32[wPtr >> 2]!,
        height: this.mod.HEAPU32[hPtr >> 2]!,
      };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length || 4]);
      if (outPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed * 4]);
      for (const [ptr, size] of [[wPtr, 4], [hPtr, 4], [lenPtr, 8], [unsupportedPtr, 4]] as const) {
        this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
      }
    }
  }

  /** Interleaved R G B A reals written as an OpenEXR scanline image, half or float channels,
   *  deflated a line at a time. Null when the size is not one. */
  encodeExr(width: number, height: number, rgba: Float32Array, half = true): Uint8Array | null {
    if (rgba.length !== width * height * 4) return null;
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [rgba.length * 4]) as number;
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    let outPtr = 0;
    let needed = 0;
    try {
      this.mod.HEAPU8.set(new Uint8Array(rgba.buffer, rgba.byteOffset, rgba.byteLength), inPtr);
      const args = ["number", "number", "number", "number", "number", "number", "number"];
      this.mod.ccall("goss_engine_encode_exr", "number", args, [width, height, inPtr, half ? 1 : 0, 0, 0, lenPtr]);
      needed = this.mod.HEAPU32[lenPtr >> 2]!;
      if (needed === 0) return null;
      outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      if (this.mod.ccall("goss_engine_encode_exr", "number", args, [width, height, inPtr, half ? 1 : 0, outPtr, needed, lenPtr]) !== GOSS_OK) return null;
      return this.mod.HEAPU8.slice(outPtr, outPtr + needed);
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, rgba.length * 4]);
      if (outPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 8]);
    }
  }

  decodePng(bytes: Uint8Array): { rgba: Uint8Array; width: number; height: number } | null {
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number;
    const wPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const hPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    let outPtr = 0;
    let needed = 0;
    try {
      this.mod.HEAPU8.set(bytes, inPtr);
      const args = ["number", "number", "number", "number", "number", "number", "number"];
      this.mod.ccall("goss_engine_decode_png", "number", args, [inPtr, bytes.length, 0, 0, wPtr, hPtr, lenPtr]);
      needed = this.mod.HEAPU32[lenPtr >> 2]!;
      if (needed === 0) return null;
      outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      if (this.mod.ccall("goss_engine_decode_png", "number", args, [inPtr, bytes.length, outPtr, needed, wPtr, hPtr, lenPtr]) !== GOSS_OK) return null;
      return {
        rgba: this.mod.HEAPU8.slice(outPtr, outPtr + needed),
        width: this.mod.HEAPU32[wPtr >> 2]!,
        height: this.mod.HEAPU32[hPtr >> 2]!,
      };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, bytes.length]);
      if (outPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
      for (const [ptr, size] of [[wPtr, 4], [hPtr, 4], [lenPtr, 8]] as const) {
        this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
      }
    }
  }

  /// A walkable route over the submitted world mesh, so an agent walks content
  /// across real scanned ground. Null when no mesh is submitted or no route exists.
  pathAcrossWorld(start: [number, number, number], goal: [number, number, number]): [number, number, number][] | null {
    const capacity = 256;
    const aPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const bPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const outBytes = capacity * 12;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [outBytes]) as number;
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      this.mod.HEAPF32.set(start, aPtr / 4);
      this.mod.HEAPF32.set(goal, bPtr / 4);
      const args = ["number", "number", "number", "number", "number", "number"];
      if (this.mod.ccall("goss_session_path_across_world", "number", args, [this.handle, aPtr, bPtr, outPtr, capacity, countPtr]) !== GOSS_OK) return null;
      const found = Math.min(this.mod.HEAPU32[countPtr >> 2]!, capacity);
      const out: [number, number, number][] = [];
      for (let i = 0; i < found; i += 1) {
        const w = (outPtr >> 2) + i * 3;
        out.push([this.mod.HEAPF32[w]!, this.mod.HEAPF32[w + 1]!, this.mod.HEAPF32[w + 2]!]);
      }
      return out;
    } finally {
      for (const [ptr, bytes] of [[aPtr, 12], [bPtr, 12], [outPtr, outBytes], [countPtr, 8]] as const) {
        this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
      }
    }
  }

  /// What a submitted plane is, as a named kind rather than the platform's own
  /// number, and whether a thing can rest on it.
  planeKind(planeId: number): { kind: number; bearing: boolean } | null {
    const kindPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const bearingPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    try {
      const args = ["number", "number", "number", "number"];
      if (this.mod.ccall("goss_session_plane_kind", "number", args, [this.handle, planeId, kindPtr, bearingPtr]) !== GOSS_OK) return null;
      return { kind: this.mod.HEAPU32[kindPtr >> 2]!, bearing: this.mod.HEAPU32[bearingPtr >> 2] === 1 };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [kindPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [bearingPtr, 4]);
    }
  }

  /// The plane this session would call the floor: the lowest bearing surface it
  /// has been shown, or null when it has been shown none.
  floorPlaneId(): number | null {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      if (this.mod.ccall("goss_session_floor_plane", "number", ["number", "number"], [this.handle, ptr]) !== GOSS_OK) return null;
      return this.mod.HEAPU32[ptr >> 2]!;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 8]);
    }
  }

  /// Where a footprint fits, best surface first: the bearing plane with the most
  /// room left afterwards. An empty array is an answer.
  placeOn(
    item: { width: number; depth: number; height?: number },
    occupants: { planeId: number; x: number; z: number; width: number; depth: number }[] = [],
  ): { planeId: number; position: [number, number, number]; freeFraction: number }[] {
    const itemPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const occupantBytes = occupants.length * 24;
    const occupantPtr = occupants.length === 0 ? 0 : (this.mod.ccall("goss_alloc", "number", ["number"], [occupantBytes]) as number);
    const capacity = 32;
    const outBytes = capacity * 24;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [outBytes]) as number;
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      this.mod.HEAPF32.set([item.width, item.depth, item.height ?? 0], itemPtr / 4);
      // Each occupant is a u64 id then four floats: the id is written as two words
      // because the heap view is 32-bit and an id past 2^32 is not a plane id any
      // platform hands out.
      occupants.forEach((o, i) => {
        const base = occupantPtr + i * 24;
        this.mod.HEAPU32[base >> 2] = o.planeId;
        this.mod.HEAPU32[(base >> 2) + 1] = 0;
        this.mod.HEAPF32.set([o.x, o.z, o.width, o.depth], (base + 8) / 4);
      });
      const args = ["number", "number", "number", "number", "number", "number", "number"];
      const status = this.mod.ccall("goss_session_place_on", "number", args, [this.handle, itemPtr, occupantPtr, occupants.length, outPtr, capacity, countPtr]) as number;
      if (status !== GOSS_OK && status !== GOSS_AGAIN) return [];
      const found = Math.min(this.mod.HEAPU32[countPtr >> 2]!, capacity);
      const out: { planeId: number; position: [number, number, number]; freeFraction: number }[] = [];
      for (let i = 0; i < found; i += 1) {
        const base = outPtr + i * 24;
        const floats = (base + 8) / 4;
        out.push({
          planeId: this.mod.HEAPU32[base >> 2]!,
          position: [this.mod.HEAPF32[floats]!, this.mod.HEAPF32[floats + 1]!, this.mod.HEAPF32[floats + 2]!],
          freeFraction: this.mod.HEAPF32[floats + 3]!,
        });
      }
      return out;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [itemPtr, 12]);
      if (occupantPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [occupantPtr, occupantBytes]);
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, outBytes]);
      this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 8]);
    }
  }

  /// Point to point in metres with its uncertainty. `known` is false when either
  /// end vouched for no accuracy, so a sigma of zero is never read as certainty.
  measureBetween(
    from: [number, number, number],
    to: [number, number, number],
    fromAccuracyM = 0,
    toAccuracyM = 0,
  ): { metres: number; sigma: number; known: boolean } | null {
    const aPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const bPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const valuePtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const sigmaPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const knownPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    try {
      this.mod.HEAPF32.set(from, aPtr / 4);
      this.mod.HEAPF32.set(to, bPtr / 4);
      const args = ["number", "number", "number", "number", "number", "number", "number", "number"];
      const status = this.mod.ccall("goss_session_measure_between", "number", args, [this.handle, aPtr, fromAccuracyM, bPtr, toAccuracyM, valuePtr, sigmaPtr, knownPtr]) as number;
      if (status !== GOSS_OK) return null;
      return {
        metres: this.mod.HEAPF32[valuePtr >> 2]!,
        sigma: this.mod.HEAPF32[sigmaPtr >> 2]!,
        known: this.mod.HEAPU32[knownPtr >> 2] === 1,
      };
    } finally {
      for (const [ptr, bytes] of [[aPtr, 12], [bPtr, 12], [valuePtr, 4], [sigmaPtr, 4], [knownPtr, 4]] as const) {
        this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
      }
    }
  }

  /// What this device can offer another: one landmark per world anchor it holds,
  /// in its own frame. A pose never crosses.
  sharedLandmarks(): { id: number; position: [number, number, number]; confidence: number }[] {
    const capacity = 32;
    const bytes = capacity * 24;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      const args = ["number", "number", "number", "number"];
      const status = this.mod.ccall("goss_session_shared_landmarks", "number", args, [this.handle, outPtr, capacity, countPtr]) as number;
      if (status !== GOSS_OK && status !== GOSS_AGAIN) return [];
      const found = Math.min(this.mod.HEAPU32[countPtr >> 2]!, capacity);
      const out: { id: number; position: [number, number, number]; confidence: number }[] = [];
      for (let i = 0; i < found; i += 1) {
        const base = outPtr + i * 24;
        const floats = (base + 8) / 4;
        out.push({
          id: this.mod.HEAPU32[base >> 2]!,
          position: [this.mod.HEAPF32[floats]!, this.mod.HEAPF32[floats + 1]!, this.mod.HEAPF32[floats + 2]!],
          confidence: this.mod.HEAPF32[floats + 3]!,
        });
      }
      return out;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, bytes]);
      this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 8]);
    }
  }

  /// The transform from the sender's origin into this one, column-major, with the
  /// fit it achieved. Null when fewer than three landmarks matched, which cannot
  /// fix a rigid transform.
  alignShared(theirs: { id: number; position: [number, number, number]; confidence?: number }[]): { transform: Float32Array; rmsError: number; matched: number } | null {
    const bytes = Math.max(theirs.length, 1) * 24;
    const listPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    const transformPtr = this.mod.ccall("goss_alloc", "number", ["number"], [64]) as number;
    const rmsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const matchedPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    try {
      theirs.forEach((l, i) => {
        const base = listPtr + i * 24;
        this.mod.HEAPU32[base >> 2] = l.id;
        this.mod.HEAPU32[(base >> 2) + 1] = 0;
        this.mod.HEAPF32.set([l.position[0], l.position[1], l.position[2], l.confidence ?? 1], (base + 8) / 4);
      });
      const args = ["number", "number", "number", "number", "number", "number"];
      const status = this.mod.ccall("goss_session_align_shared", "number", args, [this.handle, listPtr, theirs.length, transformPtr, rmsPtr, matchedPtr]) as number;
      if (status !== GOSS_OK) return null;
      return {
        transform: this.mod.HEAPF32.slice(transformPtr >> 2, (transformPtr >> 2) + 16),
        rmsError: this.mod.HEAPF32[rmsPtr >> 2]!,
        matched: this.mod.HEAPU32[matchedPtr >> 2]!,
      };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [listPtr, bytes]);
      this.mod.ccall("goss_free", null, ["number", "number"], [transformPtr, 64]);
      this.mod.ccall("goss_free", null, ["number", "number"], [rmsPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [matchedPtr, 4]);
    }
  }

  raycastWorldMesh(origin: [number, number, number], direction: [number, number, number]): { point: [number, number, number]; distance: number } | null {
    const oPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    this.mod.HEAPF32.set(origin, oPtr / 4);
    const dPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    this.mod.HEAPF32.set(direction, dPtr / 4);
    const pPtr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const distPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const args = ["number", "number", "number", "number", "number"];
    const status = this.mod.ccall("goss_session_raycast_world_mesh", "number", args, [this.handle, oPtr, dPtr, pPtr, distPtr]) as number;
    const pw = pPtr >> 2;
    const result = status === 0
      ? { point: [this.mod.HEAPF32[pw]!, this.mod.HEAPF32[pw + 1]!, this.mod.HEAPF32[pw + 2]!] as [number, number, number], distance: this.mod.HEAPF32[distPtr >> 2]! }
      : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [oPtr, 12]);
    this.mod.ccall("goss_free", null, ["number", "number"], [dPtr, 12]);
    this.mod.ccall("goss_free", null, ["number", "number"], [pPtr, 12]);
    this.mod.ccall("goss_free", null, ["number", "number"], [distPtr, 4]);
    return result;
  }

  /// Feeds interleaved f32 PCM into the session's own level and beat
  /// analysis, which drives the audio.level and audio.beat lens triggers.
  /// samples holds frameCount * channels floats; timestampUs is carried for a
  /// muxed recording track, unused by the web preview path.
  submitAudio(samples: Float32Array, frameCount: number, sampleRate: number, channels: number, timestampUs: bigint = 0n): void {
    const bytes = samples.length * 4;
    const ptr = this.scratch(bytes);
    this.mod.HEAPF32.set(samples, ptr >> 2);
    this.mod.ccall(
      "goss_session_submit_audio",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.handle, ptr, frameCount, sampleRate, channels, timestampUs],
    );
  }

  /// Pulls the next block of mixed lens audio (frames interleaved s16) that
  /// play_sound triggers produced, for the page to feed into WebAudio.
  pullAudio(frames: number): Int16Array {
    const byteLen = frames * 2;
    const ptr = this.scratch(byteLen);
    this.mod.ccall("goss_session_pull_audio", "number", ["number", "number", "number"], [this.handle, ptr, frames]);
    return new Int16Array(this.mod.HEAP16.buffer, ptr, frames).slice();
  }

  /// Folds the active lens sound into the caller's outgoing call/live track:
  /// `mic` (interleaved f32 at `sampleRate`/`channels`, or null for silence)
  /// summed with the 48 kHz mono lens mixer resampled to that rate; returns the
  /// mixed interleaved s16. Advances the mixer once, replacing `pullAudio`.
  mixOutputAudio(mic: Float32Array | null, frameCount: number, sampleRate: number, channels: number): Int16Array {
    const outLen = frameCount * channels;
    const outBytes = (outLen * 2 + 3) & ~3;
    const micBytes = mic ? mic.length * 4 : 0;
    const outPtr = this.scratch(outBytes + micBytes);
    let micPtr = 0;
    if (mic) {
      micPtr = outPtr + outBytes;
      this.mod.HEAPF32.set(mic, micPtr >> 2);
    }
    this.mod.ccall(
      "goss_session_mix_output_audio",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.handle, micPtr, outPtr, frameCount, sampleRate, channels],
    );
    return new Int16Array(this.mod.HEAP16.buffer, outPtr, outLen).slice();
  }

  /// Stores validated camera-hardware intent; the engine normalizes it. Read it
  /// back with `cameraControls` and apply it via getUserMedia track constraints.
  setCameraControls(c: GossCameraControls): void {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [56]) as number;
    const w = ptr >> 2;
    this.mod.HEAP32[w] = c.flashMode; this.mod.HEAP32[w + 1] = c.torch;
    this.mod.HEAP32[w + 2] = c.focusMode; this.mod.HEAP32[w + 3] = c.exposureMode;
    this.mod.HEAPF32[w + 4] = c.focusPointX; this.mod.HEAPF32[w + 5] = c.focusPointY;
    this.mod.HEAP32[w + 6] = c.exposureLinked;
    this.mod.HEAPF32[w + 7] = c.exposurePointX; this.mod.HEAPF32[w + 8] = c.exposurePointY;
    this.mod.HEAPF32[w + 9] = c.exposureBiasEv; this.mod.HEAPF32[w + 10] = c.zoomFactor;
    this.mod.HEAPF32[w + 11] = c.maxZoomFactor; this.mod.HEAP32[w + 12] = c.mirrorSavePolicy;
    this.mod.HEAP32[w + 13] = 0;
    this.mod.ccall("goss_session_set_camera_controls", "number", ["number", "number"], [this.handle, ptr]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 56]);
  }

  /// The normalized camera controls for the page to apply to the media track.
  cameraControls(): GossCameraControls {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [56]) as number;
    this.mod.ccall("goss_session_camera_controls", "number", ["number", "number"], [this.handle, ptr]);
    const w = ptr >> 2;
    const c: GossCameraControls = {
      flashMode: this.mod.HEAP32[w], torch: this.mod.HEAP32[w + 1],
      focusMode: this.mod.HEAP32[w + 2], exposureMode: this.mod.HEAP32[w + 3],
      focusPointX: this.mod.HEAPF32[w + 4], focusPointY: this.mod.HEAPF32[w + 5],
      exposureLinked: this.mod.HEAP32[w + 6],
      exposurePointX: this.mod.HEAPF32[w + 7], exposurePointY: this.mod.HEAPF32[w + 8],
      exposureBiasEv: this.mod.HEAPF32[w + 9], zoomFactor: this.mod.HEAPF32[w + 10],
      maxZoomFactor: this.mod.HEAPF32[w + 11], mirrorSavePolicy: this.mod.HEAP32[w + 12],
    };
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 56]);
    return c;
  }

  /// Stores the recording policy the app applies to MediaRecorder. The engine
  /// normalizes it; read it back with `recordingPolicy`.
  setRecordingPolicy(p: GossRecordingPolicy): void {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [40]) as number;
    const w = ptr >> 2;
    this.mod.HEAP32[w] = p.maxDurationMs; this.mod.HEAP32[w + 1] = p.minClipMs;
    this.mod.HEAP32[w + 2] = p.segmentMode; this.mod.HEAP32[w + 3] = p.loopPlayback;
    this.mod.HEAP32[w + 4] = p.speedPreset; this.mod.HEAP32[w + 5] = p.micMuted;
    this.mod.HEAP32[w + 6] = p.saveOriginal; this.mod.HEAP32[w + 7] = p.stabilization;
    this.mod.HEAP32[w + 8] = 0; this.mod.HEAP32[w + 9] = 0;
    this.mod.ccall("goss_session_set_recording_policy", "number", ["number", "number"], [this.handle, ptr]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 40]);
  }

  recordingPolicy(): GossRecordingPolicy {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [40]) as number;
    this.mod.ccall("goss_session_recording_policy", "number", ["number", "number"], [this.handle, ptr]);
    const w = ptr >> 2;
    const p: GossRecordingPolicy = {
      maxDurationMs: this.mod.HEAP32[w], minClipMs: this.mod.HEAP32[w + 1],
      segmentMode: this.mod.HEAP32[w + 2], loopPlayback: this.mod.HEAP32[w + 3],
      speedPreset: this.mod.HEAP32[w + 4], micMuted: this.mod.HEAP32[w + 5],
      saveOriginal: this.mod.HEAP32[w + 6], stabilization: this.mod.HEAP32[w + 7],
    };
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 40]);
    return p;
  }

  /// Stores the capture-UI intent the page renders (grid, timer, night mode, the
  /// front-screen flash). The engine normalizes it; read it back with `captureUi`.
  setCaptureUi(u: GossCaptureUi): void {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [40]) as number;
    const w = ptr >> 2;
    this.mod.HEAP32[w] = u.gridMode; this.mod.HEAP32[w + 1] = u.levelIndicator;
    this.mod.HEAP32[w + 2] = u.shutterMode; this.mod.HEAP32[w + 3] = u.countdownS;
    this.mod.HEAP32[w + 4] = u.nightMode; this.mod.HEAP32[w + 5] = u.screenFlashMode;
    this.mod.HEAPF32[w + 6] = u.screenFlashIntensity; this.mod.HEAPF32[w + 7] = u.screenFlashWarmth;
    this.mod.HEAP32[w + 8] = 0; this.mod.HEAP32[w + 9] = 0;
    this.mod.ccall("goss_session_set_capture_ui", "number", ["number", "number"], [this.handle, ptr]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 40]);
  }

  captureUi(): GossCaptureUi {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [40]) as number;
    this.mod.ccall("goss_session_capture_ui", "number", ["number", "number"], [this.handle, ptr]);
    const w = ptr >> 2;
    const u: GossCaptureUi = {
      gridMode: this.mod.HEAP32[w], levelIndicator: this.mod.HEAP32[w + 1],
      shutterMode: this.mod.HEAP32[w + 2], countdownS: this.mod.HEAP32[w + 3],
      nightMode: this.mod.HEAP32[w + 4], screenFlashMode: this.mod.HEAP32[w + 5],
      screenFlashIntensity: this.mod.HEAPF32[w + 6], screenFlashWarmth: this.mod.HEAPF32[w + 7],
    };
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 40]);
    return u;
  }

  /// Fires a named event the next `tickLens` delivers to the lens's
  /// `event('name')` triggers for one tick.
  fireEvent(name: string): void {
    const bytes = new TextEncoder().encode(name);
    if (bytes.length === 0) return;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    this.mod.ccall("goss_session_fire_event", "number", ["number", "number", "number"], [this.handle, ptr, bytes.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length]);
  }

  /// Allowlists a bring-your-own model by its 32-byte SHA-256 digest, so a net
  /// whose digest is not listed is refused when a tracker or segmenter is
  /// enabled. With none set, any model loads. Call before enabling the worker.
  allowModelDigest(digest: Uint8Array): void {
    if (digest.length !== 32) throw new Error("a model digest is 32 bytes");
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [32]) as number;
    this.mod.HEAPU8.set(digest, ptr);
    this.mod.ccall("goss_session_allow_model_digest", "number", ["number", "number"], [this.handle, ptr]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 32]);
  }

  /// Clears the model allowlist; with none set, any model loads again.
  clearModelAllowlist(): void {
    this.mod.ccall("goss_session_clear_model_allowlist", "number", ["number"], [this.handle]);
  }

  private withName(name: string, fn: (ptr: number, len: number) => void): void {
    const bytes = new TextEncoder().encode(name);
    if (bytes.length === 0) return;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    fn(ptr, bytes.length);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length]);
  }

  /// Registers a named RGBA source for multi-source composition (Duet, Stitch,
  /// live grids). The camera is the implicit source 0.
  defineSource(name: string): void {
    this.withName(name, (ptr, len) =>
      this.mod.ccall("goss_session_define_source", "number", ["number", "number", "number"], [this.handle, ptr, len]));
  }

  removeSource(name: string): void {
    this.withName(name, (ptr, len) =>
      this.mod.ccall("goss_session_remove_source", "number", ["number", "number", "number"], [this.handle, ptr, len]));
  }

  /// Uploads one RGBA/BGRA frame into a named source (pixelFormat 3 BGRA, 4 RGBA).
  submitSourceFrameRgba(name: string, rgba: Uint8Array, width: number, height: number, stride: number, pixelFormat: GossPixelFormat = GossPixelFormat.Rgba8): void {
    const byteLen = stride * height;
    const rgbaPtr = this.scratch(byteLen);
    this.mod.HEAPU8.set(rgba.subarray(0, byteLen), rgbaPtr);
    this.mod.setValue(this.frameDescPtr, width, "i32");
    this.mod.setValue(this.frameDescPtr + 4, height, "i32");
    this.mod.setValue(this.frameDescPtr + 8, pixelFormat, "i32");
    this.mod.setValue(this.frameDescPtr + 12, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 16, 1, "i32");
    this.mod.setValue(this.frameDescPtr + 20, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 24, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 28, 0, "i32");
    this.withName(name, (ptr, len) =>
      this.mod.ccall("goss_session_submit_source_frame_rgba_copy", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, ptr, len, this.frameDescPtr, rgbaPtr, stride]));
  }

  /// Zero-copy: hands a named source one RGBA frame the page already uploaded
  /// to a texture adoptTexture named, the way submitFrameTexture hands the
  /// camera's. No readback and no wasm copy; a second lens composites at no
  /// per-frame cost. The status comes back so a caller can count a refusal.
  submitSourceFrameTexture(name: string, textureName: number, width: number, height: number): number {
    this.mod.setValue(this.frameDescPtr, width, "i32");
    this.mod.setValue(this.frameDescPtr + 4, height, "i32");
    this.mod.setValue(this.frameDescPtr + 8, GossPixelFormat.Rgba8, "i32");
    this.mod.setValue(this.frameDescPtr + 12, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 16, 1, "i32");
    this.mod.setValue(this.frameDescPtr + 20, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 24, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 28, 0, "i32");
    if (this.framePlanesPtr === 0) this.framePlanesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [32]);
    this.mod.setValue(this.framePlanesPtr, 1, "i32");
    this.mod.setValue(this.framePlanesPtr + 4, 0, "i32");
    this.mod.setValue(this.framePlanesPtr + 8, textureName, "i32");
    this.mod.setValue(this.framePlanesPtr + 12, 0, "i32");
    let status = 0;
    this.withName(name, (ptr, len) => {
      status = this.mod.ccall("goss_session_submit_source_frame", "number", ["number", "number", "number", "number", "number"], [this.handle, ptr, len, this.frameDescPtr, this.framePlanesPtr]);
    });
    return status;
  }

  /// Arranges the camera and named sources: 0 custom, 1 side-by-side, 2 top-bottom, 3 pip, 4 grid.
  setLayout(arrangement: number): void {
    this.mod.ccall("goss_session_set_layout", "number", ["number", "number"], [this.handle, arrangement]);
  }

  /// Upper-body pose mode: while enabled the tracked pose reports only the upper
  /// body; the lower-body joints (knees down) read absent.
  setPoseUpperBody(enabled: boolean): void {
    this.mod.ccall("goss_session_set_pose_upper_body", "number", ["number", "number"], [this.handle, enabled ? 1 : 0]);
  }

  clearLayout(): void {
    this.mod.ccall("goss_session_clear_layout", "number", ["number"], [this.handle]);
  }

  /// Sets a source's composite blend: opacity, key mode (0 none, 1 matte, 2
  /// chroma), chroma color, similarity. The name "camera" is the base.
  setSourceComposite(name: string, opacity = 1, keyMode = 0, chroma: [number, number, number] = [0, 0, 0], similarity = 0): void {
    this.withName(name, (ptr, len) =>
      this.mod.ccall("goss_session_set_source_composite", "number", ["number", "number", "number", "number", "number", "number", "number", "number", "number"], [this.handle, ptr, len, opacity, keyMode, chroma[0], chroma[1], chroma[2], similarity]));
  }

  /// Uploads a per-source matte for key mode 3 (the red channel is the mask), so
  /// an opaque guest is keyed to a subject without a baked alpha.
  submitSourceMask(name: string, rgba: Uint8Array | Uint8ClampedArray, width: number, height: number): void {
    const rgbaPtr = this.mod.ccall("goss_alloc", "number", ["number"], [rgba.length]) as number;
    this.mod.HEAPU8.set(rgba, rgbaPtr);
    this.withName(name, (ptr, len) =>
      this.mod.ccall("goss_session_submit_source_mask", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, ptr, len, rgbaPtr, width, height]));
    this.mod.ccall("goss_free", null, ["number", "number"], [rgbaPtr, rgba.length]);
  }

  /// Runs the engine's own segmenter on a source's frames so its key mode 3
  /// matte is computed on-device (a virtual background for a remote guest). The
  /// model is the selfie/hair net enableSegmentation takes; an empty model tears
  /// the source segmenter down.
  enableSourceSegmentation(name: string, model: Uint8Array, threads: number): void {
    const modelPtr = model.length > 0 ? (this.mod.ccall("goss_alloc", "number", ["number"], [model.length]) as number) : 0;
    if (modelPtr) this.mod.HEAPU8.set(model, modelPtr);
    this.withName(name, (ptr, len) =>
      this.mod.ccall("goss_session_enable_source_segmentation", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, ptr, len, modelPtr, model.length, threads]));
    if (modelPtr) this.mod.ccall("goss_free", null, ["number", "number"], [modelPtr, model.length]);
  }

  /// Defines a screen-share source whose frame letterboxes to fit its cell.
  defineScreenShare(name: string): void {
    this.withName(name, (ptr, len) =>
      this.mod.ccall("goss_session_define_screen_share", "number", ["number", "number", "number"], [this.handle, ptr, len]));
  }

  /// Feeds a location fix for on-device geo.in_region membership; the location never leaves the engine.
  submitLocation(latitude: number, longitude: number, accuracyM: number, timestampUs: number): void {
    this.mod.ccall("goss_session_submit_location", "number", ["number", "number", "number", "number", "number"], [this.handle, latitude, longitude, accuracyM, timestampUs]);
  }

  /// Sets the geofence circle the app derives from a lens's intended place.
  setGeofence(latitude: number, longitude: number, radiusM: number): void {
    this.mod.ccall("goss_session_set_geofence", "number", ["number", "number", "number", "number"], [this.handle, latitude, longitude, radiusM]);
  }

  clearGeofence(): void {
    this.mod.ccall("goss_session_clear_geofence", "number", ["number"], [this.handle]);
  }

  /// Sets the geofence to an axis-aligned lat/lon box.
  setGeofenceBBox(minLat: number, minLon: number, maxLat: number, maxLon: number): void {
    this.mod.ccall("goss_session_set_geofence_bbox", "number", ["number", "number", "number", "number", "number"], [this.handle, minLat, minLon, maxLat, maxLon]);
  }

  /// Sets the geofence to a polygon ring of [latitude, longitude] pairs, three
  /// to 64 vertices.
  setGeofencePolygon(vertices: [number, number][]): void {
    const bytes = vertices.length * 2 * 8;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    const base = ptr >> 3;
    for (let i = 0; i < vertices.length; i += 1) {
      this.mod.HEAPF64[base + i * 2] = vertices[i]![0];
      this.mod.HEAPF64[base + i * 2 + 1] = vertices[i]![1];
    }
    this.mod.ccall("goss_session_set_geofence_polygon", "number", ["number", "number", "number"], [this.handle, ptr, vertices.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
  }

  /// Adds a named circular geofence, so a lens fires geo.in_region('name') for
  /// its own place among several; re-adding a name replaces its region.
  setNamedGeofence(name: string, latitude: number, longitude: number, radiusM: number): void {
    const bytes = new TextEncoder().encode(name);
    if (bytes.length === 0) return;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    this.mod.ccall("goss_session_set_named_geofence", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, ptr, bytes.length, latitude, longitude, radiusM]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length]);
  }

  /// Adds a named polygon geofence (a ring of [latitude, longitude] pairs, three
  /// or more), the non-circular counterpart of setNamedGeofence; re-adding a name
  /// replaces its region.
  setNamedGeofencePolygon(name: string, vertices: [number, number][]): void {
    const nameBytes = new TextEncoder().encode(name);
    if (nameBytes.length === 0) return;
    const namePtr = this.mod.ccall("goss_alloc", "number", ["number"], [nameBytes.length]) as number;
    this.mod.HEAPU8.set(nameBytes, namePtr);
    const coordBytes = vertices.length * 2 * 8;
    const coordPtr = this.mod.ccall("goss_alloc", "number", ["number"], [coordBytes]) as number;
    const base = coordPtr >> 3;
    for (let i = 0; i < vertices.length; i += 1) {
      this.mod.HEAPF64[base + i * 2] = vertices[i]![0];
      this.mod.HEAPF64[base + i * 2 + 1] = vertices[i]![1];
    }
    this.mod.ccall("goss_session_set_named_geofence_polygon", "number", ["number", "number", "number", "number", "number"], [this.handle, namePtr, nameBytes.length, coordPtr, vertices.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [namePtr, nameBytes.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [coordPtr, coordBytes]);
  }

  /// Clears every named geofence; the default geofence is untouched.
  clearNamedGeofences(): void {
    this.mod.ccall("goss_session_clear_named_geofences", "number", ["number"], [this.handle]);
  }

  /// Sets the worst fix accuracy (meters) that still counts as inside a region;
  /// zero clears the gate.
  setGeoAccuracy(maxAccuracyM: number): void {
    this.mod.ccall("goss_session_set_geo_accuracy", "number", ["number", "number"], [this.handle, maxAccuracyM]);
  }

  /// Tunes the temporal filter every landmark stream runs through: cutoff and beta,
  /// prediction ahead of the tracked frame, the hold a lost subject is carried through, on/off.
  setTrackingFilter(f: GossTrackingFilter): void {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [24]) as number;
    const w = ptr >> 2;
    this.mod.HEAPF32[w] = f.minCutoffHz; this.mod.HEAPF32[w + 1] = f.beta;
    this.mod.HEAPF32[w + 2] = f.derivativeCutoffHz; this.mod.HEAPF32[w + 3] = f.predictionMs;
    this.mod.HEAPF32[w + 4] = f.holdMs; this.mod.HEAP32[w + 5] = f.enabled;
    this.mod.ccall("goss_session_set_tracking_filter", "number", ["number", "number"], [this.handle, ptr]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 24]);
  }

  /// Sets the color and half-width (normalized units) the next stroke opens with.
  setBrushStyle(r: number, g: number, b: number, a: number, width: number): void {
    this.mod.ccall("goss_session_brush_set_style", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, r, g, b, a, width]);
  }

  /// Uploads the RGBA sprite a stamp-mode stroke (brush mode 4) lays along its
  /// length, an emoji or icon the host rasterizes.
  setBrushStamp(rgba: Uint8ClampedArray | Uint8Array, width: number, height: number): void {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [rgba.length]) as number;
    this.mod.HEAPU8.set(rgba, ptr);
    this.mod.ccall("goss_session_brush_set_stamp", "number", ["number", "number", "number", "number"], [this.handle, ptr, width, height]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, rgba.length]);
  }

  /// Opens a stroke in the current style. A fresh stroke drops the redo stack.
  beginStroke(): void {
    this.mod.ccall("goss_session_brush_begin", "number", ["number"], [this.handle]);
  }

  /// Adds a point to the open stroke, in normalized screen space (0..1).
  addStrokePoint(x: number, y: number): void {
    this.mod.ccall("goss_session_brush_point", "number", ["number", "number", "number"], [this.handle, x, y]);
  }

  /// Commits the open stroke. A stroke of fewer than two points is dropped.
  endStroke(): void {
    this.mod.ccall("goss_session_brush_end", "number", ["number"], [this.handle]);
  }

  undoStroke(): void {
    this.mod.ccall("goss_session_brush_undo", "number", ["number"], [this.handle]);
  }

  redoStroke(): void {
    this.mod.ccall("goss_session_brush_redo", "number", ["number"], [this.handle]);
  }

  clearStrokes(): void {
    this.mod.ccall("goss_session_brush_clear", "number", ["number"], [this.handle]);
  }

  /// The brush preset the next stroke opens with: 0 pen, 1 highlighter, 2 marker, 3 neon, 4 stamp.
  setBrushMode(mode: number): void {
    this.mod.ccall("goss_session_brush_set_mode", "number", ["number", "number"], [this.handle, mode]);
  }

  /// Erases committed strokes within `radius` (normalized units) of the point
  /// and returns how many were removed.
  eraseStrokes(x: number, y: number, radius: number): number {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.ccall("goss_session_brush_erase_at", "number", ["number", "number", "number", "number", "number"], [this.handle, x, y, radius, outPtr]);
    const removed = this.mod.HEAP32[outPtr >> 2]!;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return removed;
  }

  /// The world-anchored brush. Points are pushed in the world frame world
  /// tracking reports; the engine projects and draws them so a stroke stays
  /// fixed in the scene. Nothing draws without live world tracking.
  setARBrushStyle(r: number, g: number, b: number, a: number, width: number): void {
    this.mod.ccall("goss_session_ar_brush_set_style", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, r, g, b, a, width]);
  }

  setARBrushMode(mode: number): void {
    this.mod.ccall("goss_session_ar_brush_set_mode", "number", ["number", "number"], [this.handle, mode]);
  }

  beginARStroke(): void {
    this.mod.ccall("goss_session_ar_brush_begin", "number", ["number"], [this.handle]);
  }

  addARStrokePoint(x: number, y: number, z: number): void {
    this.mod.ccall("goss_session_ar_brush_point", "number", ["number", "number", "number", "number"], [this.handle, x, y, z]);
  }

  endARStroke(): void {
    this.mod.ccall("goss_session_ar_brush_end", "number", ["number"], [this.handle]);
  }

  undoARStroke(): void {
    this.mod.ccall("goss_session_ar_brush_undo", "number", ["number"], [this.handle]);
  }

  redoARStroke(): void {
    this.mod.ccall("goss_session_ar_brush_redo", "number", ["number"], [this.handle]);
  }

  /// Where a placed sprite.2d, text.2d or video.texture node currently draws: its rect in
  /// normalized coordinates and its turn in degrees clockwise - the authored angle, plus any
  /// bound parameter, plus any gesture. Null for an unknown node.
  spriteTransform(nodeId: string): { x: number; y: number; w: number; h: number; rotation: number } | null {
    const id = new TextEncoder().encode(nodeId);
    // One scratch block holds the name then the five floats, aligned, so this needs no second
    // allocation and no second buffer to keep in step with it.
    const floatsAt = (id.length + 3) & ~3;
    const base = this.scratch(floatsAt + 5 * 4);
    this.mod.HEAPU8.set(id, base);
    const out = base + floatsAt;
    const status = this.mod.ccall(
      "goss_session_sprite_transform",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, base, id.length, out, out + 4, out + 8, out + 12, out + 16],
    );
    if (status !== 0) return null;
    const f = this.mod.HEAPF32;
    return { x: f[out >> 2], y: f[(out + 4) >> 2], w: f[(out + 8) >> 2], h: f[(out + 12) >> 2], rotation: f[(out + 16) >> 2] };
  }

  clearARStrokes(): void {
    this.mod.ccall("goss_session_ar_brush_clear", "number", ["number"], [this.handle]);
  }

  /** Feeds one screen touch event so the engine recognizes the gestures a lens
   * reacts to. phase is 0 began, 1 moved, 2 ended, 3 cancelled; pointerId names
   * the finger; x and y are normalized 0..1 over the frame. */
  touch(phase: number, pointerId: number, x: number, y: number): void {
    this.mod.ccall("goss_session_touch", "number", ["number", "number", "number", "number", "number"], [this.handle, phase, pointerId, x, y]);
  }

  /** Drains one haptic a haptic trigger queued this tick, or null when none
   * remain. Call in a loop after tickLens and buzz the device for each. The
   * style is 0 light..7 failure; intensity is a 0..1 hint. */
  pullHaptic(): { style: number; intensity: number } | null {
    const stylePtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]);
    const intensityPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]);
    const status = this.mod.ccall("goss_session_pull_haptic", "number", ["number", "number", "number"], [this.handle, stylePtr, intensityPtr]);
    const result = status === 0 ? { style: this.mod.getValue(stylePtr, "i32"), intensity: this.mod.getValue(intensityPtr, "float") } : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [stylePtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [intensityPtr, 4]);
    return result;
  }

  /** The photosensitivity risk (0..1) the flash detector last reported for the frames this
   * session was fed, the same value a lens reads as safety.flash_risk. */
  flashRisk(): number {
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]);
    const status = this.mod.ccall("goss_session_flash_risk", "number", ["number", "number"], [this.handle, outPtr]);
    const value = status === 0 ? this.mod.getValue(outPtr, "float") : 0;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, 4]);
    return value;
  }

  grab(x: number, y: number, z: number): void {
    this.mod.ccall("goss_session_grab", "number", ["number", "number", "number", "number"], [this.handle, x, y, z]);
  }

  release(): void {
    this.mod.ccall("goss_session_release", "number", ["number"], [this.handle]);
  }

  addCollider(x: number, y: number, z: number): void {
    this.mod.ccall("goss_session_add_collider", "number", ["number", "number", "number", "number"], [this.handle, x, y, z]);
  }

  eraseCollider(x: number, y: number, z: number, radius: number): void {
    this.mod.ccall("goss_session_erase_collider", "number", ["number", "number", "number", "number", "number"], [this.handle, x, y, z, radius]);
  }

  /// Releases one solver hair by the id the physics world assigned it,
  /// pairing the acquire a hair lens performs at activation, so a hair
  /// can retire mid-session without tearing the physics world down.
  /// False with no physics world or for an unknown id.
  physicsHairRemove(hairId: number): boolean {
    return this.mod.ccall("goss_physics_hair_remove", "number", ["number", "number"], [this.handle, hairId]) === 0;
  }

  /// Pulls the finished brush ribbon (x, y, r, g, b, a per vertex) for the
  /// renderer. Queries the float count, then reads it out of a scratch buffer.
  brushVertices(): Float32Array {
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    this.mod.ccall("goss_session_brush_vertices", "number", ["number", "number", "number", "number"], [this.handle, 0, 0, countPtr]);
    const count = this.mod.HEAP32[countPtr >> 2]!;
    if (count <= 0) {
      this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
      return new Float32Array(0);
    }
    const bytes = count * 4;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    this.mod.ccall("goss_session_brush_vertices", "number", ["number", "number", "number", "number"], [this.handle, outPtr, count, countPtr]);
    const written = this.mod.HEAP32[countPtr >> 2]!;
    const out = new Float32Array(this.mod.HEAPF32.buffer, outPtr, written).slice();
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, bytes]);
    this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
    return out;
  }

  setVideoFlip(enabled: boolean): void {
    this.videoFlipped = enabled;
  }

  isVideoFlipped(): boolean {
    return this.videoFlipped;
  }

  /// landmarks are raw tracker output - x, y in sourceWidth/sourceHeight
  /// pixels (whatever resolution the caller's own tracking pass ran
  /// at, which need not match the live video's own resolution), z in
  /// the same relative scale, three floats per point, matching
  /// goss_face_result's own convention. Scaled here to the frame
  /// currently being rendered - the engine's own contour math expects
  /// "frame pixels" of the frame it's compositing, not of whatever
  /// analysis resolution tracking happened to use. Null clears
  /// tracking (no face this frame).
  setFaceLandmarks(landmarks: Float32Array | null, sourceWidth: number, sourceHeight: number): void {
    if (!landmarks || landmarks.length === 0 || this.frameWidth === 0) {
      this.mod.ccall("goss_session_set_face_landmarks", "number", ["number", "number", "number"], [this.handle, 0, 0]);
      return;
    }
    const scaleX = this.frameWidth / sourceWidth;
    const scaleY = this.frameHeight / sourceHeight;
    const pointCount = Math.min(landmarks.length / 3, GOSS_FACE_LANDMARK_COUNT);
    const base = this.landmarksPtr >> 2;
    for (let at = 0; at < pointCount; at += 1) {
      this.mod.HEAPF32[base + at * 3] = landmarks[at * 3]! * scaleX;
      this.mod.HEAPF32[base + at * 3 + 1] = landmarks[at * 3 + 1]! * scaleY;
      this.mod.HEAPF32[base + at * 3 + 2] = landmarks[at * 3 + 2]!;
    }
    this.mod.ccall(
      "goss_session_set_face_landmarks",
      "number",
      ["number", "number", "number"],
      [this.handle, this.landmarksPtr, pointCount],
    );
  }

  /// Submits the faces tracked this frame for the multi-face path. landmarks
  /// are frame pixels, GOSS_FACE_LANDMARK_COUNT * 3 floats; presence defaults
  /// to 1. An empty array clears the path; faces past GOSS_FACE_MAX or below
  /// the tracked presence are dropped.
  submitFaces(faces: GossFaceInput[]): void {
    if (faces.length === 0) {
      this.mod.ccall("goss_session_submit_faces", "number", ["number", "number", "number"], [this.handle, 0, 0]);
      return;
    }
    const bytes = faces.length * FACE_RESULT_BYTES;
    const ptr = this.scratch(bytes);
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, bytes);
    for (let i = 0; i < faces.length; i += 1) {
      const off = i * FACE_RESULT_BYTES;
      const base = ptr + off;
      const f = faces[i]!;
      const count = Math.min(f.landmarks.length / 3, GOSS_FACE_LANDMARK_COUNT);
      dv.setBigUint64(off, BigInt(f.frameSerial ?? 0), true);
      dv.setBigInt64(off + 8, BigInt(f.timestampUs ?? 0), true);
      dv.setFloat32(off + 16, f.presence ?? 1, true);
      dv.setUint32(off + 20, count, true);
      this.mod.HEAPF32.set(f.landmarks.subarray(0, count * 3), (base + 24) >> 2);
      const bsStart = (base + 24 + GOSS_FACE_LANDMARK_COUNT * 3 * 4) >> 2;
      this.mod.HEAPF32.fill(0, bsStart, bsStart + GOSS_FACE_BLENDSHAPE_COUNT);
      if (f.blendshapes) this.mod.HEAPF32.set(f.blendshapes.subarray(0, GOSS_FACE_BLENDSHAPE_COUNT), bsStart);
    }
    this.mod.ccall("goss_session_submit_faces", "number", ["number", "number", "number"], [this.handle, ptr, faces.length]);
  }

  /// The number of faces the last submitFaces kept, zero to GOSS_FACE_MAX.
  faceCount(): number {
    const ptr = this.scratch(4);
    this.mod.ccall("goss_session_face_count", "number", ["number", "number"], [this.handle, ptr]);
    return this.mod.HEAP32[ptr >> 2]!;
  }

  /// Reads the index-th submitted face, or null once index reaches faceCount,
  /// so a caller loops zero to faceCount to visit every face.
  faceResultAt(index: number): GossFaceOut | null {
    const ptr = this.scratch(FACE_RESULT_BYTES);
    const status = this.mod.ccall("goss_session_face_result_at", "number", ["number", "number", "number"], [this.handle, index, ptr]) as number;
    if (status !== 0) return null;
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, FACE_RESULT_BYTES);
    const lmStart = (ptr + 24) >> 2;
    const bsStart = lmStart + GOSS_FACE_LANDMARK_COUNT * 3;
    const out: GossFaceOut = {
      frameSerial: dv.getBigUint64(0, true),
      timestampUs: dv.getBigInt64(8, true),
      presence: dv.getFloat32(16, true),
      landmarkCount: dv.getUint32(20, true),
      landmarks: this.mod.HEAPF32.slice(lmStart, bsStart),
      blendshapes: this.mod.HEAPF32.slice(bsStart, bsStart + GOSS_FACE_BLENDSHAPE_COUNT),
    };
    return out;
  }

  /// The stable track id of the index-th face, an integer that stays with the
  /// same person across frames as the submission order shuffles, or null once
  /// index reaches faceCount.
  faceTrackId(index: number): number | null {
    const ptr = this.scratch(4);
    const status = this.mod.ccall("goss_session_face_track_id", "number", ["number", "number", "number"], [this.handle, index, ptr]) as number;
    if (status !== 0) return null;
    return this.mod.HEAPU32[ptr >> 2]!;
  }

  /// Turns the active lens's voice transform off or back on without touching
  /// anything it draws, so a person keeps their own voice while wearing a
  /// character. The change crossfades, so a switch mid-word does not click.
  setVoiceBypass(bypass: boolean): void {
    this.mod.ccall("goss_session_set_voice_bypass", "number", ["number", "number"], [this.handle, bypass ? 1 : 0]);
  }

  /// Whether the lens's voice is bypassed right now.
  voiceBypassed(): boolean {
    const ptr = this.scratch(4);
    const status = this.mod.ccall("goss_session_voice_bypassed", "number", ["number", "number"], [this.handle, ptr]) as number;
    if (status !== 0) return false;
    return this.mod.HEAPU32[ptr >> 2] !== 0;
  }

  /// How the submitted footage looks: sharpness 0 to 1 and the grain riding
  /// on it. A composited scene is drawn to these.
  frameLook(): { sharpness: number; grain: number } {
    const ptr = this.scratch(8);
    const status = this.mod.ccall("goss_session_frame_look", "number", ["number", "number", "number"], [this.handle, ptr, ptr + 4]) as number;
    if (status !== 0) return { sharpness: 0, grain: 0 };
    return { sharpness: this.mod.HEAPF32[ptr >> 2], grain: this.mod.HEAPF32[(ptr + 4) >> 2] };
  }

  /// How sure the subject matte a composite keys through is: the share of its
  /// cells that are plainly in or plainly out. A matte the engine learned
  /// reports the model's own certainty here.
  matteConfidence(): number {
    const ptr = this.scratch(4);
    const status = this.mod.ccall("goss_session_matte_confidence", "number", ["number", "number"], [this.handle, ptr]) as number;
    if (status !== 0) return 0;
    return this.mod.HEAPF32[ptr >> 2];
  }

  /// The average colour the submitted footage is, with how much of the frame
  /// was neither crushed nor blown out as the certainty of it.
  frameTone(): { rgb: [number, number, number]; certainty: number } {
    const ptr = this.scratch(16);
    const status = this.mod.ccall("goss_session_frame_tone", "number", ["number", "number", "number"], [this.handle, ptr, ptr + 12]) as number;
    if (status !== 0) return { rgb: [0, 0, 0], certainty: 0 };
    return {
      rgb: [this.mod.HEAPF32[ptr >> 2], this.mod.HEAPF32[(ptr + 4) >> 2], this.mod.HEAPF32[(ptr + 8) >> 2]],
      certainty: this.mod.HEAPF32[(ptr + 12) >> 2],
    };
  }

  /// How shallow the footage's own depth of field reads, zero where the whole
  /// frame carries the same detail.
  frameDepthOfField(): number {
    const ptr = this.scratch(4);
    const status = this.mod.ccall("goss_session_frame_depth_of_field", "number", ["number", "number"], [this.handle, ptr]) as number;
    if (status !== 0) return 0;
    return this.mod.HEAPF32[ptr >> 2];
  }

  /// How wide the real piece a node draws is, in millimetres, as the document
  /// stated it, and whether that was taken off the product or is the nominal
  /// figure for its kind. Zero where it states none.
  wornSize(node: string): { millimetres: number; measured: boolean } {
    const bytes = new TextEncoder().encode(node);
    const ptr = this.scratch(bytes.length + 12);
    this.mod.HEAPU8.set(bytes, ptr);
    const out = ptr + bytes.length + 4 - ((ptr + bytes.length) % 4);
    const status = this.mod.ccall("goss_session_worn_size", "number", ["number", "number", "number", "number", "number"], [this.handle, ptr, bytes.length, out, out + 4]) as number;
    if (status !== 0) return { millimetres: 0, measured: false };
    return { millimetres: this.mod.HEAPF32[out >> 2], measured: new DataView(this.mod.HEAPU8.buffer, out + 4, 4).getUint32(0, true) !== 0 };
  }

  /// How long the body part a worn piece rides measures, with its sigma;
  /// known is false where the engine will not state a size from pixels.
  wornFit(joint: number): { metres: number; sigma: number; known: boolean } {
    const ptr = this.scratch(12);
    const status = this.mod.ccall("goss_session_worn_fit", "number", ["number", "number", "number", "number", "number"], [this.handle, joint, ptr, ptr + 4, ptr + 8]) as number;
    if (status !== 0) return { metres: 0, sigma: 0, known: false };
    return { metres: this.mod.HEAPF32[ptr >> 2], sigma: this.mod.HEAPF32[(ptr + 4) >> 2], known: this.mod.HEAPU32[(ptr + 8) >> 2] !== 0 };
  }

  /// Which way the picture moved since the last frame and how much of it moved
  /// rather than changed. Null where nothing moved.
  cameraMotion(): { across: number; down: number; speed: number } | null {
    const ptr = this.scratch(16);
    const status = this.mod.ccall("goss_session_camera_motion", "number", ["number", "number", "number", "number", "number"], [this.handle, ptr, ptr + 4, ptr + 8, ptr + 12]) as number;
    if (status !== 0) return null;
    const view = new DataView(this.mod.HEAPU8.buffer, ptr, 16);
    if (view.getUint32(12, true) === 0) return null;
    return { across: view.getFloat32(0, true), down: view.getFloat32(4, true), speed: view.getFloat32(8, true) };
  }

  /// Forgets everyone the session is tracking and keeps every model, so a
  /// camera switch or a new clip starts from nobody.
  resetTracking(): void {
    this.mod.ccall("goss_session_reset_tracking", "number", ["number"], [this.handle]);
  }

  /// The build the engine reads off the subject, in the order a lens states
  /// its body sculpt. Null until all three bands are measured.
  bodyBuild(): Float32Array | null {
    const bytes = GOSS_BODY_SCULPT_COUNT * 4;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    const knownPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const status = this.mod.ccall("goss_session_body_build", "number", ["number", "number", "number", "number"], [this.handle, outPtr, GOSS_BODY_SCULPT_COUNT, knownPtr]) as number;
    const known = new DataView(this.mod.HEAPU8.buffer, knownPtr, 4).getUint32(0, true);
    const held = status === 0 && known !== 0 ? new Float32Array(this.mod.HEAPU8.buffer.slice(outPtr, outPtr + bytes)) : null;
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, bytes]);
    this.mod.ccall("goss_free", null, ["number", "number"], [knownPtr, 4]);
    return held;
  }

  /// Whether the body sculpt and the garments over it follow the measured
  /// build rather than the one the lens states.
  fitToMeasuredBody(on: boolean): boolean {
    return this.mod.ccall("goss_session_fit_to_measured_body", "number", ["number", "number"], [this.handle, on ? 1 : 0]) === 0;
  }

  /// How far across the person in frame is at the chest, the waist or the hip,
  /// in metres, with its sigma. known is false where it was not read.
  bodyGirth(place: number): { metres: number; sigma: number; known: boolean } {
    const ptr = this.scratch(12);
    const status = this.mod.ccall("goss_session_body_girth", "number", ["number", "number", "number", "number", "number"], [this.handle, place, ptr, ptr + 4, ptr + 8]) as number;
    if (status !== 0) return { metres: 0, sigma: 0, known: false };
    return { metres: this.mod.HEAPF32[ptr >> 2], sigma: this.mod.HEAPF32[(ptr + 4) >> 2], known: this.mod.HEAPU32[(ptr + 8) >> 2] !== 0 };
  }

  /// Where the face the active lens wears came from, and whether the lens
  /// asks for the change to be disclosed.
  identityChange(): { source: number; disclose: boolean } {
    const ptr = this.scratch(8);
    const status = this.mod.ccall("goss_session_identity_change", "number", ["number", "number", "number"], [this.handle, ptr, ptr + 4]) as number;
    if (status !== 0) return { source: 0, disclose: true };
    return { source: this.mod.HEAPU32[ptr >> 2], disclose: this.mod.HEAPU32[(ptr + 4) >> 2] !== 0 };
  }

  /// How much of each mouth shape the audio is speaking, in the order
  /// aa, ee, oo, ss, mm.
  visemes(): Float32Array {
    const count_ptr = this.scratch(4);
    const out_ptr = this.scratch(16 * 4);
    const status = this.mod.ccall("goss_session_visemes", "number", ["number", "number", "number", "number"], [this.handle, out_ptr, 16, count_ptr]) as number;
    if (status !== 0) return new Float32Array(0);
    const count = Math.min(this.mod.HEAPU32[count_ptr >> 2], 16);
    return this.mod.HEAPF32.slice(out_ptr >> 2, (out_ptr >> 2) + count);
  }

  /// Submits the bodies tracked this frame for the multi-person path, so a
  /// lens can instance effects across every body. An empty array clears the
  /// path; bodies past GOSS_BODY_MAX are ignored.
  submitBodies(bodies: GossPoseInput[]): void {
    if (bodies.length === 0) {
      this.mod.ccall("goss_session_submit_bodies", "number", ["number", "number", "number"], [this.handle, 0, 0]);
      return;
    }
    const bytes = bodies.length * POSE_RESULT_BYTES;
    const ptr = this.scratch(bytes);
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, bytes);
    for (let i = 0; i < bodies.length; i += 1) {
      const off = i * POSE_RESULT_BYTES;
      const base = ptr + off;
      const b = bodies[i]!;
      const count = Math.min(b.landmarks.length / 3, GOSS_POSE_LANDMARK_COUNT);
      dv.setBigUint64(off, BigInt(b.frameSerial ?? 0), true);
      dv.setBigInt64(off + 8, BigInt(b.timestampUs ?? 0), true);
      dv.setFloat32(off + 16, b.presence ?? 1, true);
      dv.setUint32(off + 20, count, true);
      this.mod.HEAPF32.set(b.landmarks.subarray(0, count * 3), (base + 24) >> 2);
      const visStart = (base + 24 + GOSS_POSE_LANDMARK_COUNT * 3 * 4) >> 2;
      this.mod.HEAPF32.fill(0, visStart, visStart + GOSS_POSE_LANDMARK_COUNT * 2);
      if (b.visibilities) this.mod.HEAPF32.set(b.visibilities.subarray(0, GOSS_POSE_LANDMARK_COUNT), visStart);
      if (b.presences) this.mod.HEAPF32.set(b.presences.subarray(0, GOSS_POSE_LANDMARK_COUNT), visStart + GOSS_POSE_LANDMARK_COUNT);
    }
    this.mod.ccall("goss_session_submit_bodies", "number", ["number", "number", "number"], [this.handle, ptr, bodies.length]);
  }

  /// Submits the hands tracked this frame from the page's own tracker (the
  /// GossHandTracker's result plugs in directly), so hands.gesture and
  /// hands.pinch lenses and handJoint work with no in-engine worker; the
  /// submitted hands win over the worker while set. Null clears the path.
  submitHands(hands: { hands: GossHandInput[]; timestampUs?: bigint } | null): void {
    if (hands === null) {
      this.mod.ccall("goss_session_submit_hands", "number", ["number", "number"], [this.handle, 0]);
      return;
    }
    const ptr = this.scratch(HAND_RESULT_BYTES);
    this.mod.HEAPU8.fill(0, ptr, ptr + HAND_RESULT_BYTES);
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, HAND_RESULT_BYTES);
    dv.setBigInt64(8, hands.timestampUs ?? 0n, true);
    const list = hands.hands.slice(0, GOSS_HAND_MAX);
    dv.setUint32(16, list.length, true);
    for (let i = 0; i < list.length; i += 1) {
      const off = 24 + i * HAND_ONE_BYTES;
      const h = list[i]!;
      dv.setFloat32(off, h.presence ?? 1, true);
      dv.setFloat32(off + 4, h.handedness ?? 0.5, true);
      dv.setUint32(off + 8, h.gesture ?? 0, true);
      dv.setFloat32(off + 12, h.gestureScore ?? 0, true);
      const floats = Math.min(h.landmarks.length, GOSS_HAND_LANDMARK_COUNT * 3);
      for (let k = 0; k < floats; k += 1) dv.setFloat32(off + 16 + k * 4, h.landmarks[k]!, true);
    }
    this.mod.ccall("goss_session_submit_hands", "number", ["number", "number"], [this.handle, ptr]);
  }

  /// Submits one frame's depth map from the host AR backend (WebXR depth-
  /// sensing): width by height metres per pixel, row major, with the near and
  /// far metres that bound it. An empty array clears it. Kept for depth
  /// occlusion against the rendered content.
  submitDepth(depth: Float32Array, width: number, height: number, near: number, far: number): void {
    if (depth.length === 0) {
      this.mod.ccall("goss_session_submit_depth", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, 0, 0, 0, 0, 0]);
      return;
    }
    const bytes = depth.length * 4;
    const ptr = this.scratch(bytes);
    this.mod.HEAPF32.set(depth, ptr >> 2);
    this.mod.ccall("goss_session_submit_depth", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, ptr, width, height, near, far]);
  }

  /// Submits the camera intrinsics an undistort.pass corrects for: the focal
  /// lengths and principal point in pixels of the submitted frame, and the
  /// radial distortion coefficients (k1, k2 read). An empty array or zero focal
  /// length clears them, leaving an undistort.pass inert.
  submitCameraIntrinsics(fx: number, fy: number, cx: number, cy: number, distortion: Float32Array): void {
    if (distortion.length === 0) {
      this.mod.ccall("goss_session_submit_camera_intrinsics", "number", ["number", "number", "number", "number", "number", "number", "number"], [this.handle, 0, 0, 0, 0, 0, 0]);
      return;
    }
    const ptr = this.scratch(distortion.length * 4);
    this.mod.HEAPF32.set(distortion, ptr >> 2);
    this.mod.ccall("goss_session_submit_camera_intrinsics", "number", ["number", "number", "number", "number", "number", "number", "number"], [this.handle, fx, fy, cx, cy, ptr, distortion.length]);
  }

  /// Submits one device gravity sample with its timestamp in microseconds. A
  /// rolling.pass reads the image-plane motion derived from consecutive samples
  /// to correct rolling-shutter skew; feed one per frame from the IMU. A
  /// near-zero vector clears the stream, leaving a rolling.pass inert.
  submitOrientation(gravityX: number, gravityY: number, gravityZ: number, timestampUs: bigint = 0n): void {
    this.mod.ccall("goss_session_submit_orientation", "number", ["number", "number", "number", "number", "number"], [this.handle, gravityX, gravityY, gravityZ, timestampUs]);
  }

  /// Feeds a host info value keyed by name, the rail an info sticker reads: a
  /// text.2d node with a matching content_source shows the latest value each
  /// frame (a time, a place, a sensor reading). A null value clears the key.
  setInfo(key: string, value: string | null): void {
    const keyBytes = new TextEncoder().encode(key);
    const keyPtr = this.mod.ccall("goss_alloc", "number", ["number"], [keyBytes.length || 1]) as number;
    this.mod.HEAPU8.set(keyBytes, keyPtr);
    let valuePtr = 0;
    let valueLen = 0;
    let valueBytes: Uint8Array | null = null;
    if (value !== null) {
      valueBytes = new TextEncoder().encode(value);
      valueLen = valueBytes.length;
      valuePtr = this.mod.ccall("goss_alloc", "number", ["number"], [valueLen || 1]) as number;
      this.mod.HEAPU8.set(valueBytes, valuePtr);
    }
    this.mod.ccall("goss_session_set_info", "number", ["number", "number", "number", "number", "number"], [this.handle, keyPtr, keyBytes.length, valuePtr, valueLen]);
    this.mod.ccall("goss_free", null, ["number", "number"], [keyPtr, keyBytes.length || 1]);
    if (valuePtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [valuePtr, valueLen || 1]);
  }

  /// Serializes the active lens's parameter state to a blob a connected lens
  /// publishes so the cloud syncs it to peers, or null with no lens.
  snapshotLensState(): Uint8Array | null {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const view = () => new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    let out: Uint8Array | null = null;
    if ((this.mod.ccall("goss_session_snapshot_lens_state", "number", ["number", "number", "number", "number"], [this.handle, 0, 0, lenPtr]) as number) === 0) {
      const needed = view();
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed || 1]) as number;
      if ((this.mod.ccall("goss_session_snapshot_lens_state", "number", ["number", "number", "number", "number"], [this.handle, outPtr, needed, lenPtr]) as number) === 0) {
        out = this.mod.HEAPU8.slice(outPtr, outPtr + view());
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed || 1]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    return out;
  }

  /// Applies a peer's lens-state blob to the active lens, clamping each value
  /// into its parameter so two runtimes on the same lens converge.
  applyLensState(blob: Uint8Array): void {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [blob.length || 1]) as number;
    this.mod.HEAPU8.set(blob, ptr);
    this.mod.ccall("goss_session_apply_lens_state", "number", ["number", "number", "number"], [this.handle, ptr, blob.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, blob.length || 1]);
  }

  /// The active lens's content-provenance manifest as JSON (producer, lens,
  /// whether the frame is model-generated or edited, and the operations), for the
  /// host to bind to a capture per C2PA. Null with no active lens.
  captureProvenance(): string | null {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const view = () => new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    let json: string | null = null;
    if ((this.mod.ccall("goss_session_capture_provenance", "number", ["number", "number", "number", "number"], [this.handle, 0, 0, lenPtr]) as number) === 0) {
      const needed = view();
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed || 1]) as number;
      if ((this.mod.ccall("goss_session_capture_provenance", "number", ["number", "number", "number", "number"], [this.handle, outPtr, needed, lenPtr]) as number) === 0) {
        json = new TextDecoder().decode(this.mod.HEAPU8.slice(outPtr, outPtr + view()));
      }
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed || 1]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    return json;
  }

  /// Captures the current viewpoint (the last submitted world pose and depth) into
  /// a guided scan, back-projecting the depth into a deterministic gaussian
  /// reconstruction, and returns the scan's coverage so the app can steer the user
  /// to the next uncovered viewpoint. Reset with resetCapture.
  captureView(): CaptureGuidance {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [24]) as number;
    this.mod.ccall("goss_session_capture_view", "number", ["number", "number"], [this.handle, ptr]);
    const guidance: CaptureGuidance = {
      covered: this.mod.getValue(ptr, "i32") >>> 0,
      total: this.mod.getValue(ptr + 4, "i32") >>> 0,
      complete: this.mod.getValue(ptr + 8, "i32") !== 0,
      viewCount: this.mod.getValue(ptr + 12, "i32") >>> 0,
      splatCount: this.mod.getValue(ptr + 16, "i32") >>> 0,
      nextYaw: this.mod.getValue(ptr + 20, "float"),
    };
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 24]);
    return guidance;
  }

  /// Clears a guided-capture scan: its covered targets, poses, and reconstruction.
  resetCapture(): void {
    this.mod.ccall("goss_session_reset_capture", "number", ["number"], [this.handle]);
  }

  /// Enables or disables on-device dubbing: when on, a dub-bound audio.infer node
  /// synthesizes its decoded caption or translation to speech and plays it into
  /// the lens mixer. Off by default; a host turns it on for a voice-over.
  setDubbing(enabled: boolean): void {
    this.mod.ccall("goss_session_set_dubbing", "number", ["number", "number"], [this.handle, enabled ? 1 : 0]);
  }

  /// The latest caption an audio.infer node decoded, by the node's id, or null
  /// when that node has no caption binding or nothing decoded yet. On-device ASR
  /// the app can draw as a live subtitle. A length probe sizes the buffer.
  captionText(nodeId: string): string | null {
    const id = new TextEncoder().encode(nodeId);
    const idPtr = this.mod.ccall("goss_alloc", "number", ["number"], [id.length || 1]) as number;
    this.mod.HEAPU8.set(id, idPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const readLen = () => new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    const args = ["number", "number", "number", "number", "number", "number"];
    const probe = this.mod.ccall("goss_session_caption_text", "number", args, [this.handle, idPtr, id.length, 0, 0, lenPtr]) as number;
    const needed = readLen();
    let result: string | null = null;
    if (probe === 0 && needed > 0) {
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      const status = this.mod.ccall("goss_session_caption_text", "number", args, [this.handle, idPtr, id.length, outPtr, needed, lenPtr]) as number;
      const written = readLen();
      if (status === 0) result = new TextDecoder().decode(this.mod.HEAPU8.slice(outPtr, outPtr + written));
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [idPtr, id.length || 1]);
    return result;
  }

  /// Hands the engine one bundle asset's bytes under its manifest name ahead
  /// of activateLens, so a lens's models, references, and label files load
  /// from memory - the door the web's inference nodes activate through. An
  /// empty array removes a staged name; the engine keeps its own copy.
  provideLensAsset(name: string, bytes: Uint8Array): void {
    const id = new TextEncoder().encode(name);
    const idPtr = this.mod.ccall("goss_alloc", "number", ["number"], [id.length || 1]) as number;
    this.mod.HEAPU8.set(id, idPtr);
    let bytesPtr = 0;
    if (bytes.length > 0) {
      bytesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number;
      this.mod.HEAPU8.set(bytes, bytesPtr);
    }
    const args = ["number", "number", "number", "number", "number"];
    const status = this.mod.ccall("goss_session_provide_lens_asset", "number", args, [this.handle, idPtr, id.length, bytesPtr, bytes.length]) as number;
    if (bytesPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [bytesPtr, bytes.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [idPtr, id.length || 1]);
    if (status !== 0) throw new Error(`provideLensAsset failed (${status})`);
  }

  /// One ml.infer node's whole published output tensor, by the node's id and
  /// tensor index, or null before the model's first publish or when the node
  /// or tensor does not exist. A length probe sizes the read, so detections,
  /// embeddings, and logits come back at their own length.
  mlOutput(nodeId: string, tensor = 0): Float32Array | null {
    const id = new TextEncoder().encode(nodeId);
    const idPtr = this.mod.ccall("goss_alloc", "number", ["number"], [id.length || 1]) as number;
    this.mod.HEAPU8.set(id, idPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const readLen = () => new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    const args = ["number", "number", "number", "number", "number", "number", "number"];
    this.mod.ccall("goss_session_ml_output", "number", args, [this.handle, idPtr, id.length, tensor, 0, 0, lenPtr]);
    const needed = readLen();
    let result: Float32Array | null = null;
    if (needed > 0) {
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed * 4]) as number;
      const status = this.mod.ccall("goss_session_ml_output", "number", args, [this.handle, idPtr, id.length, tensor, outPtr, needed, lenPtr]) as number;
      if (status === 0) result = this.mod.HEAPF32.slice(outPtr >> 2, (outPtr >> 2) + needed);
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed * 4]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [idPtr, id.length || 1]);
    return result;
  }

  /// One ml.infer node's mask-bound output resampled to the fixed
  /// segmentation plane, or null when the node has no mask binding or the
  /// model has not published yet.
  mlMask(nodeId: string): Float32Array | null {
    const id = new TextEncoder().encode(nodeId);
    const idPtr = this.mod.ccall("goss_alloc", "number", ["number"], [id.length || 1]) as number;
    this.mod.HEAPU8.set(id, idPtr);
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const readLen = () => new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
    const args = ["number", "number", "number", "number", "number", "number"];
    this.mod.ccall("goss_session_ml_mask", "number", args, [this.handle, idPtr, id.length, 0, 0, lenPtr]);
    const needed = readLen();
    let result: Float32Array | null = null;
    if (needed > 0) {
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed * 4]) as number;
      const status = this.mod.ccall("goss_session_ml_mask", "number", args, [this.handle, idPtr, id.length, outPtr, needed, lenPtr]) as number;
      if (status === 0) result = this.mod.HEAPF32.slice(outPtr >> 2, (outPtr >> 2) + needed);
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed * 4]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    this.mod.ccall("goss_free", null, ["number", "number"], [idPtr, id.length || 1]);
    return result;
  }

  /// The recent diarized caption segment at index (0 the newest), or null when
  /// the index is past the segments held: the times it spanned, the speaker who
  /// spoke it, and its text, a speaker-tagged transcript for diarized subtitles.
  captionSegment(index: number): { startUs: bigint; endUs: bigint; speaker: number; text: string } | null {
    const segPtr = this.mod.ccall("goss_alloc", "number", ["number"], [24]) as number;
    const status = this.mod.ccall("goss_session_caption_segment", "number", ["number", "number", "number"], [this.handle, index, segPtr]) as number;
    if (status !== 0) {
      this.mod.ccall("goss_free", null, ["number", "number"], [segPtr, 24]);
      return null;
    }
    const dv = new DataView(this.mod.HEAPU8.buffer, segPtr, 24);
    const startUs = dv.getBigInt64(0, true);
    const endUs = dv.getBigInt64(8, true);
    const speaker = dv.getUint32(16, true);
    const textLen = dv.getUint32(20, true);
    this.mod.ccall("goss_free", null, ["number", "number"], [segPtr, 24]);
    let text = "";
    if (textLen > 0) {
      const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
      const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [textLen]) as number;
      const st = this.mod.ccall("goss_session_caption_segment_text", "number", ["number", "number", "number", "number", "number"], [this.handle, index, outPtr, textLen, lenPtr]) as number;
      const written = new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
      if (st === 0) text = new TextDecoder().decode(this.mod.HEAPU8.slice(outPtr, outPtr + written));
      this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, textLen]);
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    }
    return { startUs, endUs, speaker, text };
  }

  /// Segments a host-provided still image through the running segmenter: rgba
  /// is width by height RGBA8 pixels, row major. The mask reaches the active
  /// lens the way a camera frame's would.
  submitSegmentationImage(rgba: Uint8Array, width: number, height: number): void {
    const ptr = this.scratch(rgba.length);
    this.mod.HEAPU8.set(rgba, ptr);
    this.mod.ccall("goss_session_submit_segmentation_image", "number", ["number", "number", "number", "number"], [this.handle, ptr, width, height]);
  }

  /// Submits one RGBA exposure of an HDR bracket (width by height RGBA8, row
  /// major), converted to NV12 and fed to bracket-source temporal.fuse nodes; the
  /// fusion publishes once the ring holds a full bracket.
  submitFrameBracketRgba(rgba: Uint8Array, width: number, height: number): void {
    const ptr = this.scratch(rgba.length);
    this.mod.HEAPU8.set(rgba, ptr);
    this.mod.ccall("goss_session_submit_frame_bracket_rgba", "number", ["number", "number", "number", "number"], [this.handle, ptr, width, height]);
  }

  /// Submits one NV12 exposure of an HDR bracket, fed to bracket-source
  /// temporal.fuse nodes. y and uv are the plane bytes as submitFrameCopy takes.
  submitFrameBracket(y: Uint8Array, yStride: number, uv: Uint8Array, uvStride: number, width: number, height: number, colorStandard = 1, colorRange = 0): void {
    const yPtr = this.scratch(y.length + uv.length);
    this.mod.HEAPU8.set(y, yPtr);
    const uvPtr = yPtr + y.length;
    this.mod.HEAPU8.set(uv, uvPtr);
    this.mod.setValue(this.frameDescPtr, width, "i32");
    this.mod.setValue(this.frameDescPtr + 4, height, "i32");
    this.mod.setValue(this.frameDescPtr + 8, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 12, colorStandard, "i32");
    this.mod.setValue(this.frameDescPtr + 16, colorRange, "i32");
    this.mod.setValue(this.frameDescPtr + 20, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 24, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 28, 0, "i32");
    this.mod.ccall("goss_session_submit_frame_bracket", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, this.frameDescPtr, yPtr, yStride, uvPtr, uvStride]);
  }

  private submitPlanes(sym: string, y: Uint8Array, yStride: number, uv: Uint8Array, uvStride: number, width: number, height: number, colorStandard: number, colorRange: number, flags = 0): void {
    const yPtr = this.scratch(y.length + uv.length);
    this.mod.HEAPU8.set(y, yPtr);
    const uvPtr = yPtr + y.length;
    this.mod.HEAPU8.set(uv, uvPtr);
    this.mod.setValue(this.frameDescPtr, width, "i32");
    this.mod.setValue(this.frameDescPtr + 4, height, "i32");
    this.mod.setValue(this.frameDescPtr + 8, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 12, colorStandard, "i32");
    this.mod.setValue(this.frameDescPtr + 16, colorRange, "i32");
    this.mod.setValue(this.frameDescPtr + 20, flags, "i32");
    this.mod.setValue(this.frameDescPtr + 24, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 28, 0, "i32");
    this.mod.ccall(sym, "number", ["number", "number", "number", "number", "number", "number"], [this.handle, this.frameDescPtr, yPtr, yStride, uvPtr, uvStride]);
  }

  /// Feeds one NV12 frame to the in-engine trackers only (no render), for a host
  /// that renders elsewhere but wants the engine's face/hand/pose tracking. Web
  /// usually tracks in its own worker and feeds results through the producer path.
  trackFrame(y: Uint8Array, yStride: number, uv: Uint8Array, uvStride: number, width: number, height: number, colorStandard = 1, colorRange = 0, rotationDegrees = 0, mirrored = false): void {
    const flags = (((rotationDegrees / 90) & 3) << 8) | (mirrored ? 1 : 0);
    this.submitPlanes("goss_session_track_frame", y, yStride, uv, uvStride, width, height, colorStandard, colorRange, flags);
  }

  /// Submits one NV12 frame the engine copies into its own buffer (the caller may
  /// reuse the planes at once), the copy counterpart of submitFrameRgbaCopy.
  submitFrameCopy(y: Uint8Array, yStride: number, uv: Uint8Array, uvStride: number, width: number, height: number, colorStandard = 1, colorRange = 0): void {
    this.submitPlanes("goss_session_submit_frame_copy", y, yStride, uv, uvStride, width, height, colorStandard, colorRange);
  }

  /// Submits one NV12 frame of a driving performance for avatar reenactment, so
  /// the tracked avatar is posed from this source instead of the camera.
  submitAvatarSource(y: Uint8Array, yStride: number, uv: Uint8Array, uvStride: number, width: number, height: number, colorStandard = 1, colorRange = 0): void {
    this.submitPlanes("goss_session_submit_avatar_source", y, yStride, uv, uvStride, width, height, colorStandard, colorRange);
  }

  /// Reads the in-engine face tracker's single-face result, or null when no face
  /// is tracked; faceResultAt visits every face on the multi-face path.
  faceResult(): GossFaceOut | null {
    const ptr = this.scratch(FACE_RESULT_BYTES);
    if (this.mod.ccall("goss_session_face_result", "number", ["number", "number"], [this.handle, ptr]) !== 0) return null;
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, FACE_RESULT_BYTES);
    const lmStart = (ptr + 24) >> 2;
    const bsStart = lmStart + GOSS_FACE_LANDMARK_COUNT * 3;
    return {
      frameSerial: dv.getBigUint64(0, true),
      timestampUs: dv.getBigInt64(8, true),
      presence: dv.getFloat32(16, true),
      landmarkCount: dv.getUint32(20, true),
      landmarks: this.mod.HEAPF32.slice(lmStart, bsStart),
      blendshapes: this.mod.HEAPF32.slice(bsStart, bsStart + GOSS_FACE_BLENDSHAPE_COUNT),
    };
  }

  /// The tracked head pose as a 4x4 column-major matrix (16 floats), or null when
  /// no face is tracked, for anchoring 3D content to the head.
  facePose(): Float32Array | null {
    const ptr = this.scratch(64);
    if (this.mod.ccall("goss_session_face_pose", "number", ["number", "number"], [this.handle, ptr]) !== 0) return null;
    return this.mod.HEAPF32.slice(ptr >> 2, (ptr >> 2) + 16);
  }

  /// Reads the in-engine hand tracker's result, or null when no hand is tracked;
  /// hands past handCount are omitted.
  handResult(): GossHandOut | null {
    const ptr = this.scratch(HAND_RESULT_BYTES);
    if (this.mod.ccall("goss_session_hand_result", "number", ["number", "number"], [this.handle, ptr]) !== 0) return null;
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, HAND_RESULT_BYTES);
    const count = dv.getUint32(16, true);
    const hands: GossHandOne[] = [];
    for (let i = 0; i < count && i < GOSS_HAND_MAX; i += 1) {
      const base = ptr + 24 + i * HAND_ONE_BYTES;
      const lm = (base + 16) >> 2;
      hands.push({
        presence: dv.getFloat32(24 + i * HAND_ONE_BYTES, true),
        handedness: dv.getFloat32(24 + i * HAND_ONE_BYTES + 4, true),
        gesture: dv.getUint32(24 + i * HAND_ONE_BYTES + 8, true),
        gestureScore: dv.getFloat32(24 + i * HAND_ONE_BYTES + 12, true),
        landmarks: this.mod.HEAPF32.slice(lm, lm + GOSS_HAND_LANDMARK_COUNT * 3),
      });
    }
    return { frameSerial: dv.getBigUint64(0, true), timestampUs: dv.getBigInt64(8, true), hands };
  }

  /// Reads the in-engine pose tracker's single-body result, or null when no body
  /// is tracked; bodyResultAt visits every body on the multi-person path.
  poseResult(): GossPoseOut | null {
    const ptr = this.scratch(POSE_RESULT_BYTES);
    if (this.mod.ccall("goss_session_pose_result", "number", ["number", "number"], [this.handle, ptr]) !== 0) return null;
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, POSE_RESULT_BYTES);
    const lmStart = (ptr + 24) >> 2;
    const visStart = lmStart + GOSS_POSE_LANDMARK_COUNT * 3;
    const presStart = visStart + GOSS_POSE_LANDMARK_COUNT;
    return {
      frameSerial: dv.getBigUint64(0, true),
      timestampUs: dv.getBigInt64(8, true),
      presence: dv.getFloat32(16, true),
      landmarkCount: dv.getUint32(20, true),
      landmarks: this.mod.HEAPF32.slice(lmStart, visStart),
      visibilities: this.mod.HEAPF32.slice(visStart, presStart),
      presences: this.mod.HEAPF32.slice(presStart, presStart + GOSS_POSE_LANDMARK_COUNT),
    };
  }

  /// Samples a reference photo's makeup color per face part, so a tint.pass
  /// with a reference source paints the live face in that color. rgba is width
  /// by height RGBA8; landmarks is the reference face's 478 x, y, z points. An
  /// empty landmarks array clears the reference.
  setMakeupReference(rgba: Uint8Array, width: number, height: number, landmarks: Float32Array): void {
    if (landmarks.length === 0) {
      this.mod.ccall("goss_session_set_makeup_reference", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, 0, 0, 0, 0, 0]);
      return;
    }
    const rptr = this.mod.ccall("goss_alloc", "number", ["number"], [rgba.length]) as number;
    this.mod.HEAPU8.set(rgba, rptr);
    const lbytes = landmarks.length * 4;
    const lptr = this.mod.ccall("goss_alloc", "number", ["number"], [lbytes]) as number;
    this.mod.HEAPF32.set(landmarks, lptr >> 2);
    this.mod.ccall("goss_session_set_makeup_reference", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, rptr, width, height, lptr, landmarks.length / 3]);
    this.mod.ccall("goss_free", null, ["number", "number"], [rptr, rgba.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [lptr, lbytes]);
  }

  /// The number of bodies the last submitBodies kept, zero to GOSS_BODY_MAX.
  bodyCount(): number {
    const ptr = this.scratch(4);
    this.mod.ccall("goss_session_body_count", "number", ["number", "number"], [this.handle, ptr]);
    return this.mod.HEAP32[ptr >> 2]!;
  }

  /// Reads the index-th submitted body, or null once index reaches bodyCount,
  /// so a caller loops zero to bodyCount to visit every body.
  bodyResultAt(index: number): GossPoseOut | null {
    const ptr = this.scratch(POSE_RESULT_BYTES);
    const status = this.mod.ccall("goss_session_body_result_at", "number", ["number", "number", "number"], [this.handle, index, ptr]) as number;
    if (status !== 0) return null;
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, POSE_RESULT_BYTES);
    const lmStart = (ptr + 24) >> 2;
    const visStart = lmStart + GOSS_POSE_LANDMARK_COUNT * 3;
    const presStart = visStart + GOSS_POSE_LANDMARK_COUNT;
    const out: GossPoseOut = {
      frameSerial: dv.getBigUint64(0, true),
      timestampUs: dv.getBigInt64(8, true),
      presence: dv.getFloat32(16, true),
      landmarkCount: dv.getUint32(20, true),
      landmarks: this.mod.HEAPF32.slice(lmStart, visStart),
      visibilities: this.mod.HEAPF32.slice(visStart, presStart),
      presences: this.mod.HEAPF32.slice(presStart, presStart + GOSS_POSE_LANDMARK_COUNT),
    };
    return out;
  }

  /// The tracked point (x, y in frame pixels, z in the same scale) of a named
  /// face region, or null until a face is tracked.
  faceRegion(region: GossFaceRegion): [number, number, number] | null {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const status = this.mod.ccall("goss_session_face_region", "number", ["number", "number", "number"], [this.handle, region, ptr]) as number;
    if (status !== 0) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 12]);
      return null;
    }
    const w = ptr >> 2;
    const out: [number, number, number] = [this.mod.HEAPF32[w], this.mod.HEAPF32[w + 1], this.mod.HEAPF32[w + 2]];
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 12]);
    return out;
  }

  /// The tracked point (x, y in frame pixels, z in the same scale) of a named
  /// body skeleton joint, or null until a body is tracked.
  bodyJoint(joint: GossBodyJoint): [number, number, number] | null {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const status = this.mod.ccall("goss_session_body_joint", "number", ["number", "number", "number"], [this.handle, joint, ptr]) as number;
    if (status !== 0) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 12]);
      return null;
    }
    const w = ptr >> 2;
    const out: [number, number, number] = [this.mod.HEAPF32[w], this.mod.HEAPF32[w + 1], this.mod.HEAPF32[w + 2]];
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 12]);
    return out;
  }

  /// The tracked point (x, y in frame pixels, z in the same scale) of a named
  /// joint on the handIndex-th tracked hand, or null until that hand is tracked.
  handJoint(joint: GossHandJoint, handIndex = 0): [number, number, number] | null {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const status = this.mod.ccall("goss_session_hand_joint", "number", ["number", "number", "number", "number"], [this.handle, handIndex, joint, ptr]) as number;
    if (status !== 0) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 12]);
      return null;
    }
    const w = ptr >> 2;
    const out: [number, number, number] = [this.mod.HEAPF32[w], this.mod.HEAPF32[w + 1], this.mod.HEAPF32[w + 2]];
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 12]);
    return out;
  }

  /// Runs the in-engine segmenter on the camera frames: model is any square RGB
  /// segmenter (portrait or a multi-class scene net, up to 32 classes), read for
  /// its own tensor dimensions; threads is the worker count. A build with no
  /// inference stack returns unsupported and setSegmentationMask is used instead.
  enableSegmentation(model: Uint8Array, threads: number): void {
    const modelPtr = model.length > 0 ? (this.mod.ccall("goss_alloc", "number", ["number"], [model.length]) as number) : 0;
    if (modelPtr) this.mod.HEAPU8.set(model, modelPtr);
    this.mod.ccall("goss_session_enable_segmentation", "number", ["number", "number", "number", "number"], [this.handle, modelPtr, model.length, threads]);
    if (modelPtr) this.mod.ccall("goss_free", null, ["number", "number"], [modelPtr, model.length]);
  }

  /// Tears the in-engine segmenter down; the subject and class channels go empty.
  disableSegmentation(): void {
    this.mod.ccall("goss_session_disable_segmentation", "number", ["number"], [this.handle]);
  }

  private enableTracker(sym: string, task: Uint8Array, threads: number): void {
    const ptr = task.length > 0 ? (this.mod.ccall("goss_alloc", "number", ["number"], [task.length]) as number) : 0;
    if (ptr) this.mod.HEAPU8.set(task, ptr);
    this.mod.ccall(sym, "number", ["number", "number", "number", "number"], [this.handle, ptr, task.length, threads]);
    if (ptr) this.mod.ccall("goss_free", null, ["number", "number"], [ptr, task.length]);
  }

  /// Enables the in-engine face tracker: task is a mediapipe face-landmarker
  /// .task, threads the worker count. Web usually feeds faces through the
  /// producer path (submitFaces); a build with no inference stack returns
  /// unsupported.
  // Age assurance: a run over the tracked face that gates on quality, asks for
  // movements a picture cannot make, estimates age through a model and answers
  // pass, inconclusive or fail per threshold. Nothing about the face outlives
  // the run.

  /// Starts a run, replacing one in progress; it is fed from every tracked
  /// frame or submitted face.
  private allocScratch(size: number): number {
    return this.mod.ccall("goss_alloc", "number", ["number"], [size]) as number;
  }

  private freeScratch(ptr: number, size: number): void {
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
  }

  beginAssurance(config: GossAssuranceConfig): boolean {
    const ptr = this.allocScratch(GOSS_ASSURANCE_CONFIG_BYTES);
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_ASSURANCE_CONFIG_BYTES);
    const thresholds = config.thresholds.slice(0, 4);
    const challenges = (config.challenges ?? []).slice(0, 4);
    for (let i = 0; i < 4; i += 1) {
      v.setFloat32(i * 4, thresholds[i] ?? 0, true);
      v.setUint32(20 + i * 4, challenges[i] ?? 0, true);
    }
    v.setUint32(16, thresholds.length, true);
    v.setUint32(36, challenges.length, true);
    v.setFloat32(40, config.marginYears ?? 0, true);
    v.setUint32(44, config.window ?? 8, true);
    v.setFloat32(48, config.minFaceFraction ?? 0.12, true);
    v.setFloat32(52, config.minSharpness ?? 0.15, true);
    v.setUint32(56, config.challengeFrames ?? 150, true);
    v.setUint32(60, config.stillFrames ?? 90, true);
    v.setFloat32(64, config.spoofFloor ?? 0.5, true);
    v.setUint32(68, config.inferEvery ?? 0, true);
    v.setUint32(72, config.requirePassive ? 1 : 0, true);
    v.setUint32(76, config.minLiveScores ?? 0, true);
    v.setUint32(80, config.minEstimates ?? 0, true);
    v.setUint32(84, config.maxFrames ?? 0, true);
    v.setFloat32(88, config.confidence ?? 0.9, true);
    v.setFloat32(92, config.subjectJump ?? 0.5, true);
    const status = this.mod.ccall("goss_session_assurance_begin", "number", ["number", "number"], [this.handle, ptr]) as number;
    this.freeScratch(ptr, GOSS_ASSURANCE_CONFIG_BYTES);
    return status === 0;
  }

  private writeAssuranceModel(ptr: number, binding: GossAssuranceModel): void {
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_ASSURANCE_MODEL_BYTES);
    v.setInt32(0, binding.tensor ?? 0, true);
    v.setInt32(4, binding.index ?? 0, true);
    v.setInt32(8, binding.count ?? 1, true);
    v.setInt32(12, binding.pick ?? 0, true);
    v.setInt32(16, binding.map ?? 0, true);
    v.setInt32(20, binding.mode ?? 0, true);
    v.setFloat32(24, binding.scale ?? 1, true);
    v.setFloat32(28, binding.offset ?? 0, true);
    v.setFloat32(32, binding.errorYears ?? 0, true);
    for (let i = 0; i < 16; i += 1) v.setFloat32(36 + i * 4, binding.binCentre?.[i] ?? 0, true);
    v.setUint32(100, binding.inputRange ?? 0, true);
    v.setUint32(104, binding.bgr ? 1 : 0, true);
    v.setInt32(108, binding.threads ?? 1, true);
    for (let i = 0; i < 3; i += 1) {
      v.setFloat32(112 + i * 4, binding.inputMean?.[i] ?? 0, true);
      v.setFloat32(124 + i * 4, binding.inputStd?.[i] ?? 1, true);
    }
    v.setFloat32(136, binding.cropScale ?? 0, true);
  }

  private readAssuranceModel(ptr: number): GossAssuranceModel {
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_ASSURANCE_MODEL_BYTES);
    const binCentre: number[] = [];
    for (let i = 0; i < 16; i += 1) binCentre.push(v.getFloat32(36 + i * 4, true));
    return {
      tensor: v.getInt32(0, true),
      index: v.getInt32(4, true),
      count: v.getInt32(8, true),
      pick: v.getInt32(12, true),
      map: v.getInt32(16, true),
      mode: v.getInt32(20, true),
      scale: v.getFloat32(24, true),
      offset: v.getFloat32(28, true),
      errorYears: v.getFloat32(32, true),
      binCentre,
      inputRange: v.getUint32(100, true),
      bgr: v.getUint32(104, true) !== 0,
      threads: v.getInt32(108, true),
      inputMean: [v.getFloat32(112, true), v.getFloat32(116, true), v.getFloat32(120, true)],
      inputStd: [v.getFloat32(124, true), v.getFloat32(128, true), v.getFloat32(132, true)],
      cropScale: v.getFloat32(136, true),
    };
  }

  /// Attaches a model to the run, GOSS_ASSURANCE_MODEL_AGE or
  /// GOSS_ASSURANCE_MODEL_LIVENESS; TFLite or ONNX by its own bytes. Needs
  /// load_model in scope.
  attachAssuranceModel(kind: number, model: Uint8Array, binding: GossAssuranceModel): boolean {
    const ptr = this.allocScratch(model.length);
    const bindPtr = this.allocScratch(GOSS_ASSURANCE_MODEL_BYTES);
    this.mod.HEAPU8.set(model, ptr);
    this.writeAssuranceModel(bindPtr, binding);
    const status = this.mod.ccall(
      "goss_session_assurance_attach_model",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, kind, ptr, model.length, bindPtr],
    ) as number;
    this.freeScratch(ptr, model.length);
    this.freeScratch(bindPtr, GOSS_ASSURANCE_MODEL_BYTES);
    return status === 0;
  }

  /// Where the run stands, for prompting the person; null without a run.
  assuranceState(): GossAssuranceState | null {
    const ptr = this.allocScratch(GOSS_ASSURANCE_STATE_BYTES);
    const status = this.mod.ccall("goss_session_assurance_state", "number", ["number", "number"], [this.handle, ptr]) as number;
    if (status !== 0) {
      this.freeScratch(ptr, GOSS_ASSURANCE_STATE_BYTES);
      return null;
    }
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_ASSURANCE_STATE_BYTES);
    const out: GossAssuranceState = {
      phase: v.getUint32(0, true),
      challenge: v.getUint32(4, true),
      challengeIndex: v.getUint32(8, true),
      quality: v.getUint32(12, true),
      frames: v.getUint32(16, true),
      faceFrames: v.getUint32(20, true),
      estimateCount: v.getUint32(24, true),
      liveness: v.getUint32(28, true),
      reason: v.getUint32(32, true),
    };
    this.freeScratch(ptr, GOSS_ASSURANCE_STATE_BYTES);
    return out;
  }

  /// What the run has concluded so far; final once the phase is done.
  assuranceResult(): GossAssuranceResult | null {
    const ptr = this.allocScratch(GOSS_ASSURANCE_RESULT_BYTES);
    const status = this.mod.ccall("goss_session_assurance_result", "number", ["number", "number"], [this.handle, ptr]) as number;
    if (status !== 0) {
      this.freeScratch(ptr, GOSS_ASSURANCE_RESULT_BYTES);
      return null;
    }
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_ASSURANCE_RESULT_BYTES);
    const count = Math.min(v.getUint32(32, true), 4);
    const outcomes: number[] = [];
    const thresholds: number[] = [];
    const probabilities: number[] = [];
    for (let i = 0; i < count; i += 1) {
      outcomes.push(v.getUint32(i * 4, true));
      thresholds.push(v.getFloat32(16 + i * 4, true));
      probabilities.push(v.getFloat32(100 + i * 4, true));
    }
    const out: GossAssuranceResult = {
      outcomes,
      thresholds,
      estimateYears: v.getUint32(36, true) !== 0 ? v.getFloat32(40, true) : null,
      marginYears: v.getFloat32(44, true),
      liveness: v.getUint32(48, true),
      reason: v.getUint32(52, true),
      quality: v.getUint32(56, true),
      frames: v.getUint32(60, true),
      faceFrames: v.getUint32(64, true),
      estimateCount: v.getUint32(68, true),
      ageModelDigest: v.getBigUint64(72, true),
      liveModelDigest: v.getBigUint64(80, true),
      liveScores: v.getUint32(88, true),
      liveLow: v.getUint32(92, true),
      final: v.getUint32(96, true) !== 0,
      probabilities,
    };
    this.freeScratch(ptr, GOSS_ASSURANCE_RESULT_BYTES);
    return out;
  }

  /// Ends the run and frees everything it held, models included.
  endAssurance(): void {
    this.mod.ccall("goss_session_assurance_end", "number", ["number"], [this.handle]);
  }

  /// The binding for the age model the engine pins, so the shipped model is
  /// attached without retyping how it is read.
  ageModelBinding(): GossAssuranceModel | null {
    const ptr = this.allocScratch(GOSS_ASSURANCE_MODEL_BYTES);
    const status = this.mod.ccall("goss_assurance_age_binding", "number", ["number"], [ptr]) as number;
    const out = status === 0 ? this.readAssuranceModel(ptr) : null;
    this.freeScratch(ptr, GOSS_ASSURANCE_MODEL_BYTES);
    return out;
  }

  /// Starts a content-analysis run, replacing one in progress; needs the
  /// classify verb in scope.
  beginSafety(config: GossSafetyConfig = {}): boolean {
    const ptr = this.allocScratch(GOSS_SAFETY_CONFIG_BYTES);
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_SAFETY_CONFIG_BYTES);
    v.setFloat32(0, config.threshold ?? 0.5, true);
    v.setUint32(4, config.enter ?? 3, true);
    v.setUint32(8, config.leave ?? 8, true);
    v.setUint32(12, config.decayOver ?? 16, true);
    const status = this.mod.ccall("goss_session_safety_begin", "number", ["number", "number"], [this.handle, ptr]) as number;
    this.freeScratch(ptr, GOSS_SAFETY_CONFIG_BYTES);
    return status === 0;
  }

  /// Feeds one analysis in. A category this build does not know, or a score
  /// outside zero to one, is dropped rather than guessed at, and every
  /// category not named here is advanced as an absence.
  submitSafety(observations: GossSafetyObservation[]): boolean {
    const bytes = GOSS_SAFETY_OBSERVATION_BYTES * Math.max(observations.length, 1);
    const ptr = this.allocScratch(bytes);
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, bytes);
    observations.forEach((o, i) => {
      const at = i * GOSS_SAFETY_OBSERVATION_BYTES;
      v.setUint32(at, o.category, true);
      v.setFloat32(at + 4, o.score, true);
      v.setUint32(at + 8, o.calibration ?? GOSS_SAFETY_RAW, true);
      v.setFloat32(at + 12, o.x ?? 0, true);
      v.setFloat32(at + 16, o.y ?? 0, true);
      v.setFloat32(at + 20, o.w ?? 1, true);
      v.setFloat32(at + 24, o.h ?? 1, true);
      v.setBigInt64(at + 32, o.startUs ?? 0n, true);
      v.setBigInt64(at + 40, o.endUs ?? 0n, true);
      v.setBigUint64(at + 48, o.modelDigest ?? 0n, true);
    });
    const status = this.mod.ccall(
      "goss_session_safety_submit",
      "number",
      ["number", "number", "number"],
      [this.handle, ptr, observations.length],
    ) as number;
    this.freeScratch(ptr, bytes);
    return status === 0;
  }

  /// What the run holds now, one entry per category it has seen.
  /**
   * How a single-channel frame is painted and what its counts mean. A span of
   * zero reads the span per frame, which is what makes a narrow thermal scene
   * visible; a declared span holds one scale so two frames are comparable.
   */
  setMonoMapping(
    palette: GossMonoPalette = GossMonoPalette.Grey,
    spanLow = 0,
    spanHigh = 0,
    kelvinPerCount = 0,
    kelvinAtZero = 0,
  ): boolean {
    const ptr = this.allocScratch(GOSS_MONO_MAPPING_BYTES);
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_MONO_MAPPING_BYTES);
    v.setUint32(0, palette, true);
    v.setUint32(4, spanLow, true);
    v.setUint32(8, spanHigh, true);
    v.setFloat32(12, kelvinPerCount, true);
    v.setFloat32(16, kelvinAtZero, true);
    return this.mod.ccall("goss_session_set_mono_mapping", "number", ["number", "number"], [this.handle, ptr]) === 0;
  }

  /**
   * What the last single-channel frame held, or null before one has been
   * submitted. The kelvin fields are set only where calibrated is 1.
   */
  monoReading(): GossMonoReading | null {
    const ptr = this.allocScratch(GOSS_MONO_READING_BYTES);
    const status = this.mod.ccall("goss_session_mono_reading", "number", ["number", "number"], [this.handle, ptr]) as number;
    if (status !== 0) return null;
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_MONO_READING_BYTES);
    return {
      lowCounts: v.getUint32(0, true),
      highCounts: v.getUint32(4, true),
      meanCounts: v.getFloat32(8, true),
      lowKelvin: v.getFloat32(12, true),
      highKelvin: v.getFloat32(16, true),
      meanKelvin: v.getFloat32(20, true),
      hotX: v.getFloat32(24, true),
      hotY: v.getFloat32(28, true),
      coldX: v.getFloat32(32, true),
      coldY: v.getFloat32(36, true),
      calibrated: v.getUint32(40, true),
      frames: v.getUint32(44, true),
    };
  }

  safetyVerdicts(): GossSafetyVerdict[] {
    const capacity = 64;
    const bytes = GOSS_SAFETY_VERDICT_BYTES * capacity;
    const ptr = this.allocScratch(bytes);
    const countPtr = this.allocScratch(4);
    const status = this.mod.ccall(
      "goss_session_safety_verdicts",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, ptr, capacity, countPtr],
    ) as number;
    const out: GossSafetyVerdict[] = [];
    if (status === 0) {
      const count = Math.min(new DataView(this.mod.HEAPU8.buffer, countPtr, 4).getUint32(0, true), capacity);
      const v = new DataView(this.mod.HEAPU8.buffer, ptr, bytes);
      for (let i = 0; i < count; i += 1) {
        const at = i * GOSS_SAFETY_VERDICT_BYTES;
        out.push({
          category: v.getUint32(at, true),
          presence: v.getUint32(at + 4, true),
          readings: v.getUint32(at + 8, true),
          calibration: v.getUint32(at + 12, true),
          mean: v.getFloat32(at + 16, true),
          peak: v.getFloat32(at + 20, true),
          beganUs: v.getBigInt64(at + 24, true),
          lastUs: v.getBigInt64(at + 32, true),
          modelDigest: v.getBigUint64(at + 40, true),
          mixed: v.getUint32(at + 48, true) !== 0,
        });
      }
    }
    this.freeScratch(ptr, bytes);
    this.freeScratch(countPtr, 4);
    return out;
  }

  /// Attaches a visual classifier to the open run, replacing one already there
  /// and starting the evidence again. The weights are the caller's and so is
  /// the mapping from an output to a category.
  attachSafetyModel(model: Uint8Array, binding: GossSafetyModel): boolean {
    const ptr = this.allocScratch(model.length);
    const bindPtr = this.allocScratch(GOSS_SAFETY_MODEL_BYTES);
    this.mod.HEAPU8.set(model, ptr);
    this.writeSafetyModel(bindPtr, binding);
    const status = this.mod.ccall(
      "goss_session_safety_attach_model",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, ptr, model.length, bindPtr],
    ) as number;
    this.freeScratch(ptr, model.length);
    this.freeScratch(bindPtr, GOSS_SAFETY_MODEL_BYTES);
    return status === 0;
  }

  /// What the attached classifier publishes: how many output tensors it has,
  /// and how many values the one the binding names holds. A caller wiring a
  /// binding reads this rather than guessing where its scores are.
  safetyOutputs(): { tensors: number; length: number } | null {
    const ptr = this.allocScratch(16);
    const status = this.mod.ccall("goss_session_safety_outputs", "number", ["number", "number", "number"], [this.handle, ptr, ptr + 8]) as number;
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, 16);
    const out = status === 0 ? { tensors: v.getUint32(0, true), length: Number(v.getBigUint64(8, true)) } : null;
    this.freeScratch(ptr, 16);
    return out;
  }

  /// How much of the frame moved last time it was read, as tiles out of the
  /// total, so a caller tells something moving in front of the camera from the
  /// camera moving.
  safetyMotion(): { tiles: number; total: number } | null {
    const ptr = this.allocScratch(8);
    const status = this.mod.ccall("goss_session_safety_motion", "number", ["number", "number", "number"], [this.handle, ptr, ptr + 4]) as number;
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, 8);
    const out = status === 0 ? { tiles: v.getUint32(0, true), total: v.getUint32(4, true) } : null;
    this.freeScratch(ptr, 8);
    return out;
  }

  /// What the cascade did not pay for: inferences skipped because the picture
  /// was not worth reading, and because the scene had not changed since the
  /// answer the run is still holding.
  safetySkipped(): { unusable: number; unchanged: number } | null {
    const ptr = this.allocScratch(8);
    const status = this.mod.ccall("goss_session_safety_skipped", "number", ["number", "number", "number"], [this.handle, ptr, ptr + 4]) as number;
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, 8);
    const out = status === 0 ? { unusable: v.getUint32(0, true), unchanged: v.getUint32(4, true) } : null;
    this.freeScratch(ptr, 8);
    return out;
  }

  /// Frames the run has read, and times the attached classifier answered. An
  /// empty verdict list means a net that never ran or one that ran and found
  /// nothing, and these tell those apart.
  safetyProgress(): { frames: number; answers: number } | null {
    const ptr = this.allocScratch(8);
    const status = this.mod.ccall("goss_session_safety_progress", "number", ["number", "number", "number"], [this.handle, ptr, ptr + 4]) as number;
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, 8);
    const out = status === 0 ? { frames: v.getUint32(0, true), answers: v.getUint32(4, true) } : null;
    this.freeScratch(ptr, 8);
    return out;
  }

  /// Attaches a clip classifier: a net reading a run of frames rather than
  /// one, so an activity that only exists over time can be read at all.
  attachSafetyActivity(model: Uint8Array, binding: GossSafetyActivityModel): boolean {
    const modelPtr = this.allocScratch(Math.max(model.length, 1));
    const bindPtr = this.allocScratch(GOSS_SAFETY_ACTIVITY_MODEL_BYTES);
    this.mod.HEAPU8.set(model, modelPtr);
    const v = new DataView(this.mod.HEAPU8.buffer, bindPtr, GOSS_SAFETY_ACTIVITY_MODEL_BYTES);
    v.setUint32(0, binding.threads ?? 1, true);
    v.setUint32(4, binding.frames ?? 8, true);
    v.setUint32(8, binding.mapped, true);
    v.setUint32(12, binding.map ?? 0, true);
    v.setUint32(16, binding.calibration ?? GOSS_SAFETY_RAW, true);
    v.setUint32(20, binding.inferEvery ?? 3, true);
    v.setUint32(24, binding.inputRange ?? 0, true);
    v.setUint32(28, binding.bgr ? 1 : 0, true);
    v.setFloat32(32, binding.crop ?? 1, true);
    for (let i = 0; i < 3; i += 1) {
      v.setFloat32(36 + i * 4, binding.inputMean?.[i] ?? 0, true);
      v.setFloat32(48 + i * 4, binding.inputStd?.[i] ?? 1, true);
    }
    for (let i = 0; i < GOSS_SAFETY_AUDIO_MAX_MAPPED; i += 1) {
      const entry = binding.entries[i];
      v.setUint32(60 + i * 8, entry?.index ?? 0, true);
      v.setUint32(64 + i * 8, entry?.category ?? 0, true);
    }
    const status = this.mod.ccall(
      "goss_session_safety_attach_activity",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, modelPtr, model.length, bindPtr],
    ) as number;
    this.freeScratch(modelPtr, Math.max(model.length, 1));
    this.freeScratch(bindPtr, GOSS_SAFETY_ACTIVITY_MODEL_BYTES);
    return status === 0;
  }

  /// How much of the clip the net has seen. A clip classifier says nothing
  /// until its window fills, so this is what tells a caller to wait.
  safetyClipFilled(): { frames: number; wanted: number } | null {
    const ptr = this.allocScratch(8);
    const status = this.mod.ccall("goss_session_safety_clip_filled", "number", ["number", "number", "number"], [this.handle, ptr, ptr + 4]) as number;
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, 8);
    const out = status === 0 ? { frames: v.getUint32(0, true), wanted: v.getUint32(4, true) } : null;
    this.freeScratch(ptr, 8);
    return out;
  }

  /// Attaches a sound-event net and declares which of its outputs mean which
  /// categories. A net publishes hundreds of classes and a caller wants a
  /// handful scattered across them, which is what a mapping names.
  attachSafetyAudio(model: Uint8Array, binding: GossSafetyAudioModel): boolean {
    const modelPtr = this.allocScratch(Math.max(model.length, 1));
    const bindPtr = this.allocScratch(GOSS_SAFETY_AUDIO_MODEL_BYTES);
    this.mod.HEAPU8.set(model, modelPtr);
    const v = new DataView(this.mod.HEAPU8.buffer, bindPtr, GOSS_SAFETY_AUDIO_MODEL_BYTES);
    v.setUint32(0, binding.threads ?? 1, true);
    v.setUint32(4, binding.tensor ?? 0, true);
    v.setUint32(8, binding.mapped, true);
    v.setUint32(12, binding.map ?? 0, true);
    v.setUint32(16, binding.calibration ?? GOSS_SAFETY_RAW, true);
    v.setUint32(20, 0, true);
    for (let i = 0; i < GOSS_SAFETY_AUDIO_MAX_MAPPED; i += 1) {
      const entry = binding.entries[i];
      v.setUint32(24 + i * 8, entry?.index ?? 0, true);
      v.setUint32(28 + i * 8, entry?.category ?? 0, true);
    }
    const status = this.mod.ccall(
      "goss_session_safety_attach_audio",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, modelPtr, model.length, bindPtr],
    ) as number;
    this.freeScratch(modelPtr, Math.max(model.length, 1));
    this.freeScratch(bindPtr, GOSS_SAFETY_AUDIO_MODEL_BYTES);
    return status === 0;
  }

  /// Feeds one window of mono audio to that net. Sound arrives on its own
  /// clock, so a window is submitted rather than taken from the camera.
  submitSafetyAudio(samples: Float32Array, timestampUs = 0): boolean {
    const bytes = Math.max(samples.length * 4, 4);
    const ptr = this.allocScratch(bytes);
    new Float32Array(this.mod.HEAPU8.buffer, ptr, samples.length).set(samples);
    const status = this.mod.ccall(
      "goss_session_safety_submit_audio",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, ptr, samples.length, timestampUs],
    ) as number;
    this.freeScratch(ptr, bytes);
    return status === 0;
  }

  /// Attaches the prompted rail: an image tower and the embedded sentence
  /// table its answers are compared against. A table for a different prompt
  /// set is refused rather than scored against the wrong sentences.
  attachSafetyPrompts(model: Uint8Array, table: Uint8Array, binding: GossSafetyModel): boolean {
    const modelPtr = this.allocScratch(Math.max(model.length, 1));
    const tablePtr = this.allocScratch(Math.max(table.length, 1));
    const bindPtr = this.allocScratch(GOSS_SAFETY_MODEL_BYTES);
    this.mod.HEAPU8.set(model, modelPtr);
    this.mod.HEAPU8.set(table, tablePtr);
    this.writeSafetyModel(bindPtr, binding);
    const status = this.mod.ccall(
      "goss_session_safety_attach_prompts",
      "number",
      ["number", "number", "number", "number", "number", "number"],
      [this.handle, modelPtr, model.length, tablePtr, table.length, bindPtr],
    ) as number;
    this.freeScratch(modelPtr, Math.max(model.length, 1));
    this.freeScratch(tablePtr, Math.max(table.length, 1));
    this.freeScratch(bindPtr, GOSS_SAFETY_MODEL_BYTES);
    return status === 0;
  }

  /// Which categories this build answers by prompt rather than by a trained
  /// net, so a caller can treat those readings accordingly.
  safetyPromptedCategories(): string[] {
    const count = this.mod.ccall("goss_safety_prompted_count", "number", [], []) as number;
    const namePtr = this.allocScratch(64);
    const lenPtr = this.allocScratch(8);
    const out: string[] = [];
    for (let i = 0; i < count; i += 1) {
      const status = this.mod.ccall(
        "goss_safety_prompted_at",
        "number",
        ["number", "number", "number", "number"],
        [i, namePtr, 64, lenPtr],
      ) as number;
      if (status !== 0) continue;
      const wrote = Number(new DataView(this.mod.HEAPU8.buffer, lenPtr, 8).getBigUint64(0, true));
      out.push(new TextDecoder().decode(this.mod.HEAPU8.subarray(namePtr, namePtr + wrote)));
    }
    this.freeScratch(namePtr, 64);
    this.freeScratch(lenPtr, 8);
    return out;
  }

  /// The whole SHA-256 of the classifier the run is using; null without one.
  safetyModelDigest(): Uint8Array | null {
    const ptr = this.allocScratch(32);
    const status = this.mod.ccall("goss_session_safety_model_digest", "number", ["number", "number"], [this.handle, ptr]) as number;
    const out = status === 0 ? new Uint8Array(this.mod.HEAPU8.subarray(ptr, ptr + 32)) : null;
    this.freeScratch(ptr, 32);
    return out;
  }

  /// How many references one run may hold.
  safetyMaxReferences(): number {
    return this.mod.ccall("goss_safety_max_references", "number", [], []) as number;
  }

  /// The normalised form of a text, so a caller feeding its own classifier
  /// reads the same sentence the engine would.
  normaliseText(text: string): string | null {
    const bytes = new TextEncoder().encode(text);
    if (bytes.length === 0) return null;
    const ptr = this.allocScratch(bytes.length);
    const outPtr = this.allocScratch(bytes.length);
    const lenPtr = this.allocScratch(8);
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_safety_normalise_text",
      "number",
      ["number", "number", "number", "number", "number"],
      [ptr, bytes.length, outPtr, bytes.length, lenPtr],
    ) as number;
    let out: string | null = null;
    if (status === 0) {
      const wrote = Number(new DataView(this.mod.HEAPU8.buffer, lenPtr, 8).getBigUint64(0, true));
      out = new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + wrote));
    }
    this.freeScratch(ptr, bytes.length);
    this.freeScratch(outPtr, bytes.length);
    this.freeScratch(lenPtr, 8);
    return out;
  }

  /// The confidence to act on for a chain of two guesses, so a caller reads
  /// the product rather than multiplying it itself and perhaps not.
  compoundConfidence(heard: number, translation: number): number {
    const ptr = this.allocScratch(4);
    const status = this.mod.ccall("goss_safety_compound_confidence", "number", ["number", "number", "number"], [heard, translation, ptr]) as number;
    const out = status === 0 ? new DataView(this.mod.HEAPU8.buffer, ptr, 4).getFloat32(0, true) : 0;
    this.freeScratch(ptr, 4);
    return out;
  }

  /// A similarity hash of a text, for matching a copy against references the
  /// caller holds. Null for a text with almost no words in it. It finds a copy
  /// and a lightly edited copy, never a paraphrase.
  hashText(text: string): bigint | null {
    const bytes = new TextEncoder().encode(text);
    const ptr = this.allocScratch(Math.max(bytes.length, 1));
    const outPtr = this.allocScratch(8);
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall("goss_safety_hash_text", "number", ["number", "number", "number"], [ptr, bytes.length, outPtr]) as number;
    const out = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 8).getBigUint64(0, true) : null;
    this.freeScratch(ptr, Math.max(bytes.length, 1));
    this.freeScratch(outPtr, 8);
    return out;
  }

  /// A hash of one window of mono audio, by the shape of its spectrum rather
  /// than its volume. One window is not a match: enrol a track as a run of
  /// these. Null for silence.
  hashAudio(samples: Float32Array): bigint | null {
    const bytes = samples.length * 4;
    const ptr = this.allocScratch(Math.max(bytes, 4));
    const outPtr = this.allocScratch(8);
    new Float32Array(this.mod.HEAPU8.buffer, ptr, samples.length).set(samples);
    const status = this.mod.ccall("goss_safety_hash_audio", "number", ["number", "number", "number"], [ptr, samples.length, outPtr]) as number;
    const out = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 8).getBigUint64(0, true) : null;
    this.freeScratch(ptr, Math.max(bytes, 4));
    this.freeScratch(outPtr, 8);
    return out;
  }

  /// How many samples one audio hash needs.
  safetyAudioWindow(): number {
    return this.mod.ccall("goss_safety_audio_window", "number", [], []) as number;
  }

  /// The perceptual hash of one picture's luma plane, the same function the
  /// engine matches with. Null for a picture with too little structure to tell
  /// from any other blank one.
  /** Bytes a stored site reference takes, read from the engine. */
  siteReferenceBytes(): number {
    return this.mod.ccall("goss_site_reference_bytes", "number", [], []) as number;
  }

  private writeSitePlace(place: GossSitePlace): number {
    const ptr = this.allocScratch(GOSS_SITE_PLACE_BYTES);
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_SITE_PLACE_BYTES);
    v.setFloat64(0, place.lat, true);
    v.setFloat64(8, place.lon, true);
    v.setFloat32(16, place.radiusM, true);
    v.setFloat32(20, place.bearingDeg, true);
    v.setFloat32(24, place.bearingToleranceDeg, true);
    v.setUint32(28, 0, true);
    return ptr;
  }

  /**
   * Stores this frame as the reference for a place, as bytes the host keeps so
   * a comparison spans sessions and devices. Null for a frame with too little
   * structure to hash.
   */
  captureSite(place: GossSitePlace, luma: Uint8Array, width: number, height: number, stride: number, capturedUs: bigint): Uint8Array | null {
    const capacity = this.siteReferenceBytes();
    const placePtr = this.writeSitePlace(place);
    const lumaPtr = this.allocScratch(luma.length);
    const outPtr = this.allocScratch(capacity);
    const wrotePtr = this.allocScratch(4);
    this.mod.HEAPU8.set(luma, lumaPtr);
    const status = this.mod.ccall(
      "goss_site_capture",
      "number",
      ["number", "number", "number", "number", "number", "bigint", "number", "number", "number"],
      [placePtr, lumaPtr, width, height, stride, capturedUs, outPtr, capacity, wrotePtr],
    ) as number;
    const wrote = new DataView(this.mod.HEAPU8.buffer, wrotePtr, 4).getUint32(0, true);
    const out = status === 0 ? this.mod.HEAPU8.slice(outPtr, outPtr + wrote) : null;
    this.freeScratch(placePtr, GOSS_SITE_PLACE_BYTES);
    this.freeScratch(lumaPtr, luma.length);
    this.freeScratch(outPtr, capacity);
    this.freeScratch(wrotePtr, 4);
    return out;
  }

  /**
   * Reads this frame against a stored site reference. Null when the bytes are
   * not one this engine wrote; a frame refused for its place, bearing or view
   * comes back with comparable 0 and a reason.
   */
  compareSite(reference: Uint8Array, place: GossSitePlace, luma: Uint8Array, width: number, height: number, stride: number, nowUs: bigint): GossSiteChange | null {
    const refPtr = this.allocScratch(reference.length);
    const placePtr = this.writeSitePlace(place);
    const lumaPtr = this.allocScratch(luma.length);
    const outPtr = this.allocScratch(GOSS_SITE_CHANGE_BYTES);
    this.mod.HEAPU8.set(reference, refPtr);
    this.mod.HEAPU8.set(luma, lumaPtr);
    const status = this.mod.ccall(
      "goss_site_compare",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "bigint", "number"],
      [refPtr, reference.length, placePtr, lumaPtr, width, height, stride, nowUs, outPtr],
    ) as number;
    let out: GossSiteChange | null = null;
    if (status === 0) {
      const v = new DataView(this.mod.HEAPU8.buffer, outPtr, GOSS_SITE_CHANGE_BYTES);
      out = {
        elapsedUs: v.getBigInt64(0, true),
        amount: v.getFloat32(8, true),
        worstAmount: v.getFloat32(12, true),
        resemblance: v.getFloat32(16, true),
        changedTiles: v.getUint32(20, true),
        comparable: v.getUint32(24, true),
        refusal: v.getUint32(28, true),
        worstX: v.getFloat32(32, true),
        worstY: v.getFloat32(36, true),
        worstW: v.getFloat32(40, true),
        worstH: v.getFloat32(44, true),
      };
    }
    this.freeScratch(refPtr, reference.length);
    this.freeScratch(placePtr, GOSS_SITE_PLACE_BYTES);
    this.freeScratch(lumaPtr, luma.length);
    this.freeScratch(outPtr, GOSS_SITE_CHANGE_BYTES);
    return out;
  }

  hashPicture(luma: Uint8Array, width: number, height: number, stride: number): bigint | null {
    const ptr = this.allocScratch(luma.length);
    const outPtr = this.allocScratch(8);
    this.mod.HEAPU8.set(luma, ptr);
    const status = this.mod.ccall(
      "goss_safety_hash_picture",
      "number",
      ["number", "number", "number", "number", "number"],
      [ptr, width, height, stride, outPtr],
    ) as number;
    const out = status === 0 ? new DataView(this.mod.HEAPU8.buffer, outPtr, 8).getBigUint64(0, true) : null;
    this.freeScratch(ptr, luma.length);
    this.freeScratch(outPtr, 8);
    return out;
  }

  /// Replaces the run's whole reference set and the similarity a resemblance
  /// must reach. An empty set turns matching off. A hit says two pictures look
  /// alike and how closely, never that one is a copy of the other.
  safetyReferences(references: GossSafetyReference[], threshold = 0.9): boolean {
    const bytes = GOSS_SAFETY_REFERENCE_BYTES * Math.max(references.length, 1);
    const ptr = this.allocScratch(bytes);
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, bytes);
    references.forEach((r, i) => {
      const at = i * GOSS_SAFETY_REFERENCE_BYTES;
      v.setBigUint64(at, r.hash, true);
      v.setUint32(at + 8, r.id, true);
      v.setUint32(at + 12, 0, true);
    });
    const status = this.mod.ccall(
      "goss_session_safety_references",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, ptr, references.length, threshold],
    ) as number;
    this.freeScratch(ptr, bytes);
    return status === 0;
  }

  /// Declares what a transcript must clear before anything is read from it:
  /// the recogniser's confidence, and the languages this deployment has
  /// measured itself against. An empty list takes any tag, which is honest and
  /// is not the same as having measured one.
  requireTranscript(floor = 0.9, languages: string[] = []): boolean {
    if (languages.length === 0) {
      return (this.mod.ccall("goss_session_safety_require_transcript", "number", ["number", "number", "number", "number"], [this.handle, floor, 0, 0]) as number) === 0;
    }
    const bytes = new TextEncoder().encode(languages.join(","));
    const ptr = this.allocScratch(bytes.length);
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_session_safety_require_transcript",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, floor, ptr, bytes.length],
    ) as number;
    this.freeScratch(ptr, bytes.length);
    return status === 0;
  }

  /// Feeds what a recogniser heard. Below the floor nothing is read at all,
  /// because acting on a misheard sentence is worse than not hearing it, and
  /// what is read carries the recogniser's confidence in its score. False when
  /// the floor turned the transcript away.
  submitTranscript(said: string, confidence: number, language = "", timestampUs = 0): boolean {
    const body = new TextEncoder().encode(said);
    const tag = new TextEncoder().encode(language);
    const bodyPtr = this.allocScratch(Math.max(body.length, 1));
    const tagPtr = this.allocScratch(Math.max(tag.length, 1));
    this.mod.HEAPU8.set(body, bodyPtr);
    this.mod.HEAPU8.set(tag, tagPtr);
    const status = this.mod.ccall(
      "goss_session_safety_submit_transcript",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.handle, bodyPtr, body.length, confidence, tagPtr, tag.length, timestampUs],
    ) as number;
    this.freeScratch(bodyPtr, Math.max(body.length, 1));
    this.freeScratch(tagPtr, Math.max(tag.length, 1));
    return status === 0;
  }

  /// Feeds a translated transcript. The recogniser's guess and the
  /// translator's compound, so the confidence acted on is their product and a
  /// floor of nine tenths turns away a chain of two nine-tenths steps.
  submitTranslation(translated: string, heardConfidence: number, translationConfidence: number, into = "", timestampUs = 0): boolean {
    const body = new TextEncoder().encode(translated);
    const tag = new TextEncoder().encode(into);
    const bodyPtr = this.allocScratch(Math.max(body.length, 1));
    const tagPtr = this.allocScratch(Math.max(tag.length, 1));
    this.mod.HEAPU8.set(body, bodyPtr);
    this.mod.HEAPU8.set(tag, tagPtr);
    const status = this.mod.ccall(
      "goss_session_safety_submit_translation",
      "number",
      ["number", "number", "number", "number", "number", "number", "number", "number"],
      [this.handle, bodyPtr, body.length, heardConfidence, translationConfidence, tagPtr, tag.length, timestampUs],
    ) as number;
    this.freeScratch(bodyPtr, Math.max(body.length, 1));
    this.freeScratch(tagPtr, Math.max(tag.length, 1));
    return status === 0;
  }

  /// Reads text with no camera and feeds the run what a pattern can honestly
  /// say about it, every reading raw because a match is not a probability.
  submitText(text: string, timestampUs = 0): boolean {
    const bytes = new TextEncoder().encode(text);
    const ptr = this.allocScratch(Math.max(bytes.length, 1));
    this.mod.HEAPU8.set(bytes, ptr);
    const status = this.mod.ccall(
      "goss_session_safety_submit_text",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, ptr, bytes.length, timestampUs],
    ) as number;
    this.freeScratch(ptr, Math.max(bytes.length, 1));
    return status === 0;
  }

  /// Ends the run and frees what it held.
  endSafety(): void {
    this.mod.ccall("goss_session_safety_end", "number", ["number"], [this.handle]);
  }

  /// How many recommended classifiers this build knows.
  safetyRecommendedCount(): number {
    return this.mod.ccall("goss_safety_recommended_count", "number", [], []) as number;
  }

  /// The binding for one of the classifiers this engine recommends. The
  /// weights stay the caller's to fetch and licence.
  safetyRecommendedBinding(kind: number): GossSafetyModel | null {
    const ptr = this.allocScratch(GOSS_SAFETY_MODEL_BYTES);
    const status = this.mod.ccall("goss_safety_recommended_binding", "number", ["number", "number"], [kind, ptr]) as number;
    const out = status === 0 ? this.readSafetyModel(ptr) : null;
    this.freeScratch(ptr, GOSS_SAFETY_MODEL_BYTES);
    return out;
  }

  /// The binding for the explicit-imagery classifier this engine recommends.
  /// The weights are the caller's to fetch and licence; this is the
  /// preparation and the mapping they need.
  safetyExplicitBinding(): GossSafetyModel | null {
    const ptr = this.allocScratch(GOSS_SAFETY_MODEL_BYTES);
    const status = this.mod.ccall("goss_safety_explicit_binding", "number", ["number"], [ptr]) as number;
    const out = status === 0 ? this.readSafetyModel(ptr) : null;
    this.freeScratch(ptr, GOSS_SAFETY_MODEL_BYTES);
    return out;
  }

  /// One binding written into wasm memory, shared by every op that takes one
  /// so a field offset lives in one place.
  private writeSafetyModel(ptr: number, binding: GossSafetyModel): void {
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_SAFETY_MODEL_BYTES);
    v.setUint32(0, binding.inputSize ?? 224, true);
    v.setUint32(4, binding.inputRange ?? 0, true);
    for (let i = 0; i < 3; i += 1) {
      v.setFloat32(8 + i * 4, binding.inputMean?.[i] ?? 0, true);
      v.setFloat32(20 + i * 4, binding.inputStd?.[i] ?? 1, true);
    }
    v.setUint32(32, binding.bgr ? 1 : 0, true);
    v.setUint32(36, binding.threads ?? 1, true);
    v.setUint32(40, binding.tensor ?? 0, true);
    v.setUint32(44, binding.index ?? 0, true);
    v.setUint32(48, binding.outputs, true);
    v.setUint32(52, binding.map ?? GOSS_SAFETY_MAP_DIRECT, true);
    v.setUint32(56, binding.calibration ?? GOSS_SAFETY_RAW, true);
    v.setUint32(60, binding.inferEvery ?? 3, true);
    v.setFloat32(64, binding.crop ?? 1, true);
    for (let i = 0; i < GOSS_SAFETY_MAX_OUTPUTS; i += 1) {
      v.setUint32(68 + i * 4, binding.category[i] ?? 0, true);
    }
  }

  /// One binding read out of wasm memory, shared by every op that hands one
  /// out so a field offset lives in one place.
  private readSafetyModel(ptr: number): GossSafetyModel {
    const v = new DataView(this.mod.HEAPU8.buffer, ptr, GOSS_SAFETY_MODEL_BYTES);
    const category: number[] = [];
    for (let i = 0; i < GOSS_SAFETY_MAX_OUTPUTS; i += 1) category.push(v.getUint32(68 + i * 4, true));
    return {
      inputSize: v.getUint32(0, true),
      inputRange: v.getUint32(4, true),
      inputMean: [v.getFloat32(8, true), v.getFloat32(12, true), v.getFloat32(16, true)],
      inputStd: [v.getFloat32(20, true), v.getFloat32(24, true), v.getFloat32(28, true)],
      bgr: v.getUint32(32, true) !== 0,
      threads: v.getUint32(36, true),
      tensor: v.getUint32(40, true),
      index: v.getUint32(44, true),
      outputs: v.getUint32(48, true),
      map: v.getUint32(52, true),
      calibration: v.getUint32(56, true),
      inferEvery: v.getUint32(60, true),
      crop: v.getFloat32(64, true),
      category,
    };
  }


  /// The measurement behind a calibrated claim, or null where nothing has been
  /// measured, which is every category today. A reading without a row stays
  /// raw, and a binding claiming otherwise is refused.
  safetyCalibrated(category: number, language = ""): { recall: number; falsePositive: number } | null {
    const tag = new TextEncoder().encode(language);
    const tagPtr = this.allocScratch(Math.max(tag.length, 1));
    const outPtr = this.allocScratch(8);
    this.mod.HEAPU8.set(tag, tagPtr);
    const status = this.mod.ccall(
      "goss_safety_calibrated",
      "number",
      ["number", "number", "number", "number", "number"],
      [category, tagPtr, tag.length, outPtr, outPtr + 4],
    ) as number;
    const v = new DataView(this.mod.HEAPU8.buffer, outPtr, 8);
    const out = status === 0 ? { recall: v.getFloat32(0, true), falsePositive: v.getFloat32(4, true) } : null;
    this.freeScratch(tagPtr, Math.max(tag.length, 1));
    this.freeScratch(outPtr, 8);
    return out;
  }

  /// The categories this build can report, walked rather than hard-coded.
  safetyCategories(): GossSafetyCategory[] {
    const count = this.mod.ccall("goss_safety_category_count", "number", [], []) as number;
    const out: GossSafetyCategory[] = [];
    const idPtr = this.allocScratch(12);
    const namePtr = this.allocScratch(64);
    const lenPtr = this.allocScratch(4);
    for (let i = 0; i < count; i += 1) {
      const status = this.mod.ccall(
        "goss_safety_category_at",
        "number",
        ["number", "number", "number", "number", "number", "number", "number"],
        [i, idPtr, idPtr + 4, idPtr + 8, namePtr, 64, lenPtr],
      ) as number;
      if (status !== 0) continue;
      const head = new DataView(this.mod.HEAPU8.buffer, idPtr, 12);
      const len = new DataView(this.mod.HEAPU8.buffer, lenPtr, 4).getUint32(0, true);
      out.push({
        id: head.getUint32(0, true),
        modality: head.getUint32(4, true),
        sense: head.getUint32(8, true),
        name: new TextDecoder().decode(this.mod.HEAPU8.subarray(namePtr, namePtr + len)),
      });
    }
    this.freeScratch(idPtr, 12);
    this.freeScratch(namePtr, 64);
    this.freeScratch(lenPtr, 4);
    return out;
  }

  /// The taxonomy version a record declares.
  safetyTaxonomyVersion(): number {
    return this.mod.ccall("goss_safety_taxonomy_version", "number", [], []) as number;
  }

  /// The whole SHA-256 of the model a run is using, so a record of a decision
  /// names what produced it; null until one is attached.
  assuranceModelDigest(kind: number): Uint8Array | null {
    const ptr = this.allocScratch(32);
    const status = this.mod.ccall("goss_session_assurance_model_digest", "number", ["number", "number", "number"], [this.handle, kind, ptr]) as number;
    const out = status === 0 ? this.mod.HEAPU8.slice(ptr, ptr + 32) : null;
    this.freeScratch(ptr, 32);
    return out;
  }

  /// The binding for the passive liveness model the engine pins.
  livenessModelBinding(): GossAssuranceModel | null {
    const ptr = this.allocScratch(GOSS_ASSURANCE_MODEL_BYTES);
    const status = this.mod.ccall("goss_assurance_liveness_binding", "number", ["number"], [ptr]) as number;
    const out = status === 0 ? this.readAssuranceModel(ptr) : null;
    this.freeScratch(ptr, GOSS_ASSURANCE_MODEL_BYTES);
    return out;
  }

  enableFaceTracking(task: Uint8Array, threads: number): void {
    this.enableTracker("goss_session_enable_face_tracking", task, threads);
  }

  /// Tears the in-engine face tracker down.
  disableFaceTracking(): void {
    this.mod.ccall("goss_session_disable_face_tracking", null, ["number"], [this.handle]);
  }

  /// Enables the in-engine hand tracker from a hand-landmarker .task.
  enableHandTracking(task: Uint8Array, threads: number): void {
    this.enableTracker("goss_session_enable_hand_tracking", task, threads);
  }

  /// Tears the in-engine hand tracker down.
  disableHandTracking(): void {
    this.mod.ccall("goss_session_disable_hand_tracking", null, ["number"], [this.handle]);
  }

  /// Enables the in-engine pose tracker from a pose-landmarker .task.
  enablePoseTracking(task: Uint8Array, threads: number): void {
    this.enableTracker("goss_session_enable_pose_tracking", task, threads);
  }

  /// Tears the in-engine pose tracker down.
  disablePoseTracking(): void {
    this.mod.ccall("goss_session_disable_pose_tracking", null, ["number"], [this.handle]);
  }

  /// Enables the in-engine pet tracker from the two raw models fetch-models
  /// installs: the object detector that finds a cat or dog and the animal
  /// keypoint model that reads its crop.
  enablePetTracking(detector: Uint8Array, landmarks: Uint8Array, threads: number): void {
    const dptr = detector.length > 0 ? (this.mod.ccall("goss_alloc", "number", ["number"], [detector.length]) as number) : 0;
    if (dptr) this.mod.HEAPU8.set(detector, dptr);
    const lptr = landmarks.length > 0 ? (this.mod.ccall("goss_alloc", "number", ["number"], [landmarks.length]) as number) : 0;
    if (lptr) this.mod.HEAPU8.set(landmarks, lptr);
    this.mod.ccall("goss_session_enable_pet_tracking", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, dptr, detector.length, lptr, landmarks.length, threads]);
    if (dptr) this.mod.ccall("goss_free", null, ["number", "number"], [dptr, detector.length]);
    if (lptr) this.mod.ccall("goss_free", null, ["number", "number"], [lptr, landmarks.length]);
  }

  /// Tears the in-engine pet tracker down.
  disablePetTracking(): void {
    this.mod.ccall("goss_session_disable_pet_tracking", null, ["number"], [this.handle]);
  }

  /// The upscaler for frames smaller than the output surface: 0 bilinear (the
  /// default) or 1 sharp, a Catmull-Rom resample with a contrast-adaptive
  /// sharpen of `sharpness` (0..1) as the chain's last stage.
  setUpscaler(mode: number, sharpness: number): void {
    this.mod.ccall("goss_session_set_upscaler", "number", ["number", "number", "number"], [this.handle, mode, sharpness]);
  }

  /// Enables the in-engine object tracker from the raw object detector
  /// fetch-models installs; the objects in frame publish with persistent ids.
  enableObjectTracking(detector: Uint8Array, threads: number): void {
    this.enableTracker("goss_session_enable_object_tracking", detector, threads);
  }

  /// Tears the in-engine object tracker down.
  disableObjectTracking(): void {
    this.mod.ccall("goss_session_disable_object_tracking", null, ["number"], [this.handle]);
  }

  /// Enables the in-engine clothing segmenter from the raw model fetch-models
  /// installs; the upper_body, lower_body and dress mask channels fill for any
  /// lens that keys them.
  enableClothingSegmentation(model: Uint8Array, threads: number): void {
    this.enableTracker("goss_session_enable_clothing_segmentation", model, threads);
  }

  /// Tears the in-engine clothing segmenter down.
  disableClothingSegmentation(): void {
    this.mod.ccall("goss_session_disable_clothing_segmentation", null, ["number"], [this.handle]);
  }

  /// Reads the in-engine object tracker's result, or null until it has published.
  objectResult(): { frameSerial: bigint; timestampUs: bigint; objects: GossObjectOut[] } | null {
    const ptr = this.scratch(OBJECT_RESULT_BYTES);
    if (this.mod.ccall("goss_session_object_result", "number", ["number", "number"], [this.handle, ptr]) !== 0) return null;
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, OBJECT_RESULT_BYTES);
    const count = Math.min(dv.getUint32(16, true), GOSS_OBJECT_MAX);
    const objects: GossObjectOut[] = [];
    for (let i = 0; i < count; i++) {
      const base = 24 + i * 32;
      const w = (ptr + base + 16) >> 2;
      objects.push({ id: dv.getUint32(base, true), classIndex: dv.getUint32(base + 4, true), score: dv.getFloat32(base + 8, true), box: this.mod.HEAPF32.slice(w, w + 4) });
    }
    return { frameSerial: dv.getBigUint64(0, true), timestampUs: dv.getBigInt64(8, true), objects };
  }

  /// The detector's label for an object class index.
  objectClassName(classIndex: number): string {
    return this.mod.ccall("goss_object_class_name", "string", ["number"], [classIndex]);
  }

  /// Attaches the pet face stage to the running pet tracker from the two raw
  /// face landmark models fetch-models installs (dog, then cat).
  enablePetFace(dog: Uint8Array, cat: Uint8Array, threads: number): void {
    const dptr = dog.length > 0 ? (this.mod.ccall("goss_alloc", "number", ["number"], [dog.length]) as number) : 0;
    if (dptr) this.mod.HEAPU8.set(dog, dptr);
    const cptr = cat.length > 0 ? (this.mod.ccall("goss_alloc", "number", ["number"], [cat.length]) as number) : 0;
    if (cptr) this.mod.HEAPU8.set(cat, cptr);
    this.mod.ccall("goss_session_enable_pet_face", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, dptr, dog.length, cptr, cat.length, threads]);
    if (dptr) this.mod.ccall("goss_free", null, ["number", "number"], [dptr, dog.length]);
    if (cptr) this.mod.ccall("goss_free", null, ["number", "number"], [cptr, cat.length]);
  }

  /// Detaches the pet face stage.
  disablePetFace(): void {
    this.mod.ccall("goss_session_disable_pet_face", null, ["number"], [this.handle]);
  }

  /// Reads the pet face stage's result, or null until it has published.
  petFaceResult(): GossPetFaceOut | null {
    const ptr = this.scratch(PET_FACE_RESULT_BYTES);
    if (this.mod.ccall("goss_session_pet_face_result", "number", ["number", "number"], [this.handle, ptr]) !== 0) return null;
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, PET_FACE_RESULT_BYTES);
    const boxStart = (ptr + 32) >> 2;
    const ptStart = (ptr + 48) >> 2;
    return {
      frameSerial: dv.getBigUint64(0, true),
      timestampUs: dv.getBigInt64(8, true),
      kind: dv.getUint32(16, true),
      pointCount: dv.getUint32(20, true),
      presence: dv.getFloat32(24, true),
      expression: dv.getFloat32(28, true),
      box: this.mod.HEAPF32.slice(boxStart, boxStart + 4),
      points: this.mod.HEAPF32.slice(ptStart, ptStart + GOSS_PET_FACE_MAX_POINTS * 2),
    };
  }

  /// Reads the in-engine pet tracker's result, or null until it has published.
  petResult(): GossPetOut | null {
    const ptr = this.scratch(PET_RESULT_BYTES);
    if (this.mod.ccall("goss_session_pet_result", "number", ["number", "number"], [this.handle, ptr]) !== 0) return null;
    const dv = new DataView(this.mod.HEAPU8.buffer, ptr, PET_RESULT_BYTES);
    const boxStart = (ptr + 32) >> 2;
    const lmStart = (ptr + 48) >> 2;
    const presStart = lmStart + GOSS_PET_LANDMARK_COUNT * 3;
    return {
      frameSerial: dv.getBigUint64(0, true),
      timestampUs: dv.getBigInt64(8, true),
      presence: dv.getFloat32(16, true),
      landmarkCount: dv.getUint32(20, true),
      kind: dv.getUint32(24, true),
      box: this.mod.HEAPF32.slice(boxStart, boxStart + 4),
      landmarks: this.mod.HEAPF32.slice(lmStart, presStart),
      presences: this.mod.HEAPF32.slice(presStart, presStart + GOSS_PET_LANDMARK_COUNT),
    };
  }

  /// The tracked pet's named point (x, y in frame pixels, z zero), or null
  /// with no tracked pet.
  petJoint(joint: GossPetJoint): [number, number, number] | null {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const status = this.mod.ccall("goss_session_pet_joint", "number", ["number", "number", "number"], [this.handle, joint, ptr]) as number;
    if (status !== 0) {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 12]);
      return null;
    }
    const w = ptr >> 2;
    const out: [number, number, number] = [this.mod.HEAPF32[w], this.mod.HEAPF32[w + 1], this.mod.HEAPF32[w + 2]];
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 12]);
    return out;
  }

  /// Turns the in-engine beauty pass on. resourcePath points at the gpupixel
  /// resource directory the native build ships; on web it is unused, so an
  /// empty string is fine. A build without the beauty stack leaves it off.
  enableBeauty(resourcePath = ""): void {
    const bytes = new TextEncoder().encode(resourcePath);
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length + 1]) as number;
    this.mod.HEAPU8.set(bytes, ptr);
    this.mod.HEAPU8[ptr + bytes.length] = 0;
    this.mod.ccall("goss_session_enable_beauty", "number", ["number", "number"], [this.handle, ptr]);
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length + 1]);
  }

  /// Turns the in-engine beauty pass off.
  disableBeauty(): void {
    this.mod.ccall("goss_session_disable_beauty", null, ["number"], [this.handle]);
  }

  /// Beautifies one RGBA frame on the CPU and returns a new RGBA buffer the same
  /// size; the smoothing follows the beauty parameters set on the session. A
  /// build without the beauty stack returns the input unchanged.
  beautifyFrame(rgba: Uint8Array | Uint8ClampedArray, width: number, height: number): Uint8Array {
    const inPtr = this.mod.ccall("goss_alloc", "number", ["number"], [rgba.length]) as number;
    const outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [rgba.length]) as number;
    this.mod.HEAPU8.set(rgba, inPtr);
    this.mod.ccall("goss_session_beautify_frame", "number", ["number", "number", "number", "number", "number"], [this.handle, inPtr, width, height, outPtr]);
    const out = this.mod.HEAPU8.slice(outPtr, outPtr + rgba.length);
    this.mod.ccall("goss_free", null, ["number", "number"], [inPtr, rgba.length]);
    this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, rgba.length]);
    return out;
  }

  /// Feeds a segmentation mask (GOSS_SEGMENTATION_MASK_SIDE squared floats,
  /// from a GossSegmenter) into the session as the subject texture the blend
  /// and mask channels sample. Null clears it (no subject this frame).
  setSegmentationMask(mask: Float32Array | null): void {
    const count = GOSS_SEGMENTATION_MASK_SIDE * GOSS_SEGMENTATION_MASK_SIDE;
    if (!mask || mask.length < count) {
      this.mod.ccall("goss_session_set_segmentation_mask", "number", ["number", "number", "number"], [this.handle, 0, 0]);
      return;
    }
    this.mod.HEAPF32.set(mask.subarray(0, count), this.segmentationMaskPtr >> 2);
    this.mod.ccall(
      "goss_session_set_segmentation_mask",
      "number",
      ["number", "number", "number"],
      [this.handle, this.segmentationMaskPtr, count],
    );
  }

  /// The class channels the active lens samples, as a bitmask over
  /// GOSS_SEGMENTATION_CHANNELS. Upload exactly these with setSegmentationClassMask
  /// each frame; zero means only the subject mask is wanted.
  segmentationChannels(): number {
    return this.mod.ccall("goss_session_segmentation_channels", "number", ["number"], [this.handle]);
  }

  /// Feeds one class channel's mask (from a GossSegmenter's classMask) as the
  /// texture that channel's passes sample. channel indexes
  /// GOSS_SEGMENTATION_CHANNELS; channel 0 (person) goes through
  /// setSegmentationMask, which clears the classes, so upload these after.
  setSegmentationClassMask(channel: number, mask: Float32Array | null): void {
    const count = GOSS_SEGMENTATION_MASK_SIDE * GOSS_SEGMENTATION_MASK_SIDE;
    if (!mask || mask.length < count) {
      this.mod.ccall("goss_session_set_segmentation_class_mask", "number", ["number", "number", "number", "number"], [this.handle, channel, 0, 0]);
      return;
    }
    this.mod.HEAPF32.set(mask.subarray(0, count), this.segmentationMaskPtr >> 2);
    this.mod.ccall(
      "goss_session_set_segmentation_class_mask",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, channel, this.segmentationMaskPtr, count],
    );
  }

  /// Uploads one of whiten's four lookup textures directly - slot 0
  /// gray, 1 origin, 2 skin, 3 custom. loadWhitenLuts is the sugar most
  /// callers want; this is the raw upload it calls internally.
  setBeautyLut(slot: number, rgba: Uint8ClampedArray | Uint8Array, width: number, height: number): void {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [rgba.length]);
    this.mod.HEAPU8.set(rgba, ptr);
    this.mod.ccall(
      "goss_session_set_beauty_lut",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, slot, ptr, width, height],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, rgba.length]);
  }

  /// Uploads lipstick's or blush's own source image directly.
  /// loadMakeupTextures is the sugar most callers want; this is the raw
  /// upload it calls internally.
  setBeautyMakeupTexture(effect: GossBeautyEffect, rgba: Uint8ClampedArray | Uint8Array, width: number, height: number): void {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [rgba.length]);
    this.mod.HEAPU8.set(rgba, ptr);
    this.mod.ccall(
      "goss_session_set_beauty_makeup_texture",
      "number",
      ["number", "number", "number", "number", "number"],
      [this.handle, effect, ptr, width, height],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, rgba.length]);
  }

  /// Fetches the four whiten lookup textures (gray/origin/skin/custom),
  /// relative to lutBaseUrl. Safe to call once after construction;
  /// setWhiten stays a no-op until this resolves.
  async loadWhitenLuts(lutBaseUrl: string | URL): Promise<void> {
    const names = ["lookup_gray", "lookup_origin", "lookup_skin", "lookup_light"];
    const images = await Promise.all(
      names.map((name) => fetch(new URL(`${name}.png`, lutBaseUrl)).then((r) => r.blob()).then(decodeImageRgba)),
    );
    images.forEach((image, slot) => {
      this.setBeautyLut(slot, image.data, image.width, image.height);
      this.whitenLutsLoaded += 1;
    });
  }

  /// Fetches mouth.png/blusher.png, relative to baseUrl. Safe to call
  /// once after construction; setLipstick/setBlush stay a no-op until
  /// this resolves.
  async loadMakeupTextures(baseUrl: string | URL): Promise<void> {
    const [mouth, blusher] = await Promise.all(
      ["mouth.png", "blusher.png"].map((name) => fetch(new URL(name, baseUrl)).then((r) => r.blob()).then(decodeImageRgba)),
    );
    for (const [effect, image] of [
      [GossBeautyEffect.Lipstick, mouth],
      [GossBeautyEffect.Blush, blusher],
    ] as const) {
      this.setBeautyMakeupTexture(effect, image.data, image.width, image.height);
    }
    this.lipstickTextureLoaded = true;
    this.blushTextureLoaded = true;
  }

  private ensureFramePixels(byteLength: number): void {
    if (this.framePixelsCapacity >= byteLength) return;
    if (this.framePixelsPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [this.framePixelsPtr, this.framePixelsCapacity]);
    this.framePixelsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [byteLength]);
    this.framePixelsCapacity = this.framePixelsPtr === 0 ? 0 : byteLength;
    if (this.framePixelsPtr === 0) throw new Error("wasm allocation failed");
  }

  /// rotationDegrees omitted means the setVideoFlip state decides (a
  /// flipped source is a 180-degree turn); timestampUs omitted means
  /// now.
  submitFrameRgbaCopy(rgba: Uint8ClampedArray | Uint8Array, stride: number, width: number, height: number, pixelFormat: GossPixelFormat = GossPixelFormat.Rgba8, rotationDegrees?: number, mirrored = false, timestampUs?: number): void {
    this.frameWidth = width;
    this.frameHeight = height;
    const byteLength = stride * height;
    this.ensureFramePixels(byteLength);
    this.mod.HEAPU8.set(rgba.subarray(0, byteLength), this.framePixelsPtr);

    const rotationQuarters = ((rotationDegrees ?? (this.videoFlipped ? 180 : 0)) / 90) & 3;
    const flags = (mirrored ? FRAME_FLAG_MIRROR : 0) | (rotationQuarters << FRAME_ROTATION_SHIFT);
    this.mod.setValue(this.frameDescPtr, width, "i32");
    this.mod.setValue(this.frameDescPtr + 4, height, "i32");
    this.mod.setValue(this.frameDescPtr + 8, pixelFormat, "i32");
    this.mod.setValue(this.frameDescPtr + 12, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 16, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 20, flags, "i32");
    const stampUs = timestampUs ?? Math.round(performance.now() * 1000);
    this.mod.setValue(this.frameDescPtr + 24, stampUs >>> 0, "i32");
    this.mod.setValue(this.frameDescPtr + 28, Math.floor(stampUs / 4294967296), "i32");

    this.mod.ccall(
      "goss_session_submit_frame_rgba_copy",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, this.frameDescPtr, this.framePixelsPtr, stride],
    );
  }

  /// Zero-copy: hands over one RGBA frame the page already uploaded to a
  /// texture adoptTexture named, as goss_session_submit_frame takes it. No
  /// readback, no wasm copy; the renderer wraps the texture in place. The
  /// status comes back so a caller can count a refused frame.
  submitFrameTexture(name: number, width: number, height: number, rotationDegrees?: number, mirrored = false, timestampUs?: number): number {
    this.frameWidth = width;
    this.frameHeight = height;
    const rotationQuarters = ((rotationDegrees ?? (this.videoFlipped ? 180 : 0)) / 90) & 3;
    const flags = (mirrored ? FRAME_FLAG_MIRROR : 0) | (rotationQuarters << FRAME_ROTATION_SHIFT);
    this.mod.setValue(this.frameDescPtr, width, "i32");
    this.mod.setValue(this.frameDescPtr + 4, height, "i32");
    this.mod.setValue(this.frameDescPtr + 8, GossPixelFormat.Rgba8, "i32");
    this.mod.setValue(this.frameDescPtr + 12, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 16, 0, "i32");
    this.mod.setValue(this.frameDescPtr + 20, flags, "i32");
    const stampUs = timestampUs ?? Math.round(performance.now() * 1000);
    this.mod.setValue(this.frameDescPtr + 24, stampUs >>> 0, "i32");
    this.mod.setValue(this.frameDescPtr + 28, Math.floor(stampUs / 4294967296), "i32");
    if (this.framePlanesPtr === 0) this.framePlanesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [32]);
    this.mod.setValue(this.framePlanesPtr, 1, "i32");
    this.mod.setValue(this.framePlanesPtr + 4, 0, "i32");
    this.mod.setValue(this.framePlanesPtr + 8, name, "i32");
    this.mod.setValue(this.framePlanesPtr + 12, 0, "i32");
    return this.mod.ccall("goss_session_submit_frame", "number", ["number", "number", "number"], [this.handle, this.frameDescPtr, this.framePlanesPtr]);
  }

  /// The web selfie path: runs each selfie-source splat.cloud once over one
  /// RGBA8 still (row major), so a photoreal avatar is generated from one photo
  /// and then held off the live camera. Reuses the per-session frame staging.
  submitAvatarSourceRgba(rgba: Uint8ClampedArray | Uint8Array, width: number, height: number): void {
    const byteLength = width * 4 * height;
    this.ensureFramePixels(byteLength);
    this.mod.HEAPU8.set(rgba.subarray(0, byteLength), this.framePixelsPtr);
    this.mod.ccall(
      "goss_session_submit_avatar_source_rgba",
      "number",
      ["number", "number", "number"],
      [this.handle, this.framePixelsPtr, width, height],
    );
  }

  /// What the last drawn frame did with the active lens: stages ready to draw,
  /// stages it has, and whether the beauty bridge ran. Zero ready over a non-zero
  /// total is a lens the engine activated and is drawing nothing of.
  chainReport(): { ready: number; total: number; beauty: boolean } {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const status = this.mod.ccall("goss_session_chain_report", "number", ["number", "number", "number", "number"], [this.handle, ptr, ptr + 4, ptr + 8]);
    const view = new DataView(this.mod.HEAPU8.buffer, ptr, 12);
    const out = status === 0
      ? { ready: view.getUint32(0, true), total: view.getUint32(4, true), beauty: view.getUint32(8, true) !== 0 }
      : { ready: 0, total: 0, beauty: false };
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 12]);
    return out;
  }

  /// The scan's reconstruction as gaussians, fourteen numbers each: xyz, scale,
  /// a rotation quaternion, opacity and rgb. This is what a client writes into a
  /// moment file.
  readReconstruction(): Float32Array {
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const sized = this.mod.ccall(
      "goss_session_read_reconstruction",
      "number",
      ["number", "number", "number", "number"],
      [this.handle, 0, 0, countPtr],
    );
    const count = sized === 0 ? new DataView(this.mod.HEAPU8.buffer, countPtr, 4).getUint32(0, true) : 0;
    let out = new Float32Array(0);
    if (count > 0) {
      const floats = count * 14;
      const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [floats * 4]) as number;
      const status = this.mod.ccall(
        "goss_session_read_reconstruction",
        "number",
        ["number", "number", "number", "number"],
        [this.handle, ptr, count, countPtr],
      );
      if (status === 0) out = new Float32Array(this.mod.HEAPF32.subarray(ptr >> 2, (ptr >> 2) + floats));
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, floats * 4]);
    }
    this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
    return out;
  }

  /// Puts a reconstruction back, replacing whatever the scan held, so a moment
  /// captured on one client opens on another.
  writeReconstruction(gaussians: Float32Array): void {
    if (gaussians.length === 0) {
      this.mod.ccall("goss_session_write_reconstruction", "number", ["number", "number", "number"], [this.handle, 0, 0]);
      return;
    }
    const bytes = gaussians.length * 4;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    this.mod.HEAPF32.set(gaussians, ptr >> 2);
    this.mod.ccall(
      "goss_session_write_reconstruction",
      "number",
      ["number", "number", "number"],
      [this.handle, ptr, gaussians.length / 14],
    );
    this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
  }

  /// Every section this build writes, asked of the engine rather than assumed: a
  /// hand-written mask excluded the embedding section the day it was added.
  selectAll(): number {
    return this.mod.ccall("goss_perception_select_all", "number", [], []) as number;
  }

  /// How many verbs this engine build knows, asked of the engine rather than taken
  /// from the enum, so a newer engine behind this wrapper is not misread.
  verbCount(): number {
    return this.mod.ccall("goss_scope_verb_count", "number", [], []) as number;
  }

  /// The engine's own name for a verb, so a refusal reads as a sentence and a
  /// permission prompt reads as words rather than a bitmask.
  verbName(verb: GossVerb | number): string | null {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    let outPtr = 0;
    let needed = 0;
    try {
      const args = ["number", "number", "number", "number"];
      this.mod.ccall("goss_scope_verb_name", "number", args, [verb, 0, 0, lenPtr]);
      needed = this.mod.HEAPU32[lenPtr >> 2]!;
      if (needed === 0) return null;
      outPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      if (this.mod.ccall("goss_scope_verb_name", "number", args, [verb, outPtr, needed, lenPtr]) !== GOSS_OK) return null;
      return new TextDecoder().decode(this.mod.HEAPU8.subarray(outPtr, outPtr + needed));
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 8]);
      if (outPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [outPtr, needed]);
    }
  }

  /// One versioned record of what the engine currently sees. Every section
  /// carries its own tag, version and byte length, so a consumer built against an
  /// older schema steps over what it does not know. Sized in one retry.
  perceptionSnapshot(select = this.selectAll()): Uint8Array | null {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    try {
      this.mod.ccall("goss_session_perception_snapshot", "number", ["number", "number", "number", "number", "number"], [this.handle, select, 0, 0, lenPtr]);
      const needed = this.mod.HEAPU32[lenPtr >> 2];
      if (needed === 0) return null;
      const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      try {
        const status = this.mod.ccall("goss_session_perception_snapshot", "number", ["number", "number", "number", "number", "number"], [this.handle, select, ptr, needed, lenPtr]);
        if (status !== GOSS_OK) return null;
        const written = this.mod.HEAPU32[lenPtr >> 2];
        return this.mod.HEAPU8.slice(ptr, ptr + written);
      } finally {
        this.mod.ccall("goss_free", null, ["number", "number"], [ptr, needed]);
      }
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    }
  }

  /// The same record as compact JSON, for a gateway that speaks it.
  perceptionJson(select = this.selectAll()): string | null {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    try {
      this.mod.ccall("goss_session_perception_json", "number", ["number", "number", "number", "number", "number"], [this.handle, select, 0, 0, lenPtr]);
      const needed = this.mod.HEAPU32[lenPtr >> 2];
      if (needed === 0) return null;
      const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      try {
        const status = this.mod.ccall("goss_session_perception_json", "number", ["number", "number", "number", "number", "number"], [this.handle, select, ptr, needed, lenPtr]);
        if (status !== GOSS_OK) return null;
        const written = this.mod.HEAPU32[lenPtr >> 2];
        return new TextDecoder().decode(this.mod.HEAPU8.slice(ptr, ptr + written));
      } finally {
        this.mod.ccall("goss_free", null, ["number", "number"], [ptr, needed]);
      }
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 4]);
    }
  }

  /// Opens a screen as a source. A scale of zero takes the surface's own.
  openScreen(surfaceId: number, scale = 0): number | null {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    try {
      if (this.mod.ccall("goss_session_open_screen", "number", ["number", "number", "number", "number"], [this.handle, surfaceId, scale, ptr]) !== GOSS_OK) return null;
      return this.mod.HEAPU32[ptr >> 2];
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 4]);
    }
  }

  closeScreen(screen: number): boolean {
    return this.mod.ccall("goss_session_close_screen", "number", ["number", "number"], [this.handle, screen]) === GOSS_OK;
  }

  /// Submits the newest frame. False when the screen has not changed, so a still
  /// desktop costs nothing.
  stepScreen(screen: number, source = ""): boolean {
    const bytes = new TextEncoder().encode(source);
    const ptr = bytes.length === 0 ? 0 : (this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number);
    try {
      if (ptr !== 0) this.mod.HEAPU8.set(bytes, ptr);
      return this.mod.ccall("goss_session_step_screen", "number", ["number", "number", "number", "number"], [this.handle, screen, ptr, bytes.length]) === GOSS_OK;
    } finally {
      if (ptr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length]);
    }
  }

  /// Where a normalized point lands: logical points, backing pixels, desktop.
  screenPoint(screen: number, x: number, y: number): { logical: [number, number]; pixel: [number, number]; desktop: [number, number] } | null {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [24]) as number;
    try {
      if (this.mod.ccall("goss_session_screen_point", "number", ["number", "number", "number", "number", "number", "number", "number"], [this.handle, screen, x, y, ptr, ptr + 8, ptr + 16]) !== GOSS_OK) return null;
      const f = (off: number) => this.mod.HEAPF32[(ptr + off) >> 2];
      return { logical: [f(0), f(4)], pixel: [f(8), f(12)], desktop: [f(16), f(20)] };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, 24]);
    }
  }

  /// Narrows what this session answers. A session opens fully permissive; a read
  /// out of scope is dropped from the record rather than failing, and a verb out
  /// of scope is refused.
  setScope(sections: number, verbs: number): boolean {
    return this.mod.ccall("goss_session_set_scope", "number", ["number", "number", "number"], [this.handle, sections, verbs]) === GOSS_OK;
  }

  scope(): { sections: number; verbs: number } {
    const sectionsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const verbsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    try {
      if (this.mod.ccall("goss_session_scope", "number", ["number", "number", "number"], [this.handle, sectionsPtr, verbsPtr]) !== GOSS_OK) return { sections: 0, verbs: 0 };
      return { sections: this.mod.HEAPU32[sectionsPtr >> 2], verbs: this.mod.HEAPU32[verbsPtr >> 2] };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [sectionsPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [verbsPtr, 4]);
    }
  }

  /// Opens the memory plane. Nothing is remembered until this is called, and
  /// the bound is yours, so the memory you were promised is the memory you get.
  memoryOpen(dim: number, maxEntries = 4096): boolean {
    return this.mod.ccall("goss_session_memory_open", "number", ["number", "number", "number"], [this.handle, dim, maxEntries]) === GOSS_OK;
  }

  memoryClose(): boolean {
    return this.mod.ccall("goss_session_memory_close", "number", ["number"], [this.handle]) === GOSS_OK;
  }

  /// Remembers one embedding; the same id replaces rather than duplicating.
  remember(id: number, embedding: Float32Array): boolean {
    const bytes = embedding.length * 4;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    try {
      this.mod.HEAPF32.set(embedding, ptr >> 2);
      return this.mod.ccall("goss_session_memory_remember", "number", ["number", "number", "number", "number"], [this.handle, id, ptr, embedding.length]) === GOSS_OK;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
    }
  }

  forget(id: number): boolean {
    return this.mod.ccall("goss_session_memory_forget", "number", ["number", "number"], [this.handle, id]) === GOSS_OK;
  }

  /// The nearest remembered embeddings, fewer than k on a smaller memory rather
  /// than padded with nothing.
  memorySearch(query: Float32Array, k = 8): { id: number; score: number }[] {
    const queryBytes = query.length * 4;
    const queryPtr = this.mod.ccall("goss_alloc", "number", ["number"], [queryBytes]) as number;
    const idsPtr = this.mod.ccall("goss_alloc", "number", ["number"], [k * 8]) as number;
    const scoresPtr = this.mod.ccall("goss_alloc", "number", ["number"], [k * 4]) as number;
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    try {
      this.mod.HEAPF32.set(query, queryPtr >> 2);
      if (this.mod.ccall("goss_session_memory_search", "number", ["number", "number", "number", "number", "number", "number", "number"], [this.handle, queryPtr, query.length, k, idsPtr, scoresPtr, countPtr]) !== GOSS_OK) return [];
      const count = this.mod.HEAPU32[countPtr >> 2];
      const out: { id: number; score: number }[] = [];
      for (let i = 0; i < count; i += 1) {
        // The low word of the id is the whole value at any count this engine
        // reaches, and reading it avoids a BigInt in the hot read.
        out.push({ id: this.mod.HEAPU32[(idsPtr + i * 8) >> 2], score: this.mod.HEAPF32[(scoresPtr + i * 4) >> 2] });
      }
      return out;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [queryPtr, queryBytes]);
      this.mod.ccall("goss_free", null, ["number", "number"], [idsPtr, k * 8]);
      this.mod.ccall("goss_free", null, ["number", "number"], [scoresPtr, k * 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
    }
  }

  memoryStats(): { count: number; bytes: number } {
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const bytesPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      if (this.mod.ccall("goss_session_memory_stats", "number", ["number", "number", "number"], [this.handle, countPtr, bytesPtr]) !== GOSS_OK) return { count: 0, bytes: 0 };
      return { count: this.mod.HEAPU32[countPtr >> 2], bytes: this.mod.HEAPU32[bytesPtr >> 2] };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [bytesPtr, 8]);
    }
  }

  /// The whole memory as bytes, so a cold start is instant.
  memorySave(): Uint8Array {
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      this.mod.ccall("goss_session_memory_save", "number", ["number", "number", "number", "number"], [this.handle, 0, 0, lenPtr]);
      const needed = this.mod.HEAPU32[lenPtr >> 2];
      if (needed === 0) return new Uint8Array(0);
      const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      try {
        if (this.mod.ccall("goss_session_memory_save", "number", ["number", "number", "number", "number"], [this.handle, ptr, needed, lenPtr]) !== GOSS_OK) return new Uint8Array(0);
        return new Uint8Array(this.mod.HEAPU8.subarray(ptr, ptr + needed));
      } finally {
        this.mod.ccall("goss_free", null, ["number", "number"], [ptr, needed]);
      }
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 8]);
    }
  }

  /// The memory sealed under a host key. The nonce is yours: reusing one under
  /// the same key breaks the cipher.
  memorySaveSealed(key: Uint8Array, nonce: Uint8Array): Uint8Array {
    const keyPtr = this.mod.ccall("goss_alloc", "number", ["number"], [key.length]) as number;
    const noncePtr = this.mod.ccall("goss_alloc", "number", ["number"], [nonce.length]) as number;
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      this.mod.HEAPU8.set(key, keyPtr);
      this.mod.HEAPU8.set(nonce, noncePtr);
      this.mod.ccall("goss_session_memory_save_sealed", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, keyPtr, noncePtr, 0, 0, lenPtr]);
      const needed = this.mod.HEAPU32[lenPtr >> 2];
      if (needed === 0) return new Uint8Array(0);
      const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
      try {
        if (this.mod.ccall("goss_session_memory_save_sealed", "number", ["number", "number", "number", "number", "number", "number"], [this.handle, keyPtr, noncePtr, ptr, needed, lenPtr]) !== GOSS_OK) return new Uint8Array(0);
        return new Uint8Array(this.mod.HEAPU8.subarray(ptr, ptr + needed));
      } finally {
        this.mod.ccall("goss_free", null, ["number", "number"], [ptr, needed]);
      }
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [keyPtr, key.length]);
      this.mod.ccall("goss_free", null, ["number", "number"], [noncePtr, nonce.length]);
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 8]);
    }
  }

  memoryLoadSealed(key: Uint8Array, bytes: Uint8Array): boolean {
    const keyPtr = this.mod.ccall("goss_alloc", "number", ["number"], [key.length]) as number;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number;
    try {
      this.mod.HEAPU8.set(key, keyPtr);
      this.mod.HEAPU8.set(bytes, ptr);
      return this.mod.ccall("goss_session_memory_load_sealed", "number", ["number", "number", "number", "number"], [this.handle, keyPtr, ptr, bytes.length]) === GOSS_OK;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [keyPtr, key.length]);
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length]);
    }
  }

  memoryLoad(bytes: Uint8Array): boolean {
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes.length]) as number;
    try {
      this.mod.HEAPU8.set(bytes, ptr);
      return this.mod.ccall("goss_session_memory_load", "number", ["number", "number", "number"], [this.handle, ptr, bytes.length]) === GOSS_OK;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes.length]);
    }
  }

  /// Turns on the text rail. A detector alone finds where the text is, which
  /// is what a redaction or a rectified crop needs; pass a recogniser and its
  /// dictionary to get strings back.
  enableText(detector: Uint8Array, recognizer?: Uint8Array, dictionary?: Uint8Array, detectSide = 320): boolean {
    const rec = recognizer ?? new Uint8Array(0);
    const dict = dictionary ?? new Uint8Array(0);
    const detPtr = this.mod.ccall("goss_alloc", "number", ["number"], [detector.length]) as number;
    const recPtr = rec.length === 0 ? 0 : (this.mod.ccall("goss_alloc", "number", ["number"], [rec.length]) as number);
    const dictPtr = dict.length === 0 ? 0 : (this.mod.ccall("goss_alloc", "number", ["number"], [dict.length]) as number);
    try {
      this.mod.HEAPU8.set(detector, detPtr);
      if (recPtr !== 0) this.mod.HEAPU8.set(rec, recPtr);
      if (dictPtr !== 0) this.mod.HEAPU8.set(dict, dictPtr);
      return this.mod.ccall(
        "goss_session_enable_text",
        "number",
        ["number", "number", "number", "number", "number", "number", "number", "number"],
        [this.handle, detPtr, detector.length, recPtr, rec.length, dictPtr, dict.length, detectSide],
      ) === GOSS_OK;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [detPtr, detector.length]);
      if (recPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [recPtr, rec.length]);
      if (dictPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [dictPtr, dict.length]);
    }
  }

  disableText(): boolean {
    return this.mod.ccall("goss_session_disable_text", "number", ["number"], [this.handle]) === GOSS_OK;
  }

  /// How many readings the frame holds and how many the bound turned away.
  textCount(): { live: number; refused: number } {
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const refusedPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      if (this.mod.ccall("goss_session_text_count", "number", ["number", "number", "number"], [this.handle, countPtr, refusedPtr]) !== GOSS_OK) {
        return { live: 0, refused: 0 };
      }
      return { live: this.mod.HEAPU32[countPtr >> 2], refused: this.mod.HEAPU32[refusedPtr >> 2] };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [refusedPtr, 8]);
    }
  }

  /// Everything the frame says, each reading with its quadrilateral and string.
  readings(): GossReading[] {
    const { live } = this.textCount();
    const entryBytes = 64;
    const entryPtr = this.mod.ccall("goss_alloc", "number", ["number"], [entryBytes]) as number;
    const lenPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    const out: GossReading[] = [];
    try {
      for (let i = 0; i < live; i += 1) {
        if (this.mod.ccall("goss_session_text_at", "number", ["number", "number", "number"], [this.handle, i, entryPtr]) !== GOSS_OK) continue;
        const f32 = (off: number) => this.mod.HEAPF32[(entryPtr + off) >> 2];
        const u32 = (off: number) => this.mod.HEAPU32[(entryPtr + off) >> 2];
        this.mod.ccall("goss_session_text_string", "number", ["number", "number", "number", "number", "number"], [this.handle, i, 0, 0, lenPtr]);
        const needed = this.mod.HEAPU32[lenPtr >> 2];
        let text = "";
        if (needed > 0) {
          const textPtr = this.mod.ccall("goss_alloc", "number", ["number"], [needed]) as number;
          try {
            if (this.mod.ccall("goss_session_text_string", "number", ["number", "number", "number", "number", "number"], [this.handle, i, textPtr, needed, lenPtr]) === GOSS_OK) {
              text = new TextDecoder().decode(this.mod.HEAPU8.subarray(textPtr, textPtr + needed));
            }
          } finally {
            this.mod.ccall("goss_free", null, ["number", "number"], [textPtr, needed]);
          }
        }
        out.push({
          text,
          quad: [f32(0), f32(4), f32(8), f32(12), f32(16), f32(20), f32(24), f32(28)],
          confidence: f32(32),
          origin: u32(36),
          script: u32(40),
          direction: u32(44),
          trackId: u32(48),
          line: u32(52),
          paragraph: u32(56),
        });
      }
      return out;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [entryPtr, entryBytes]);
      this.mod.ccall("goss_free", null, ["number", "number"], [lenPtr, 8]);
    }
  }

  /// Adds or updates one annotation. The same id replaces rather than
  /// duplicating, so moving one box every frame leaks no entry per frame.
  annotate(a: GossAnnotation, text = ""): boolean {
    const bytes = 64;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    const encoded = new TextEncoder().encode(text);
    const textPtr = encoded.length === 0 ? 0 : (this.mod.ccall("goss_alloc", "number", ["number"], [encoded.length]) as number);
    try {
      const u32 = (off: number, v: number) => { this.mod.HEAPU32[(ptr + off) >> 2] = v; };
      const f32 = (off: number, v: number) => { this.mod.HEAPF32[(ptr + off) >> 2] = v; };
      u32(0, a.id);
      u32(4, a.kind);
      u32(8, a.space ?? 0);
      for (let i = 0; i < 4; i += 1) f32(12 + i * 4, a.rect?.[i] ?? 0);
      u32(28, a.trackId ?? 0);
      this.mod.HEAPU8[ptr + 32] = a.colour?.[0] ?? 255;
      this.mod.HEAPU8[ptr + 33] = a.colour?.[1] ?? 255;
      this.mod.HEAPU8[ptr + 34] = a.colour?.[2] ?? 255;
      this.mod.HEAPU8[ptr + 35] = a.colour?.[3] ?? 255;
      this.mod.HEAP32[(ptr + 36) >> 2] = a.z ?? 0;
      f32(40, a.opacity ?? 1);
      u32(44, a.lifetimeKind ?? 0);
      u32(48, a.lifetimeValue ?? 0);
      u32(52, 0);
      u32(56, a.onLost ?? 0);
      f32(60, a.value ?? 0);
      if (textPtr !== 0) this.mod.HEAPU8.set(encoded, textPtr);
      return this.mod.ccall("goss_session_annotate", "number", ["number", "number", "number", "number"], [this.handle, ptr, textPtr, encoded.length]) === GOSS_OK;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
      if (textPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [textPtr, encoded.length]);
    }
  }

  annotationRemove(id: number): boolean {
    return this.mod.ccall("goss_session_annotation_remove", "number", ["number", "number"], [this.handle, id]) === GOSS_OK;
  }

  annotationClear(): boolean {
    return this.mod.ccall("goss_session_annotation_clear", "number", ["number"], [this.handle]) === GOSS_OK;
  }

  /// Live count and how many adds the bound turned away.
  annotationCount(): { live: number; refused: number } {
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const refusedPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      if (this.mod.ccall("goss_session_annotation_count", "number", ["number", "number", "number"], [this.handle, countPtr, refusedPtr]) !== GOSS_OK) {
        return { live: 0, refused: 0 };
      }
      return { live: this.mod.HEAPU32[countPtr >> 2], refused: this.mod.HEAPU32[refusedPtr >> 2] };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [refusedPtr, 8]);
    }
  }

  /// Installs the egress policy: what the brain sees and what it costs.
  egressConfigure(config: GossEgressConfig): boolean {
    const bytes = 48;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    try {
      const u32 = (off: number, v: number) => { this.mod.HEAPU32[(ptr + off) >> 2] = v; };
      u32(0, config.targetLongEdge ?? 0);
      u32(4, config.format ?? 0);
      u32(8, config.quality ?? 80);
      u32(12, config.maxFps ?? 0);
      u32(16, config.maxBytesPerSecond ?? 0);
      u32(20, 0);
      u32(24, config.source ?? 0);
      u32(28, config.trigger ?? 0b1010);
      this.mod.HEAPF32[(ptr + 32) >> 2] = config.changeThreshold ?? 0.02;
      u32(40, config.keyframeIntervalUs ?? 5_000_000);
      u32(44, 0);
      return this.mod.ccall("goss_session_egress_configure", "number", ["number", "number"], [this.handle, ptr]) === GOSS_OK;
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
    }
  }

  /// One frame, whatever the change score says.
  egressRequest(): boolean {
    return this.mod.ccall("goss_session_egress_request", "number", ["number"], [this.handle]) === GOSS_OK;
  }

  /// Whether this frame is worth sending and why. Null when there are no pixels
  /// to score, which is not a failure.
  egressDecide(): GossEgressDecision | null {
    const bytes = 40;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    try {
      if (this.mod.ccall("goss_session_egress_decide", "number", ["number", "number"], [this.handle, ptr]) !== GOSS_OK) return null;
      const w = (off: number) => this.mod.HEAPU32[(ptr + off) >> 2];
      return {
        send: w(0) !== 0,
        reason: w(4),
        changeScore: this.mod.HEAPF32[(ptr + 8) >> 2],
        sinceLastUs: w(16),
        sentTotal: w(24),
        heldTotal: w(32),
      };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
    }
  }

  /// The session's events as an async iterable, which is how a page wants them:
  /// `for await (const e of session.eventStream())`. Polls on an interval because
  /// the ring is drained by the caller and there is nothing to await on the
  /// engine side. A drop is yielded as an event of its own rather than swallowed.
  async *eventStream(pollMs = 16, batch = 64): AsyncGenerator<GossEvent> {
    for (;;) {
      const drained = this.pollEvents(batch);
      for (const event of drained.events) yield event;
      if (drained.dropped > 0) {
        yield { kind: 0, sequence: 0, timestampUs: 0, a: drained.dropped, b: 0, value: 0 };
      }
      await new Promise((resolve) => setTimeout(resolve, pollMs));
    }
  }

  /// Drains the session's event ring in order. `dropped` says whether anything
  /// was missed since the last drain, and is cleared by the read.
  pollEvents(capacity = 64): { events: GossEvent[]; dropped: number } {
    // kind u32 at 0, sequence u64 at 8, timestamp i64 at 16, a u32 at 24,
    // b u32 at 28, value f32 at 32; forty bytes with the tail padding.
    const stride = 40;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [capacity * stride]) as number;
    const countPtr = this.mod.ccall("goss_alloc", "number", ["number"], [4]) as number;
    const droppedPtr = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    try {
      if (this.mod.ccall("goss_session_poll_events", "number", ["number", "number", "number", "number", "number"], [this.handle, ptr, capacity, countPtr, droppedPtr]) !== GOSS_OK) {
        return { events: [], dropped: 0 };
      }
      const n = this.mod.HEAPU32[countPtr >> 2];
      const events: GossEvent[] = [];
      for (let i = 0; i < n; i += 1) {
        const base = ptr + i * stride;
        events.push({
          kind: this.mod.HEAPU32[base >> 2],
          // The low word of the sequence is the whole count at any rate a session
          // reaches, and reading it avoids a BigInt in the hot drain.
          sequence: this.mod.HEAPU32[(base + 8) >> 2],
          timestampUs: this.mod.HEAPU32[(base + 16) >> 2],
          a: this.mod.HEAPU32[(base + 24) >> 2],
          b: this.mod.HEAPU32[(base + 28) >> 2],
          value: this.mod.HEAPF32[(base + 32) >> 2],
        });
      }
      return { events, dropped: this.mod.HEAPU32[droppedPtr >> 2] };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, capacity * stride]);
      this.mod.ccall("goss_free", null, ["number", "number"], [countPtr, 4]);
      this.mod.ccall("goss_free", null, ["number", "number"], [droppedPtr, 8]);
    }
  }

  /// A break the page saw and the engine cannot: the camera track ended, the
  /// tab was hidden. Declared so the gap it leaves is the break rather than
  /// drift counted against the engine.
  reportInterruption(kind: GossInterruption): boolean {
    return this.mod.ccall("goss_session_report_interruption", "number", ["number", "number"], [this.handle, kind]) === GOSS_OK;
  }

  /// This session's counters: frames in and out, the rung and how often it
  /// moved, the analysis each modality ran, the nodes that are not ready.
  sessionReport(): GossSessionReport | null {
    const bytes = SESSION_REPORT_BYTES;
    const ptr = this.mod.ccall("goss_alloc", "number", ["number"], [bytes]) as number;
    try {
      if (this.mod.ccall("goss_session_read_report", "number", ["number", "number"], [this.handle, ptr]) !== 0) return null;
      // The low word of each u64 is the whole count at any rate this engine
      // reaches, and reading it avoids a BigInt in the hot read.
      const low = (offset: number) => this.mod.HEAPU32[(ptr + offset) >> 2];
      return {
        framesSubmitted: low(0),
        framesRendered: low(8),
        degradeLevel: low(16),
        degradeTransitions: low(20),
        faceAnalysis: low(24),
        handAnalysis: low(32),
        poseAnalysis: low(40),
        segmentationAnalysis: low(48),
        mlAnalysis: low(56),
        nodesDegraded: low(64),
        nodeReportsLost: low(68),
        scriptFaults: low(72),
        mlPlanGrowths: low(76),
        mlPlanBytes: low(80),
      };
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [ptr, bytes]);
    }
  }

  /// Every node of the active lens that is not doing what its manifest asked,
  /// beside how many diagnostics could not be recorded at all. An empty list
  /// with a non-zero lost count means the lens degraded in ways the session
  /// could not write down, which is not the same as a lens that is fine.
  nodeReports(): { reports: GossNodeReport[]; lost: number } {
    const scratch = this.mod.ccall("goss_alloc", "number", ["number"], [8]) as number;
    let count = 0;
    let lost = 0;
    try {
      const status = this.mod.ccall(
        "goss_session_node_report_count",
        "number",
        ["number", "number", "number"],
        [this.handle, scratch, scratch + 4],
      ) as number;
      if (status !== 0) return { reports: [], lost: 0 };
      count = this.mod.HEAPU32[scratch >> 2];
      lost = this.mod.HEAPU32[(scratch + 4) >> 2];
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [scratch, 8]);
    }

    const reports: GossNodeReport[] = [];
    // One report is three u32; the id buffer is sized for a manifest node id.
    const record = this.mod.ccall("goss_alloc", "number", ["number"], [12]) as number;
    const idBytes = 256;
    const idPtr = this.mod.ccall("goss_alloc", "number", ["number"], [idBytes + 4]) as number;
    try {
      for (let at = 0; at < count; at += 1) {
        if (this.mod.ccall("goss_session_node_report_at", "number", ["number", "number", "number"], [this.handle, at, record]) !== 0) break;
        const nodeIndex = this.mod.HEAPU32[record >> 2];
        const state = this.mod.HEAPU32[(record + 4) >> 2];
        const reason = this.mod.HEAPU32[(record + 8) >> 2];
        let id = "";
        const lenPtr = idPtr + idBytes;
        if (
          this.mod.ccall(
            "goss_session_node_report_id",
            "number",
            ["number", "number", "number", "number", "number"],
            [this.handle, at, idPtr, idBytes, lenPtr],
          ) === 0
        ) {
          const len = this.mod.HEAPU32[lenPtr >> 2];
          if (len > 0 && len <= idBytes) {
            id = new TextDecoder().decode(this.mod.HEAPU8.subarray(idPtr, idPtr + len));
          }
        }
        reports.push({ id, nodeIndex, state: state as GossNodeState, reason: reason as GossNodeReason });
      }
    } finally {
      this.mod.ccall("goss_free", null, ["number", "number"], [record, 12]);
      this.mod.ccall("goss_free", null, ["number", "number"], [idPtr, idBytes + 4]);
    }
    return { reports, lost };
  }

  /// Submits a bare camera pose and projection, for a host driving a scan with
  /// no platform world session behind it: a selfie scan on the front camera,
  /// where the depth comes from a lens's own net rather than a sensor. Both
  /// matrices are column-major, sixteen numbers.
  submitCameraPose(worldFromCamera: ArrayLike<number>, projection: ArrayLike<number>, timestampUs: number): void {
    if (worldFromCamera.length !== 16 || projection.length !== 16) return;
    this.submitWorld({ trackingState: 2, worldFromCamera, projection, timestampUs }, [], [], {
      ambientIntensity: 1000,
      colorTemperatureKelvin: 6500,
    });
  }

  /// Feeds the platform's world understanding into the session: camera
  /// pose and projection (column-major float16 arrays), tracked planes,
  /// anchors, and the light estimate. Drives the world.tracking_state
  /// trigger and world-anchored lens content.
  submitWorld(state: GossWorldState, planes: GossWorldPlane[] = [], anchors: GossWorldAnchorInput[] = [], light?: GossWorldLight): void {
    const stateBytes = 144;
    const planeBytes = 88;
    const anchorBytes = 72;
    const lightBytes = 8;
    const total = stateBytes + planes.length * planeBytes + anchors.length * anchorBytes + lightBytes;
    this.ensureWorldScratch(total);
    const base = this.worldScratchPtr;
    const heap = this.mod.HEAPU8;
    const view = new DataView(heap.buffer, base, total);

    view.setUint32(0, state.trackingState, true);
    for (let i = 0; i < 16; i++) view.setFloat32(4 + i * 4, state.worldFromCamera[i], true);
    for (let i = 0; i < 16; i++) view.setFloat32(68 + i * 4, state.projection[i], true);
    view.setBigInt64(136, BigInt(Math.round(state.timestampUs)), true);

    let at = stateBytes;
    const planesPtr = planes.length > 0 ? base + at : 0;
    for (const plane of planes) {
      view.setBigUint64(at, BigInt(plane.id), true);
      for (let i = 0; i < 16; i++) view.setFloat32(at + 8 + i * 4, plane.pose[i], true);
      view.setFloat32(at + 72, plane.extentX, true);
      view.setFloat32(at + 76, plane.extentZ, true);
      view.setUint32(at + 80, plane.classification, true);
      at += planeBytes;
    }
    const anchorsPtr = anchors.length > 0 ? base + at : 0;
    for (const anchorInput of anchors) {
      view.setBigUint64(at, BigInt(anchorInput.id), true);
      for (let i = 0; i < 16; i++) view.setFloat32(at + 8 + i * 4, anchorInput.pose[i], true);
      at += anchorBytes;
    }
    let lightPtr = 0;
    if (light) {
      lightPtr = base + at;
      view.setFloat32(at, light.ambientIntensity, true);
      view.setFloat32(at + 4, light.colorTemperatureKelvin, true);
    }

    this.mod.ccall(
      "goss_session_submit_world",
      "number",
      ["number", "number", "number", "number", "number", "number", "number"],
      [this.handle, base, planesPtr, planes.length, anchorsPtr, anchors.length, lightPtr],
    );
  }

  private ensureWorldScratch(byteLength: number): void {
    if (this.worldScratchLen >= byteLength) return;
    if (this.worldScratchPtr !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [this.worldScratchPtr, this.worldScratchLen]);
    this.worldScratchPtr = this.mod.ccall("goss_alloc", "number", ["number"], [byteLength]);
    this.worldScratchLen = this.worldScratchPtr === 0 ? 0 : byteLength;
    if (this.worldScratchPtr === 0) throw new Error("wasm allocation failed");
  }

  /// Reports one finished frame: measured whole-pipeline time plus
  /// thermal pressure (nominal by default - no browser API surfaces
  /// device thermal state). Returns the degradation level in effect
  /// for the next frame. A page that never calls this still degrades:
  /// the engine derives the frame period from the camera timestamps it
  /// is handed. Calling it lets the page account for its own work
  /// outside the engine as well.
  reportFrame(frameTimeUs: number, thermal: GossThermal = GossThermal.Nominal): GossDegradeLevel {
    return this.mod.ccall("goss_session_report_frame", "number", ["number", "number", "number"], [this.handle, frameTimeUs, thermal]);
  }

  /// What this session's frames have cost, from the times reported: the middle
  /// one, the worst, and how many went over its budget.
  frameCost(): { middleUs: number; worstUs: number; overBudget: number } {
    const ptr = this.scratch(12);
    const status = this.mod.ccall("goss_session_frame_cost", "number", ["number", "number", "number", "number"], [this.handle, ptr, ptr + 4, ptr + 8]) as number;
    if (status !== 0) return { middleUs: 0, worstUs: 0, overBudget: 0 };
    return {
      middleUs: this.mod.HEAPU32[ptr >> 2],
      worstUs: this.mod.HEAPU32[(ptr + 4) >> 2],
      overBudget: this.mod.HEAPU32[(ptr + 8) >> 2],
    };
  }

  degradeLevel(): GossDegradeLevel {
    return this.mod.ccall("goss_session_degrade_level", "number", ["number"], [this.handle]);
  }

  destroy(): void {
    // frameDescPtr is allocated at construction and only ever nulled here,
    // so it doubles as the guard that makes a second destroy() a no-op.
    if (this.frameDescPtr === 0) return;
    this.mod.ccall("goss_session_destroy", null, ["number"], [this.handle]);
    // goss_session_destroy owns only the native session; every scratch
    // buffer the session allocated is our heap and freed here.
    const free = (ptr: number, size: number) => {
      if (ptr !== 0 && size !== 0) this.mod.ccall("goss_free", null, ["number", "number"], [ptr, size]);
    };
    free(this.frameDescPtr, 32);
    free(this.framePlanesPtr, 32);
    free(this.landmarksPtr, GOSS_FACE_LANDMARK_COUNT * 3 * 4);
    free(this.signalsPtr, LENS_SIGNALS_BYTES);
    free(this.segmentationMaskPtr, GOSS_SEGMENTATION_MASK_SIDE * GOSS_SEGMENTATION_MASK_SIDE * 4);
    free(this.framePixelsPtr, this.framePixelsCapacity);
    free(this.worldScratchPtr, this.worldScratchLen);
    free(this.scratchPtr, this.scratchCapacity);
    this.frameDescPtr = 0;
    this.landmarksPtr = 0;
    this.signalsPtr = 0;
    this.segmentationMaskPtr = 0;
    this.framePixelsPtr = 0;
    this.framePixelsCapacity = 0;
    this.worldScratchPtr = 0;
    this.worldScratchLen = 0;
    this.scratchPtr = 0;
    this.scratchCapacity = 0;
  }
}

/// The SDK-facing orchestrator: capture loop, video element, DOM
/// events. Composes Gosslens/GossEngine/GossSession rather than being one of
/// them - the same relationship CameraController/PreviewViewController
/// have to GossEngine/GossSession on iOS, not a fourth ABI-shaped type.
export class GossPreviewSession {
  readonly video = document.createElement("video");
  state: GossCaptureState = "idle";

  private stream: MediaStream | null = null;
  private raf = 0;
  private lastTick = 0;
  private fpsWindowStart = 0;
  private fpsWindowFrames = 0;
  private renderedFrames = 0;
  private cameraFrames = 0;
  private lastVideoTime = -1;
  private scratchCanvas = document.createElement("canvas");
  private scratchCtx: CanvasRenderingContext2D;

  private constructor(
    readonly gosslens: Gosslens,
    readonly engine: GossEngine,
    readonly session: GossSession,
    private events: GossSessionEvents,
  ) {
    this.scratchCtx = this.scratchCanvas.getContext("2d", { willReadFrequently: true })!;
  }

  static async create(canvas: HTMLCanvasElement, wasmJsUrl: string | URL, events: GossSessionEvents = {}): Promise<GossPreviewSession> {
    const gosslens = await Gosslens.load(canvas, wasmJsUrl);
    const engine = GossEngine.create(gosslens);
    try {
      await engine.initRenderer(canvas);
      const session = GossSession.create(engine);
      return new GossPreviewSession(gosslens, engine, session, events);
    } catch (err) {
      engine.destroy();
      throw err;
    }
  }

  abiVersion(): number {
    return this.gosslens.abiVersion();
  }

  private setState(state: GossCaptureState): void {
    this.state = state;
    this.events.onState?.(state);
  }

  setWhiten(amount: number): void {
    this.session.setWhiten(amount);
  }

  setSmooth(amount: number): void {
    this.session.setSmooth(amount);
  }

  setThinFace(amount: number): void {
    this.session.setThinFace(amount);
  }

  setBigEye(amount: number): void {
    this.session.setBigEye(amount);
  }

  setLipstick(amount: number): void {
    this.session.setLipstick(amount);
  }

  setBlush(amount: number): void {
    this.session.setBlush(amount);
  }

  /// Awaited, because activation suspends on the WebGPU build. A caller that
  /// fires and forgets leaves the module unwound and the next render reenters
  /// it.
  activateLens(manifestJson: string): Promise<boolean> {
    return this.session.activateLens(manifestJson);
  }

  deactivateLens(): Promise<void> {
    return this.session.deactivateLens();
  }

  /// True while a lens change is unwound; a frame loop skips its render.
  get isLensChangeInFlight(): boolean {
    return this.session.isLensChangeInFlight;
  }

  tickLens(dtUs: number, signals: GossLensSignals = {}): void {
    this.session.tickLens(dtUs, signals);
  }

  setVideoFlip(enabled: boolean): void {
    this.session.setVideoFlip(enabled);
  }

  isVideoFlipped(): boolean {
    return this.session.isVideoFlipped();
  }

  setFaceLandmarks(landmarks: Float32Array | null, sourceWidth: number, sourceHeight: number): void {
    this.session.setFaceLandmarks(landmarks, sourceWidth, sourceHeight);
  }

  loadWhitenLuts(lutBaseUrl: string | URL): Promise<void> {
    return this.session.loadWhitenLuts(lutBaseUrl);
  }

  loadMakeupTextures(baseUrl: string | URL): Promise<void> {
    return this.session.loadMakeupTextures(baseUrl);
  }

  /// Uploads a still image directly into the frame the engine renders,
  /// bypassing the video element - freezeCamera() first stops tick()
  /// from re-submitting over it. Test/demo tooling only: skin-smoothing's
  /// content-adaptive blend needs a real face to prove, not a fake one.
  async loadStillFrame(url: string): Promise<void> {
    const image = await decodeImageRgba(await (await fetch(url)).blob(), {
      maxWidth: this.scratchCanvas.width,
      maxHeight: this.scratchCanvas.height,
    });
    // Not mirrored: a loaded test photo isn't a front camera, and
    // setLandmarksFromStill tracks this same unmirrored image - mirroring
    // only the background here would leave the tracked landmarks
    // pointing at the wrong side of the now-mirrored face.
    this.session.submitFrameRgbaCopy(image.data, image.width * 4, image.width, image.height);
  }

  async start(): Promise<void> {
    try {
      this.stream = await navigator.mediaDevices.getUserMedia({
        video: { width: { ideal: 1280 }, height: { ideal: 720 } },
        audio: false,
      });
    } catch (err) {
      this.setState(err instanceof DOMException && err.name === "NotAllowedError" ? "denied" : "failed");
      return;
    }
    const track = this.stream.getVideoTracks()[0];
    track.addEventListener("mute", () => this.setState("interrupted"));
    track.addEventListener("unmute", () => this.setState("running"));
    track.addEventListener("ended", () => this.setState("failed"));

    this.video.muted = true;
    this.video.playsInline = true;
    this.video.srcObject = this.stream;
    await this.playWhenAllowed();
    this.setState("running");
    this.fpsWindowStart = performance.now();
    this.lastTick = performance.now();
    this.tick();
  }

  // An engine that refuses playback no gesture asked for used to end the
  // whole start and leave the page holding a live camera it never drew. The
  // stream is kept and the first touch or key the page sees starts it.
  private async playWhenAllowed(): Promise<void> {
    try {
      await this.video.play();
      return;
    } catch {
      this.setState("interrupted");
    }
    await new Promise<void>((asked) => {
      const once = () => {
        document.removeEventListener("pointerdown", once);
        document.removeEventListener("keydown", once);
        asked();
      };
      document.addEventListener("pointerdown", once);
      document.addEventListener("keydown", once);
    });
    await this.video.play();
  }

  stop(): void {
    cancelAnimationFrame(this.raf);
    this.stream?.getTracks().forEach((track) => track.stop());
    this.stream = null;
    this.setState("idle");
  }

  private tick = (): void => {
    this.raf = requestAnimationFrame(this.tick);
    if (this.engine.isCaptureInFlight) return;
    const now = performance.now();
    const frameTimeUs = Math.max(0, Math.round((now - this.lastTick) * 1000));
    this.lastTick = now;
    this.session.reportFrame(frameTimeUs);

    if (this.video.readyState >= 2 && this.video.currentTime !== this.lastVideoTime) {
      this.lastVideoTime = this.video.currentTime;
      this.cameraFrames += 1;
      const width = this.video.videoWidth;
      const height = this.video.videoHeight;
      if (this.scratchCanvas.width !== width || this.scratchCanvas.height !== height) {
        this.scratchCanvas.width = width;
        this.scratchCanvas.height = height;
      }
      this.scratchCtx.drawImage(this.video, 0, 0, width, height);
      const pixels = this.scratchCtx.getImageData(0, 0, width, height);
      // Not mirrored here - the demo page's own CSS mirrors the canvas
      // for display, so the engine keeps working in the camera's real,
      // unmirrored coordinate space (matching tracking, which analyzes
      // this same unmirrored buffer).
      this.session.submitFrameRgbaCopy(pixels.data, width * 4, width, height);
    }

    const status = this.engine.renderFrame(this.session);
    if (status === GOSS_OK) {
      this.renderedFrames += 1;
      this.fpsWindowFrames += 1;
    }

    if (now - this.fpsWindowStart >= 1000) {
      const fps = (this.fpsWindowFrames * 1000) / (now - this.fpsWindowStart);
      this.events.onFps?.(fps, this.renderedFrames, this.cameraFrames);
      this.fpsWindowStart = now;
      this.fpsWindowFrames = 0;
    }
  };

  degradeLevel(): GossDegradeLevel {
    return this.session.degradeLevel();
  }

  captureFrame(): Promise<string> {
    return this.engine.captureFrame(this.session);
  }

  readCenterPixel(): Promise<Uint8Array> {
    return this.engine.readCenterPixel(this.session);
  }

  readFrameSum(): Promise<number> {
    return this.engine.readFrameSum(this.session);
  }
}

export { GossWebXRWorldSource } from "./world.js";
export type { GossXRFrameLike } from "./world.js";
export { GossAudioOutput } from "./audio-output.js";
export { GossMicInput } from "./mic-input.js";
export { GossVideoTexture } from "./video-texture.js";
// The trackers the tracking module runs, so a page reaches them through the one package entry
// the way the Swift and Kotlin SDKs carry theirs.
export { GossFaceTracker, GossHandTracker, GossPoseTracker, GossPetTracker, GossObjectTracker, GossSegmenter, GOSS_FACE_BLENDSHAPE_COUNT, GOSS_MAX_HANDS, GOSS_PET_NONE, GOSS_PET_CAT, GOSS_PET_DOG } from "./tracking.js";
export type { GossFaceResult, GossHand, GossHandResult, GossPoseResult, GossPetResult, GossPetFaceResult, GossObjectResult, GossObject } from "./tracking.js";

export { shareScreen, type GossScreenShare, type GossDisplaySurface } from "./screen-capture.js";
