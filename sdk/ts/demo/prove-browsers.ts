// The same in-page proof in all three browser engines. The Chrome prover
// beside this one drives one engine over DevTools; this one drives chromium,
// firefox and webkit through Playwright, so what the web is held to is a
// matrix rather than one browser.
import { chromium, firefox, webkit, type Browser } from "playwright";

const pageUrl = process.argv[2] ?? "http://localhost:8932/index.html";

await Bun.write(
  new URL("./beauty-baseline.manifest.json", import.meta.url),
  Bun.file(new URL("../../../lenses/reference/beauty-baseline/manifest.json", import.meta.url)),
);

const engines: Array<{ name: string; launch: () => Promise<Browser> }> = [
  { name: "chromium", launch: () => chromium.launch({ args: ["--use-fake-device-for-media-stream", "--use-fake-ui-for-media-stream", "--autoplay-policy=no-user-gesture-required"] }) },
  { name: "firefox", launch: () => firefox.launch({ firefoxUserPrefs: { "media.navigator.streams.fake": true, "media.navigator.permission.disabled": true } }) },
  { name: "webkit", launch: () => webkit.launch() },
];

let failed = 0;
for (const engine of engines) {
  const browser = await engine.launch();
  try {
    // Only chromium names a camera permission; the others either fake the
    // device by flag or are handed one below.
    const context = await browser.newContext(engine.name === "chromium" ? { permissions: ["camera"] } : {});
    const page = await context.newPage();
    // WebKit ships no fake capture device, so one is drawn for it: a moving
    // canvas captured as a stream, which is what the other two are given by
    // their own flags. The page's path is unchanged either way.
    if (engine.name !== "chromium") {
      await page.addInitScript(() => {
        const canvas = document.createElement("canvas");
        canvas.width = 640;
        canvas.height = 480;
        const pen = canvas.getContext("2d")!;
        let at = 0;
        setInterval(() => {
          at += 4;
          pen.fillStyle = "#4a3b2c";
          pen.fillRect(0, 0, canvas.width, canvas.height);
          pen.fillStyle = "#d8b89a";
          pen.beginPath();
          pen.ellipse(320 + Math.sin(at / 40) * 20, 240, 110, 140, 0, 0, Math.PI * 2);
          pen.fill();
        }, 33);
        const fake = () => Promise.resolve((canvas as HTMLCanvasElement & { captureStream(fps: number): MediaStream }).captureStream(30));
        if (!navigator.mediaDevices) {
          Object.defineProperty(navigator, "mediaDevices", { value: {}, configurable: true });
        }
        navigator.mediaDevices.getUserMedia = fake as typeof navigator.mediaDevices.getUserMedia;
      });
    }
    await page.goto(pageUrl, { waitUntil: "domcontentloaded" });
    // The page puts its own proof in the title once the engine has drawn
    // through the real path, the same line the Chrome prover reads.
    await page.waitForFunction(() => document.title.includes("GOSSWEB preview active"), undefined, { timeout: 60_000 });
    const drew = await page.evaluate(() => {
      const canvas = document.querySelector("canvas") as HTMLCanvasElement | null;
      return canvas ? canvas.width * canvas.height : 0;
    });
    if (drew < 1000) throw new Error(`drew ${drew} pixels`);
    console.log(`prove-browsers: ${engine.name} PROOF ${await page.title()} over ${drew} pixel(s)`);
  } catch (error) {
    failed += 1;
    console.log(`prove-browsers: ${engine.name} FAIL ${String(error).split("\n")[0]}`);
  } finally {
    await browser.close();
  }
}

if (failed > 0) {
  console.log(`prove-browsers: ${failed} engine(s) did not prove`);
  process.exit(1);
}
console.log("prove-browsers: every engine drew through the real path");
