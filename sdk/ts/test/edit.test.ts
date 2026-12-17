import { expect, test } from "bun:test";
import {
  GOSS_BEAT_GRID_BYTES,
  GOSS_CUT_BYTES,
  GOSS_EDIT_ITEM_BYTES,
  GOSS_EDIT_TEMPLATE_BYTES,
  GOSS_PLAN_BYTES,
  GOSS_SHOT_BYTES,
  GOSS_SOUND_BYTES,
  GOSS_VIBE_BYTES,
  parseBeatGrid,
  parseCut,
  parseEditItem,
  parseEditTemplate,
  parsePlan,
  parseShot,
  parseSoundDescriptor,
  parseVibe,
} from "../src/index";

test("parseBeatGrid reads the frozen goss_beat_grid layout", () => {
  const buffer = new ArrayBuffer(GOSS_BEAT_GRID_BYTES);
  const v = new DataView(buffer);
  v.setFloat32(0, 128.5, true);
  v.setFloat32(4, 0.82, true);
  v.setBigInt64(8, 12_000n, true);
  v.setBigInt64(16, 468_750n, true);
  v.setBigInt64(24, 30_000_000n, true);
  v.setUint32(32, 64, true);
  v.setUint32(36, 4, true);
  v.setUint32(40, 2, true);
  v.setUint32(44, 3, true);

  const g = parseBeatGrid(buffer, 0);
  expect(g.tempoBpm).toBeCloseTo(128.5, 3);
  expect(g.confidence).toBeCloseTo(0.82, 3);
  expect(g.firstBeatUs).toBe(12_000n);
  expect(g.beatPeriodUs).toBe(468_750n);
  expect(g.beatCount).toBe(64);
  expect(g.downbeatIndex).toBe(2);
  expect(g.sectionCount).toBe(3);
});

test("parseVibe and parseShot read their frozen layouts", () => {
  const vibe = new ArrayBuffer(GOSS_VIBE_BYTES);
  const vv = new DataView(vibe);
  vv.setFloat32(0, 0.7, true);
  vv.setFloat32(12, 0.25, true);
  const look = parseVibe(vibe, 0);
  expect(look.energy).toBeCloseTo(0.7, 4);
  expect(look.warmth).toBeCloseTo(0.25, 4);

  const shot = new ArrayBuffer(GOSS_SHOT_BYTES);
  const sv = new DataView(shot);
  sv.setBigInt64(0, 1_000_000n, true);
  sv.setBigInt64(8, 4_000_000n, true);
  sv.setBigInt64(16, 2_500_000n, true);
  sv.setFloat32(24, 0.61, true);
  sv.setFloat32(40, 0.8, true);
  const s = parseShot(shot, 0);
  expect(s.startUs).toBe(1_000_000n);
  expect(s.bestUs).toBe(2_500_000n);
  expect(s.score).toBeCloseTo(0.61, 4);
  expect(s.focusX).toBeCloseTo(0.8, 4);
});

test("parseEditTemplate reads the name, the cadence and the transitions", () => {
  const buffer = new ArrayBuffer(GOSS_EDIT_TEMPLATE_BYTES);
  const bytes = new Uint8Array(buffer);
  bytes.set(new TextEncoder().encode("goss.alpha.beat-sync-pop"), 0);
  bytes.set(new TextEncoder().encode("Punch"), 48);
  const v = new DataView(buffer);
  v.setFloat32(96, 1, true);
  v.setFloat32(100, 1, true);
  v.setFloat32(104, 2, true);
  v.setUint32(160, 0, true);
  v.setUint32(164, 4, true);
  v.setFloat32(196, 0.25, true);
  v.setUint32(224, 3, true); // cadence_len
  v.setUint32(228, 2, true); // transition_len
  v.setUint32(232, 3, true);
  v.setUint32(236, 16, true);
  v.setFloat32(248, 0.16, true);
  v.setFloat32(252, 1, true);
  v.setFloat32(256, 105, true);

  const t = parseEditTemplate(buffer, 0);
  expect(t.id).toBe("goss.alpha.beat-sync-pop");
  expect(t.displayName).toBe("Punch");
  expect(t.cadence).toEqual([1, 1, 2]);
  expect(t.transitions).toEqual([0, 4]);
  expect(t.transitionBeats[1]).toBeCloseTo(0.25, 4);
  expect(t.minClips).toBe(3);
  expect(t.maxClips).toBe(16);
  expect(t.motionAmount).toBeCloseTo(0.16, 4);
  expect(t.tempoMin).toBeCloseTo(105, 3);
});

test("parseEditItem and parseSoundDescriptor read their frozen layouts", () => {
  const item = new ArrayBuffer(GOSS_EDIT_ITEM_BYTES);
  const iv = new DataView(item);
  iv.setBigInt64(0, 500_000n, true);
  iv.setBigInt64(8, 3_500_000n, true);
  iv.setBigInt64(16, 2_000_000n, true);
  iv.setUint32(24, 1, true);
  iv.setFloat32(28, 0.77, true);
  iv.setFloat32(32, 0.3, true);
  iv.setFloat32(40, 0.9, true); // look.energy
  const i = parseEditItem(item, 0);
  expect(i.sourceStartUs).toBe(500_000n);
  expect(i.kind).toBe(1);
  expect(i.score).toBeCloseTo(0.77, 4);
  expect(i.focusX).toBeCloseTo(0.3, 4);
  expect(i.look.energy).toBeCloseTo(0.9, 4);

  const sound = new ArrayBuffer(GOSS_SOUND_BYTES);
  const sv = new DataView(sound);
  sv.setFloat32(0, 120, true);
  sv.setBigInt64(48, 8_000_000n, true);
  sv.setFloat32(56, 0.55, true);
  sv.setUint32(72, 4242, true);
  const d = parseSoundDescriptor(sound, 0);
  expect(d.grid.tempoBpm).toBeCloseTo(120, 3);
  expect(d.firstSectionUs).toBe(8_000_000n);
  expect(d.look.energy).toBeCloseTo(0.55, 4);
  expect(d.id).toBe(4242);
});

test("parseCut and parsePlan read their frozen layouts", () => {
  const cut = new ArrayBuffer(GOSS_CUT_BYTES);
  const cv = new DataView(cut);
  cv.setBigInt64(0, 100n, true);
  cv.setBigInt64(8, 900n, true);
  cv.setBigInt64(16, 0n, true);
  cv.setBigInt64(24, 500_000n, true);
  cv.setBigInt64(32, 125_000n, true);
  cv.setUint32(40, 5, true);
  cv.setUint32(44, 1, true);
  cv.setFloat32(48, 0.5, true);
  cv.setFloat32(56, 0.1, true);
  cv.setFloat32(68, 0.8, true);
  cv.setFloat32(72, 0, true);
  const c = parseCut(cut, 0);
  expect(c.sourceOutUs).toBe(900n);
  expect(c.endUs).toBe(500_000n);
  expect(c.transitionUs).toBe(125_000n);
  expect(c.item).toBe(5);
  expect(c.transition).toBe(1);
  expect(c.speed).toBeCloseTo(0.5, 4);
  expect(c.fromRect[0]).toBeCloseTo(0.1, 4);
  expect(c.fromRect[3]).toBeCloseTo(0.8, 4);
  expect(c.toRect.length).toBe(4);

  const plan = new ArrayBuffer(GOSS_PLAN_BYTES);
  const pv = new DataView(plan);
  pv.setBigInt64(0, 12_000_000n, true);
  pv.setBigInt64(8, 1_000_000n, true);
  pv.setFloat32(16, 132, true);
  pv.setUint32(20, 1, true);
  pv.setUint32(24, 101, true);
  pv.setUint32(28, 8, true);
  pv.setFloat32(32, 0.71, true);
  pv.setUint32(36, 3, true);
  const p = parsePlan(plan, 0);
  expect(p.durationUs).toBe(12_000_000n);
  expect(p.soundStartUs).toBe(1_000_000n);
  expect(p.tempoBpm).toBeCloseTo(132, 3);
  expect(p.sound).toBe(1);
  expect(p.soundId).toBe(101);
  expect(p.cutCount).toBe(8);
  expect(p.match).toBeCloseTo(0.71, 4);
  expect(p.seed).toBe(3);
});
