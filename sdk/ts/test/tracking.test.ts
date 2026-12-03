import { test, expect } from "bun:test";
import {
  parseFaceResult,
  parseHandResult,
  parsePoseResult,
  parsePetResult,
  parsePetFaceResult,
  parseObjectResult,
  GOSS_FACE_LANDMARK_COUNT,
  GOSS_FACE_BLENDSHAPE_COUNT,
  GOSS_POSE_LANDMARK_COUNT,
  GOSS_PET_LANDMARK_COUNT,
  GOSS_HAND_LANDMARK_COUNT,
} from "../src/tracking";

// These pin the parsers to the frozen C result layouts (goss_face_result,
// goss_hand_result, goss_pose_result). A drift in an offset here would be a
// silent cross-language bug; the buffers are hand-laid to match the header.

test("parseFaceResult reads the frozen goss_face_result layout", () => {
  const size = 24 + (GOSS_FACE_LANDMARK_COUNT * 3 + GOSS_FACE_BLENDSHAPE_COUNT) * 4;
  const buffer = new ArrayBuffer(size);
  const view = new DataView(buffer);
  view.setBigUint64(0, 7n, true);
  view.setBigInt64(8, 123456n, true);
  view.setFloat32(16, 0.9, true);
  view.setUint32(20, GOSS_FACE_LANDMARK_COUNT, true);
  view.setFloat32(24, 1.5, true); // first landmark x
  view.setFloat32(24 + GOSS_FACE_LANDMARK_COUNT * 3 * 4, 0.25, true); // first blendshape

  const r = parseFaceResult(buffer, 0);
  expect(r.frameSerial).toBe(7n);
  expect(r.timestampUs).toBe(123456n);
  expect(r.presence).toBeCloseTo(0.9, 5);
  expect(r.landmarkCount).toBe(GOSS_FACE_LANDMARK_COUNT);
  expect(r.landmarks.length).toBe(GOSS_FACE_LANDMARK_COUNT * 3);
  expect(r.landmarks[0]).toBeCloseTo(1.5, 5);
  expect(r.blendshapes.length).toBe(GOSS_FACE_BLENDSHAPE_COUNT);
  expect(r.blendshapes[0]).toBeCloseTo(0.25, 5);
});

test("parseFaceResult honors a non-zero result pointer", () => {
  const offset = 64;
  const size = offset + 24 + (GOSS_FACE_LANDMARK_COUNT * 3 + GOSS_FACE_BLENDSHAPE_COUNT) * 4;
  const buffer = new ArrayBuffer(size);
  const view = new DataView(buffer, offset);
  view.setUint32(20, GOSS_FACE_LANDMARK_COUNT, true);
  view.setFloat32(24, 2.0, true);
  const r = parseFaceResult(buffer, offset);
  expect(r.landmarkCount).toBe(GOSS_FACE_LANDMARK_COUNT);
  expect(r.landmarks[0]).toBeCloseTo(2.0, 5);
});

test("parseHandResult reads a hand out of the frozen layout", () => {
  const stride = 16 + GOSS_HAND_LANDMARK_COUNT * 3 * 4;
  const buffer = new ArrayBuffer(24 + 2 * stride);
  const view = new DataView(buffer);
  view.setBigUint64(0, 3n, true);
  view.setUint32(16, 1, true); // one hand
  const base = 24;
  view.setFloat32(base, 0.8, true); // presence
  view.setFloat32(base + 4, 0.95, true); // handedness
  view.setUint32(base + 8, 2, true); // gesture
  view.setFloat32(base + 12, 0.7, true); // gesture score
  view.setFloat32(base + 16, 4.5, true); // first landmark x

  const r = parseHandResult(buffer, 0);
  expect(r.frameSerial).toBe(3n);
  expect(r.handCount).toBe(1);
  expect(r.hands.length).toBe(1);
  expect(r.hands[0].presence).toBeCloseTo(0.8, 5);
  expect(r.hands[0].handedness).toBeCloseTo(0.95, 5);
  expect(r.hands[0].gesture).toBe(2);
  expect(r.hands[0].gestureScore).toBeCloseTo(0.7, 5);
  expect(r.hands[0].landmarks.length).toBe(GOSS_HAND_LANDMARK_COUNT * 3);
  expect(r.hands[0].landmarks[0]).toBeCloseTo(4.5, 5);
});

test("parseHandResult returns no hands for a zero count", () => {
  const stride = 16 + GOSS_HAND_LANDMARK_COUNT * 3 * 4;
  const buffer = new ArrayBuffer(24 + 2 * stride);
  const r = parseHandResult(buffer, 0);
  expect(r.handCount).toBe(0);
  expect(r.hands.length).toBe(0);
});

test("parsePetResult reads the frozen goss_pet_result layout", () => {
  const size = 48 + GOSS_PET_LANDMARK_COUNT * 4 * 4;
  const buffer = new ArrayBuffer(size);
  const view = new DataView(buffer);
  view.setBigUint64(0, 3n, true);
  view.setBigInt64(8, 999n, true);
  view.setFloat32(16, 0.75, true);
  view.setUint32(20, GOSS_PET_LANDMARK_COUNT, true);
  view.setUint32(24, 2, true); // dog
  view.setFloat32(32, 10, true); // box x
  view.setFloat32(44, 80, true); // box height
  view.setFloat32(48, 2.5, true); // first landmark x
  view.setFloat32(48 + GOSS_PET_LANDMARK_COUNT * 3 * 4, 0.6, true); // first presence

  const r = parsePetResult(buffer, 0);
  expect(r.frameSerial).toBe(3n);
  expect(r.timestampUs).toBe(999n);
  expect(r.presence).toBeCloseTo(0.75);
  expect(r.landmarkCount).toBe(GOSS_PET_LANDMARK_COUNT);
  expect(r.kind).toBe(2);
  expect(r.box[0]).toBe(10);
  expect(r.box[3]).toBe(80);
  expect(r.landmarks[0]).toBeCloseTo(2.5);
  expect(r.presences[0]).toBeCloseTo(0.6);
});

test("parsePetFaceResult reads the frozen goss_pet_face_result layout", () => {
  const buffer = new ArrayBuffer(432);
  const view = new DataView(buffer);
  view.setBigUint64(0, 9n, true);
  view.setUint32(16, 2, true); // dog
  view.setUint32(20, 46, true);
  view.setFloat32(28, 0.4, true); // expression
  view.setFloat32(32, 5, true); // box x
  view.setFloat32(48, 7.5, true); // first point x
  const r = parsePetFaceResult(buffer, 0);
  expect(r.frameSerial).toBe(9n);
  expect(r.kind).toBe(2);
  expect(r.pointCount).toBe(46);
  expect(r.expression).toBeCloseTo(0.4);
  expect(r.box[0]).toBe(5);
  expect(r.points[0]).toBeCloseTo(7.5);
});

test("parseObjectResult reads the frozen goss_object_result layout", () => {
  const buffer = new ArrayBuffer(280);
  const view = new DataView(buffer);
  view.setBigUint64(0, 5n, true);
  view.setBigInt64(8, 777n, true);
  view.setUint32(16, 2, true);
  view.setUint32(24, 11, true); // first id
  view.setUint32(28, 17, true); // dog
  view.setFloat32(32, 0.9, true);
  view.setFloat32(40, 3, true); // box x
  view.setUint32(24 + 32, 12, true); // second id
  view.setUint32(24 + 36, 0, true); // person
  const r = parseObjectResult(buffer, 0);
  expect(r.frameSerial).toBe(5n);
  expect(r.objects.length).toBe(2);
  expect(r.objects[0].id).toBe(11);
  expect(r.objects[0].classIndex).toBe(17);
  expect(r.objects[0].score).toBeCloseTo(0.9);
  expect(r.objects[0].box[0]).toBe(3);
  expect(r.objects[1].id).toBe(12);
});

test("parsePoseResult reads the frozen goss_pose_result layout", () => {
  const buffer = new ArrayBuffer(688);
  const view = new DataView(buffer);
  view.setFloat32(16, 0.99, true); // presence
  view.setUint32(20, GOSS_POSE_LANDMARK_COUNT, true);
  view.setFloat32(24, 3.0, true); // first landmark x
  view.setFloat32(24 + GOSS_POSE_LANDMARK_COUNT * 3 * 4, 0.5, true); // first visibility
  view.setFloat32(24 + GOSS_POSE_LANDMARK_COUNT * 4 * 4, 0.6, true); // first presence

  const r = parsePoseResult(buffer, 0);
  expect(r.presence).toBeCloseTo(0.99, 5);
  expect(r.landmarkCount).toBe(GOSS_POSE_LANDMARK_COUNT);
  expect(r.landmarks.length).toBe(GOSS_POSE_LANDMARK_COUNT * 3);
  expect(r.landmarks[0]).toBeCloseTo(3.0, 5);
  expect(r.visibilities.length).toBe(GOSS_POSE_LANDMARK_COUNT);
  expect(r.visibilities[0]).toBeCloseTo(0.5, 5);
  expect(r.presences.length).toBe(GOSS_POSE_LANDMARK_COUNT);
  expect(r.presences[0]).toBeCloseTo(0.6, 5);
});
