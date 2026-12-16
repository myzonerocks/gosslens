// The benchmark slice through the web surface: check the package the author
// signed, build the reel from a person's own stills, read it back as a project
// and pace the export. The same calls the native SDKs make.

import type { GossEngine } from "../src/index";

export interface PaperMemoriesResult {
  packageVerified: boolean;
  cuts: number;
  durationUs: bigint;
  tracks: number;
  frames: bigint;
}

/** One still of a flat colour, which is what an example has instead of a
 * person's own photographs. */
export function still(width: number, height: number, red: number, green: number, blue: number): Uint8Array {
  const out = new Uint8Array(width * height * 4);
  for (let pixel = 0; pixel < width * height; pixel += 1) {
    out[pixel * 4 + 0] = red;
    out[pixel * 4 + 1] = green;
    out[pixel * 4 + 2] = blue;
    out[pixel * 4 + 3] = 255;
  }
  return out;
}

export function runPaperMemories(
  engine: GossEngine,
  stills: Uint8Array[],
  width: number,
  height: number,
  archive?: Uint8Array,
  publicKey?: Uint8Array,
  signature?: Uint8Array,
): PaperMemoriesResult | null {
  const autocut = engine.openAutoCut();
  if (autocut === null) return null;
  try {
    let packageVerified = false;
    if (archive && publicKey && signature) {
      packageVerified = autocut.verifyPackage(archive, publicKey, signature);
      if (!packageVerified) return null;
    }

    for (const picture of stills) {
      if (autocut.addPhoto(picture, width, height) < 0) return null;
    }
    const plan = autocut.plan();
    if (plan === null) return null;
    const project = engine.projectFromAutoCut(autocut.handle, "item");
    if (project === null) return null;
    try {
      const tracks = engine.projectTrackCount(project);
      const walk = engine.projectExportWalk(project, 30000n, 1001n, 48000n);
      if (walk === null) return null;
      return { packageVerified, cuts: plan.cutCount, durationUs: plan.durationUs, tracks, frames: walk.frames };
    } finally {
      engine.closeProject(project);
    }
  } finally {
    autocut.close();
  }
}
