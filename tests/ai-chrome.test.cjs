const assert = require("node:assert/strict");
const { execFile } = require("node:child_process");
const { once } = require("node:events");
const fs = require("node:fs");
const http = require("node:http");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { promisify } = require("node:util");
const { startLazyProxy } = require("../ai/chrome/devtools.cjs");

const run = promisify(execFile);

function fixture(t) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "ai-chrome-")));
  t.after(() => fs.rmSync(root, { force: true, recursive: true }));
  const env = {
    HOME: root,
    PATH: [root, path.dirname(process.execPath), "/usr/bin", "/bin"].join(path.delimiter),
    AI_CHROME_BIN: path.join(root, "no-browser"),
    GIT_CONFIG_NOSYSTEM: "1",
  };
  const exec = (command, ...args) => run(command, args, { cwd: root, env, timeout: 5000 });
  async function helper(name, ...args) {
    const { stdout } = await exec(path.join(__dirname, "../bin", name), ...args);
    return JSON.parse(stdout);
  }
  return {
    root, env, exec,
    chrome: (...args) => helper("ai-chrome", ...args),
    session: (...args) => helper("ai-window", ...args),
  };
}

async function serve(t, handle) {
  const server = http.createServer(handle);
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => server.close());
  return server.address().port;
}

test("status is read-only and distinguishes linked worktrees unless sharing is requested", async (t) => {
  const { root, env, exec, chrome } = fixture(t);
  const initial = await chrome("status");
  assert.equal(initial.running, false);
  assert.equal(initial.workspace, root);
  assert.deepEqual(fs.readdirSync(root), []);
  await exec("git", "init", "-q");
  await exec("git", "-c", "user.name=Test", "-c", "user.email=test@example.com",
    "commit", "-qm", "Initial", "--allow-empty");
  await exec("git", "worktree", "add", "--detach", "linked");
  env.AI_CHROME_WORKSPACE = path.join(root, "linked", "src");
  fs.mkdirSync(env.AI_CHROME_WORKSPACE);
  const linked = await chrome("status");
  assert.equal(linked.workspace, path.join(root, "linked"));
  assert.notEqual(linked.profile, initial.profile);
  env.AI_CHROME_PROFILE_SCOPE = "repository";
  assert.equal((await chrome("status")).profile, initial.profile);
  await exec("git", "init", "-q", "other");
  env.AI_CHROME_WORKSPACE = path.join(root, "other");
  assert.notEqual((await chrome("status")).profile, initial.profile);
  env.AI_CHROME_PROFILE_SCOPE = "typo";
  await assert.rejects(chrome("status"), /AI_CHROME_PROFILE_SCOPE/);
});

test("session IDs are stable and explicit names take precedence", async (t) => {
  const { env, session } = fixture(t);
  const first = await session("--status");
  assert.equal(first.session, `shell-${process.pid}`);
  assert.deepEqual(await session("--status"), first);
  env.CODEX_THREAD_ID = "thread";
  assert.equal((await session("--status")).session, "thread");
  assert.equal((await session("--session=manual", "--status")).session, "manual");
  await assert.rejects(session("--status", "--close"), /Choose one/);
  await assert.rejects(session("--open="), /requires a value/);
});

test("a session cannot close a different session with a similar cache name", async (t) => {
  const { root, session } = fixture(t);
  const { profile_key } = await session("--status");
  const dir = path.join(root, ".cache/ai-windows", profile_key);
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(dir, "a_b.json");
  fs.writeFileSync(file, JSON.stringify({ session: "a/b", marker: "legacy" }));
  assert.equal((await session("--session", "a/b", "--status")).marker, "legacy");
  await session("--session", "a_b", "--close");
  assert.equal(fs.existsSync(file), true);
});

test("only the exact local browser endpoint matches the recorded profile", async (t) => {
  const { chrome } = fixture(t);
  const { profile } = await chrome("status");
  fs.mkdirSync(profile, { recursive: true });
  let socket;
  const port = await serve(t, (req, res) => {
    res.end(JSON.stringify(req.url === "/json/version"
      ? { webSocketDebuggerUrl: socket }
      : [{ type: "page" }, { type: "worker" }]));
  });
  const active = path.join(profile, "DevToolsActivePort");
  const browser = "/devtools/browser/test";
  fs.writeFileSync(active, `${port}\n${browser}`);
  socket = `ws://localhost.invalid:${port}${browser}`;
  assert.equal((await chrome("status")).running, false);
  socket = `ws://127.0.0.1:${port}${browser}`;
  assert.equal((await chrome("status")).pages, 1);
  socket += "-other";
  assert.equal((await chrome("status")).running, false);
  fs.writeFileSync(active, `${port}x\n${browser}-other`);
  assert.equal((await chrome("status")).running, false);
});

test("the installed MCP server starts without touching Chrome", async (t) => {
  const { root, chrome } = fixture(t);
  fs.writeFileSync(path.join(root, "chrome-devtools-mcp"),
    '#!/usr/bin/env node\nconsole.log(JSON.stringify(process.argv.slice(2)))\n', { mode: 0o755 });
  const args = await chrome("mcp");
  assert.match(args[args.indexOf("--browserUrl") + 1], /^http:\/\/127\.0\.0\.1:\d+$/);
  for (const flag of ["--pageIdRouting", "--backgroundNewPages", "--redact-network-headers", "--idleTimeout=10m"]) {
    assert.ok(args.includes(flag));
  }
  assert.equal(fs.existsSync(path.join(root, ".local/share/ai-chrome/profiles")), false);
});

test("the proxy waits for a connection, retries failed startup and forwards to Chrome", async (t) => {
  const port = await serve(t, (req, res) => res.end(req.url));
  let attempts = 0;
  const proxy = await startLazyProxy(async () => {
    if (++attempts === 1) throw new Error("test startup failure");
    return { version: { port } };
  });
  t.after(() => proxy.close());
  assert.equal(attempts, 0);
  assert.equal(proxy.address().address, "127.0.0.1");
  const url = `http://127.0.0.1:${proxy.address().port}/json/version`;
  assert.equal((await fetch(url)).status, 503);
  assert.equal(await (await fetch(url, { headers: { connection: "close" } })).text(), "/json/version");
  assert.equal(attempts, 2);
});

test("the CLI daemon is reused until Chrome changes its port", async (t) => {
  const { root, chrome } = fixture(t);
  const { profile } = await chrome("status");
  fs.mkdirSync(profile, { recursive: true });
  const commands = path.join(root, "commands");
  const script = `#!/bin/sh
echo "$*" >> commands
case "$1" in
  status) echo 'daemon is running.' ;;
  start) exit 0 ;;
  stop) exit 0 ;;
  list_pages) echo '"page-1"' ;;
  *) printf '"%s"\\n' "$CHROME_DEVTOOLS_SESSION_ID" ;;
esac
`;
  fs.writeFileSync(path.join(root, "chrome-devtools"), script, { mode: 0o755 });
  fs.writeFileSync(path.join(root, "chrome-devtools-mcp"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
  async function connect() {
    const port = await serve(t, (req, res) => {
      res.end(JSON.stringify(req.url === "/json/version"
        ? { webSocketDebuggerUrl: `ws://127.0.0.1:${port}/devtools/browser/test` }
        : [{ type: "page" }]));
    });
    fs.writeFileSync(path.join(profile, "DevToolsActivePort"), `${port}\n/devtools/browser/test`);
    return port;
  }
  const first = await connect();
  const id = await chrome("cli", "list_pages");
  assert.equal(id, "page-1");
  assert.equal(await chrome("cli", "list_pages"), id);
  const second = await connect();
  assert.equal(await chrome("cli", "list_pages"), id);
  const commandLines = fs.readFileSync(commands, "utf8").split("\n");
  const starts = commandLines.filter((line) => line.startsWith("start "));
  assert.equal(commandLines.filter((line) => line.startsWith("stop ")).length, 0);
  assert.equal(starts.length, 2);
  const sessionId = starts[0].match(/--sessionId ([0-9a-f]{32})/)[1];
  for (const [index, port] of [first, second].entries()) {
    assert.ok(starts[index].includes(`--sessionId ${sessionId} --browserUrl http://127.0.0.1:${port} `));
    assert.ok(starts[index].includes("--backgroundNewPages"));
  }
});

test("task cleanup ignores unrelated pages and a repurposed marker tab", async (t) => {
  const { root } = fixture(t);
  const browser = require("../ai/chrome/browser.cjs");
  const pages = [];
  const closed = [];
  t.mock.method(browser, "ensureAll", async () => ({ version: { port: 1 } }));
  t.mock.method(browser, "fetchVersion", async () => ({ port: 1 }));
  t.mock.method(browser, "fetchPages", async () => pages);
  t.mock.method(browser, "withCdp", async (_, callback) => callback(async (method, params) => {
    if (method === "Target.createTarget") {
      assert.equal(params.background, true);
      const id = String(pages.length);
      pages.push({ id, url: params.url });
      return { targetId: id };
    }
    if (method === "Browser.getWindowForTarget") return { windowId: 1 };
    assert.equal(method, "Target.closeTarget");
    closed.push(params.targetId);
  }));
  const { runSession } = require("../ai/chrome/sessions.cjs");
  const session = (...args) => runSession({ cacheDir: root, key: "test" }, ["--session", "one", ...args]);
  const first = await session("--open", "https://example.test");
  pages[0].url = `https://example.test/${first.marker}`;
  const second = await session("--open", "https://example.test/second");
  assert.notEqual(first.marker, second.marker);
  await session("--close");
  assert.deepEqual(closed, [first.tab_id, second.target_id, second.tab_id]);
  closed.length = 0;
  const tabs = await Promise.all([1, 2, 3].map((id) => session("--open", `https://example.test/${id}`)));
  assert.equal(new Set(tabs.map((tab) => tab.marker)).size, 1);
  await session("--close");
  assert.deepEqual(new Set(closed), new Set([tabs[0].target_id, ...tabs.map((tab) => tab.tab_id)]));
});

test("concurrent startup creates a single initial window", async (t) => {
  const { root } = fixture(t);
  const pages = [];
  const port = await serve(t, (req, res) => {
    res.end(JSON.stringify(req.url === "/json/version"
      ? { webSocketDebuggerUrl: `ws://127.0.0.1:${port}/devtools/browser/test` }
      : pages));
  });
  const activePortPath = path.join(root, "DevToolsActivePort");
  fs.writeFileSync(activePortPath, `${port}\n/devtools/browser/test`);
  const context = {
    stateDir: root, lockPath: path.join(root, "launch.lock"), activePortPath,
    metaPath: path.join(root, "meta.json"),
  };
  const original = global.WebSocket;
  t.after(() => { global.WebSocket = original; });
  global.WebSocket = class extends EventTarget {
    static OPEN = 1;
    readyState = 1;
    constructor() {
      super();
      queueMicrotask(() => this.dispatchEvent(new Event("open")));
    }
    send(data) {
      const { id, method } = JSON.parse(data);
      assert.equal(method, "Target.createTarget");
      setTimeout(() => {
        const targetId = String(pages.length);
        pages.push({ type: "page", id: targetId });
        const data = JSON.stringify({ id, result: { targetId } });
        this.dispatchEvent(Object.assign(new Event("message"), { data }));
      }, 50);
    }
    close() {}
  };
  const { ensureAll } = require("../ai/chrome/browser.cjs");
  const results = await Promise.all(Array.from({ length: 5 }, () => ensureAll(context)));
  assert.equal(results.filter((result) => result.windowCreated).length, 1);
  assert.equal(pages.length, 1);
});
