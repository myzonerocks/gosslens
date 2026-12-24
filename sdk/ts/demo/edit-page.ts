// Runs the editing path in a real browser: stills imported, a reel planned,
// opened as a project and paced for export, all over the wasm core. The page
// title carries the result, the channel edit-prove.ts reads.

import { Gosslens, GossEngine } from "../src/index";

async function run(): Promise<string> {
  const canvas = document.createElement("canvas");
  canvas.width = 64;
  canvas.height = 64;
  document.body.appendChild(canvas);
  const core = await Gosslens.load(canvas, "./gosslens_web.js");
  const engine = GossEngine.create(core);

  const autocut = engine.openAutoCut();
  if (!autocut) return "no automatic edit opened";

  // Eight stills, each its own colour, which is what a person hands a
  // template when they pick a day's photographs.
  const side = 64;
  for (let index = 0; index < 8; index += 1) {
    const rgba = new Uint8Array(side * side * 4);
    for (let pixel = 0; pixel < side * side; pixel += 1) {
      rgba[pixel * 4] = 40 + ((index * 50) % 200);
      rgba[pixel * 4 + 1] = 90 + (pixel % 64);
      rgba[pixel * 4 + 2] = 200 - ((index * 40) % 160);
      rgba[pixel * 4 + 3] = 255;
    }
    if (autocut.addPhoto(rgba, side, side) < 0) return `still ${index} was refused`;
  }

  const plan = autocut.plan();
  if (!plan || plan.durationUs <= 0n) return "the reel would not plan";

  const project = engine.projectFromAutoCut(autocut.handle);
  if (project === null) return "the reel would not open as a project";
  const tracks = engine.projectTrackCount(project);
  if (!tracks || tracks < 1) return "the project carries no track";

  const walk = engine.projectExportWalk(project, 30000n, 1001n, 48000n);
  if (!walk || walk.frames <= 0n) return "the export walked no frame";

  const written = engine.projectToOtio(project);
  if (!written || written.json.length < 32) return "the project wrote no document";
  const read = engine.projectFromOtio(written.json);
  if (read === null) return "the document would not read back";

  return `PASS reel ${plan.durationUs}us over ${tracks} track(s), export ${walk.frames} frame(s) and ${walk.samples} sample(s), document ${written.json.length} bytes read back`;
}

run()
  .then((line) => {
    document.title = line.startsWith("PASS") ? `GOSSEDIT ${line}` : `GOSSEDIT FAIL ${line}`;
  })
  .catch((error: unknown) => {
    document.title = `GOSSEDIT FAIL ${String(error)}`;
  });
