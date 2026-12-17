const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { setTimeout: sleep } = require("node:timers/promises");
const lifecycle = require("../ai/chrome/lifecycle.cjs");

function fixture(t) {
  const stateDir = fs.mkdtempSync(path.join(os.tmpdir(), "ai-chrome-lifecycle-"));
  t.after(() => fs.rmSync(stateDir, { recursive: true, force: true }));
  return {
    stateDir,
    cacheDir: path.join(stateDir, "sessions"),
    key: "test-profile",
    windowPath: path.join(stateDir, "window.json"),
  };
}

function readOwners(context) {
  return JSON.parse(fs.readFileSync(path.join(context.stateDir, "lifecycle.json"), "utf8")).owners;
}

function startOwner(context) {
  const source = [
    'const { registerOwner, setOwnerActive } = require(process.argv[1]);',
    `const context = JSON.parse(${JSON.stringify(JSON.stringify(context))});`,
    'registerOwner(context, "mcp").then(async (id) => {',
    'await setOwnerActive(context, id, true);',
    'process.stdout.write(String(process.pid) + "\\n");',
    'setInterval(() => {}, 1000);',
    '});',
  ].join("");
  return spawn(process.execPath, ["-e", source, path.join(__dirname, "../ai/chrome/lifecycle.cjs")], {
    stdio: ["ignore", "pipe", "inherit"],
  });
}

function waitForLine(child) {
  return new Promise((resolve, reject) => {
    let output = "";
    child.stdout.on("data", (chunk) => {
      output += chunk;
      const newline = output.indexOf("\n");
      if (newline >= 0) resolve(Number(output.slice(0, newline)));
    });
    child.once("error", reject);
    child.once("exit", (code) => reject(new Error(`owner exited with ${code}`)));
  });
}

test("parallel owners are serialized and crashed owners are pruned", async (t) => {
  const context = fixture(t);
  const children = Array.from({ length: 4 }, () => startOwner(context));
  const pids = await Promise.all(children.map(waitForLine));
  assert.equal(readOwners(context).length, 4);
  children[1].kill("SIGKILL");
  await new Promise((resolve) => children[1].once("exit", resolve));
  const parentOwner = await lifecycle.registerOwner(context, "operation");
  const owners = readOwners(context);
  assert.equal(owners.length, 4);
  assert.equal(owners.some((owner) => owner.pid === pids[1]), false);
  await lifecycle.releaseOwner(context, parentOwner);
  for (const [index, child] of children.entries()) {
    if (index !== 1) child.kill("SIGTERM");
  }
  await Promise.all(children.filter((_, index) => index !== 1).map((child) => new Promise((resolve) => child.once("exit", resolve))));
  const replacement = await lifecycle.registerOwner(context, "operation");
  assert.deepEqual(readOwners(context).map((owner) => owner.id), [replacement]);
  await lifecycle.releaseOwner(context, replacement);
});

test("last-user cleanup holds the registry lock against a new connection", async (t) => {
  const context = fixture(t);
  const browser = require("../ai/chrome/browser.cjs");
  const sessions = require("../ai/chrome/sessions.cjs");
  const devtools = require("../ai/chrome/devtools.cjs");
  const binary = t.mock.method(devtools, "devToolsBinary", () => { throw new Error("not installed in fixture"); });
  t.mock.method(sessions, "hasOwnedSessions", () => false);
  t.mock.method(browser, "fetchVersion", async () => ({ port: 43210 }));
  t.mock.method(browser, "fetchPageIds", async () => []);
  t.mock.method(browser, "closeInfrastructureTarget", async () => false);
  let enterCleanup;
  let finishCleanup;
  const entered = new Promise((resolve) => { enterCleanup = resolve; });
  const blocked = new Promise((resolve) => { finishCleanup = resolve; });
  t.mock.method(browser, "stopChrome", async () => {
    enterCleanup();
    await blocked;
    return { stopped: true };
  });
  const ownerId = await lifecycle.registerOwner(context, "mcp");
  const cleanup = lifecycle.releaseOwner(context, ownerId, { immediate: true });
  await entered;
  let connected = false;
  const nextOwner = lifecycle.registerOwner(context, "cli").then((id) => {
    connected = true;
    return id;
  });
  await sleep(100);
  assert.equal(connected, false);
  finishCleanup();
  await cleanup;
  const nextOwnerId = await nextOwner;
  assert.equal(connected, true);
  await lifecycle.releaseOwner(context, nextOwnerId);
});

test("cleanup preserves task tabs and fails closed when page inspection fails", async (t) => {
  const context = fixture(t);
  const browser = require("../ai/chrome/browser.cjs");
  const sessions = require("../ai/chrome/sessions.cjs");
  const devtools = require("../ai/chrome/devtools.cjs");
  const binary = t.mock.method(devtools, "devToolsBinary", () => { throw new Error("not installed in fixture"); });
  t.mock.method(browser, "fetchVersion", async () => ({ port: 43210 }));
  t.mock.method(browser, "closeInfrastructureTarget", async () => false);
  const stop = t.mock.method(browser, "stopChrome", async () => ({ stopped: true }));
  let protectedSession = true;
  let pageInspectionFails = false;
  t.mock.method(sessions, "hasOwnedSessions", () => protectedSession);
  t.mock.method(browser, "fetchPageIds", async () => {
    if (pageInspectionFails) throw new Error("unavailable");
    return ["owned"];
  });
  const firstOwner = await lifecycle.registerOwner(context, "mcp");
  await lifecycle.releaseOwner(context, firstOwner, { immediate: true });
  assert.equal(stop.mock.callCount(), 0);
  assert.equal(binary.mock.callCount(), 0);
  const secondOwner = await lifecycle.registerOwner(context, "mcp");
  protectedSession = false;
  pageInspectionFails = true;
  const result = await lifecycle.releaseOwner(context, secondOwner, { immediate: true });
  assert.equal(result.cleaned, false);
  assert.equal(stop.mock.callCount(), 0);
  assert.equal(binary.mock.callCount(), 0);
});

test("only cached task targets that still exist protect the profile", (t) => {
  const context = fixture(t);
  fs.mkdirSync(context.cacheDir, { recursive: true });
  fs.writeFileSync(path.join(context.cacheDir, "task.json"), JSON.stringify({
    session: "task",
    profile_key: context.key,
    target_id: "marker",
    opened_targets: ["task-page"],
  }));
  const { hasOwnedSessions } = require("../ai/chrome/sessions.cjs");
  assert.equal(hasOwnedSessions(context, ["task-page"]), true);
  assert.equal(hasOwnedSessions(context, ["unrelated"]), false);
});

test("infrastructure cleanup leaves a navigated blank target alone", async (t) => {
  const context = fixture(t);
  context.windowPath = path.join(context.stateDir, "window.json");
  fs.writeFileSync(context.windowPath, JSON.stringify({ port: 43210, target_id: "owned-blank" }));
  const browser = require("../ai/chrome/browser.cjs");
  t.mock.method(global, "fetch", async () => ({ ok: true, json: async () => [{ id: "owned-blank", url: "https://example.test/" }] }));
  const closedBlank = await browser.closeInfrastructureTarget(context, 43210);
  assert.equal(closedBlank, false);
  assert.equal(fs.existsSync(context.windowPath), false);
});

test("idle reaping waits while an MCP owner has recent activity", async (t) => {
  const context = fixture(t);
  const browser = require("../ai/chrome/browser.cjs");
  const version = t.mock.method(browser, "fetchVersion", async () => ({ port: 43210 }));
  const ownerId = await lifecycle.registerOwner(context, "mcp");
  const result = await lifecycle.reapProfile(context, 43210);
  assert.deepEqual(result, { cleaned: false });
  assert.equal(version.mock.callCount(), 0);
  await lifecycle.releaseOwner(context, ownerId);
});

test("the reaper exits once Chrome has already stopped", async (t) => {
  const context = fixture(t);
  const browser = require("../ai/chrome/browser.cjs");
  const devtools = require("../ai/chrome/devtools.cjs");
  t.mock.method(browser, "fetchVersion", async () => null);
  t.mock.method(devtools, "devToolsBinary", () => { throw new Error("not installed in fixture"); });
  const result = await lifecycle.reapProfile(context, 43210);
  assert.deepEqual(result, { cleaned: true, stopped: false });
});
