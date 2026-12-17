// Runs the editing path in real headless Chrome and prints the in-page proof
// line. The wasm core comes from the build; nothing else is fetched, because
// the reel this proves is made of stills the page draws itself.

// The core this proves is the one `zig build wasm-emscripten` copies in
// beside the page, so there is no way to prove a stale binary.
const here = new URL(".", import.meta.url);
if (!(await Bun.file(new URL("gosslens_web.wasm", here)).exists())) {
  console.log("GOSSEDIT FAIL run zig build wasm-emscripten first");
  process.exit(1);
}

const port = 8934;
const server = Bun.spawn(["python3", "-m", "http.server", String(port)], {
  cwd: new URL(here).pathname,
  stdout: "ignore",
  stderr: "ignore",
});

const debugPort = 9335;
const chrome = Bun.spawn(
  [
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "--headless=new",
    "--no-sandbox",
    `--remote-debugging-port=${debugPort}`,
    `--user-data-dir=/tmp/gosslens-edit-${Date.now()}`,
    "about:blank",
  ],
  { stdout: "ignore", stderr: "ignore" },
);

async function devtools(): Promise<string> {
  for (let attempt = 0; attempt < 40; attempt += 1) {
    try {
      const targets = (await (await fetch(`http://127.0.0.1:${debugPort}/json`)).json()) as Array<{
        type: string;
        webSocketDebuggerUrl: string;
      }>;
      const page = targets.find((t) => t.type === "page");
      if (page) return page.webSocketDebuggerUrl;
    } catch {}
    await Bun.sleep(250);
  }
  throw new Error("devtools endpoint never came up");
}

const ws = new WebSocket(await devtools());
let nextId = 1;
const pending = new Map<number, (value: unknown) => void>();
ws.addEventListener("message", (event) => {
  const message = JSON.parse(String(event.data));
  if (message.id && pending.has(message.id)) {
    pending.get(message.id)!(message.result);
    pending.delete(message.id);
  }
});
function send(method: string, params: object = {}): Promise<unknown> {
  const id = nextId++;
  ws.send(JSON.stringify({ id, method, params }));
  return new Promise((resolve) => pending.set(id, resolve));
}

await new Promise((resolve) => ws.addEventListener("open", resolve));
await send("Page.enable");
await send("Page.navigate", { url: `http://localhost:${port}/edit.html` });

let title = "";
for (let waited = 0; waited < 90_000; waited += 1000) {
  await Bun.sleep(1000);
  const result = (await send("Runtime.evaluate", {
    expression: "document.title",
    returnByValue: true,
  })) as { result?: { value?: string } };
  title = result.result?.value ?? "";
  if (title.startsWith("GOSSEDIT PASS") || title.startsWith("GOSSEDIT FAIL")) break;
}

chrome.kill();
server.kill();
console.log(title || "GOSSEDIT FAIL no proof line");
process.exit(title.startsWith("GOSSEDIT PASS") ? 0 : 1);
