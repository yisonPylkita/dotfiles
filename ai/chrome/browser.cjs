const { spawn, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const net = require("node:net");
const path = require("node:path");
const { setTimeout: sleep } = require("node:timers/promises");
const { withLock } = require("./lock.cjs");
const { writeContextMeta } = require("./profile.cjs");
const { registerOwner, releaseOwner, startReaper } = require("./lifecycle.cjs");

function parsePort(raw) {
  const value = Number(raw);
  if (!/^\d+$/.test(raw) || !Number.isInteger(value) || value < 1 || value > 65535) {
    throw new Error(`Invalid AI_CHROME_PORT: ${raw}`);
  }
  return value;
}

const portSetting = process.env.AI_CHROME_PORT
  ? parsePort(process.env.AI_CHROME_PORT)
  : 0;

const START_URL = "about:blank";

function findOnPath(name) {
  for (const directory of (process.env.PATH || "").split(path.delimiter)) {
    if (!directory) {
      continue;
    }
    const candidate = path.join(directory, name);
    try {
      fs.accessSync(candidate, fs.constants.X_OK);
      return candidate;
    } catch {}
  }
  return null;
}

function chromeBinary() {
  if (process.env.AI_CHROME_BIN) {
    return process.env.AI_CHROME_BIN;
  }
  if (process.platform === "darwin") {
    return "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
  }
  for (const name of [
    "google-chrome",
    "google-chrome-stable",
    "chromium",
    "chromium-browser",
  ]) {
    const found = findOnPath(name);
    if (found) {
      return found;
    }
  }
  throw new Error("Google Chrome was not found; set AI_CHROME_BIN");
}

async function fetchJson(url, timeoutMs) {
  const response = await fetch(url, { redirect: "error", signal: AbortSignal.timeout(timeoutMs) });
  if (!response.ok) {
    throw new Error(`HTTP ${response.status}`);
  }
  return await response.json();
}

function readActivePort(context) {
  try {
    const content = fs.readFileSync(context.activePortPath, "utf8");
    const lines = content
      .split("\n")
      .map((line) => line.trim())
      .filter(Boolean);
    if (lines.length < 2) {
      return null;
    }
    const port = parsePort(lines[0]);
    const wsPath = lines[1];
    if (!wsPath.startsWith("/devtools/browser/")) {
      return null;
    }
    return { port, wsPath };
  } catch {
    return null;
  }
}

async function fetchVersion(context, timeoutMs = 800) {
  const active = readActivePort(context);
  if (!active) {
    return null;
  }
  const endpoint = `http://127.0.0.1:${active.port}`;
  try {
    const version = await fetchJson(`${endpoint}/json/version`, timeoutMs);
    if (!version || !version.webSocketDebuggerUrl) {
      return null;
    }
    if (version.webSocketDebuggerUrl !== `ws://127.0.0.1:${active.port}${active.wsPath}`) {
      return null;
    }
    return { ...version, port: active.port, endpoint, wsPath: active.wsPath };
  } catch {
    return null;
  }
}

async function fetchPages(port) {
  const targets = await fetchJson(`http://127.0.0.1:${port}/json/list`, 3000);
  return targets.filter((target) => target.type === "page");
}

async function fetchPageIds(port) {
  const targets = await fetchJson(`http://127.0.0.1:${port}/json/list`, 3000);
  return targets.filter((target) => target.type === "page").map((target) => target.id);
}

async function withCdp(context, callback) {
  const version = await fetchVersion(context, 2000);
  if (!version) {
    throw new Error(
      `Agent Chrome for ${context.key} is not reachable (${context.userDataDir})`
    );
  }
  const socket = new WebSocket(version.webSocketDebuggerUrl);
  let nextId = 1;
  const pending = new Map();
  const rejectPending = () => {
    for (const entry of pending.values()) {
      entry.reject(new Error("CDP connection closed"));
    }
    pending.clear();
  };
  socket.addEventListener("close", rejectPending);
  socket.addEventListener("message", (event) => {
    let message;
    try {
      message = JSON.parse(event.data);
    } catch {
      return;
    }
    if (message.id === undefined || !pending.has(message.id)) {
      return;
    }
    const entry = pending.get(message.id);
    pending.delete(message.id);
    if (message.error) {
      entry.reject(new Error(message.error.message || "CDP error"));
    } else {
      entry.resolve(message.result);
    }
  });
  await new Promise((resolve, reject) => {
    socket.addEventListener("open", resolve, { once: true });
    socket.addEventListener(
      "error",
      () => reject(new Error(`Could not connect to agent Chrome at ${version.endpoint}`)),
      { once: true }
    );
  });
  const send = (method, params = {}) =>
    new Promise((resolve, reject) => {
      if (socket.readyState !== WebSocket.OPEN) {
        reject(new Error("CDP connection closed"));
        return;
      }
      const id = nextId;
      nextId += 1;
      pending.set(id, { resolve, reject });
      socket.send(JSON.stringify({ id, method, params }));
    });
  try {
    return await callback(send);
  } finally {
    rejectPending();
    socket.close();
  }
}

function portIsOpen(port) {
  return new Promise((resolve) => {
    const client = net.connect({ host: "127.0.0.1", port });
    const finish = (value) => {
      client.destroy();
      resolve(value);
    };
    client.setTimeout(500, () => finish(false));
    client.once("connect", () => finish(true));
    client.once("error", () => finish(false));
  });
}

async function waitForVersion(context, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const version = await fetchVersion(context, 500);
    if (version) {
      return version;
    }
    await sleep(150);
  }
  return null;
}

function logTail(context) {
  try {
    const content = fs.readFileSync(context.logPath, "utf8");
    return content.slice(-600).trim();
  } catch {
    return "";
  }
}

async function ensureChrome(context) {
  let version = await fetchVersion(context, 500);
  if (version) {
    return { started: false, version };
  }
  if (portSetting !== 0 && (await portIsOpen(portSetting))) {
    throw new Error(
      `Port ${portSetting} is already in use by another process; unset AI_CHROME_PORT to use a free port`
    );
  }
  const binary = chromeBinary();
  try {
    fs.accessSync(binary, fs.constants.X_OK);
  } catch {
    throw new Error(`Google Chrome was not found at ${binary}; set AI_CHROME_BIN`);
  }
  fs.mkdirSync(context.userDataDir, { recursive: true, mode: 0o700 });
  try {
    fs.rmSync(context.activePortPath, { force: true });
  } catch {}
  const logFd = fs.openSync(context.logPath, "a", 0o600);
  const child = spawn(
    binary,
    [
      `--user-data-dir=${context.userDataDir}`,
      `--remote-debugging-port=${portSetting}`,
      "--no-first-run",
      "--no-default-browser-check",
      "--no-startup-window",
    ],
    { detached: true, stdio: ["ignore", logFd, logFd] }
  );
  child.unref();
  fs.closeSync(logFd);
  version = await waitForVersion(context, 20000);
  if (!version) {
    const tail = logTail(context);
    throw new Error(
      `Agent Chrome for ${context.key} did not open its debugging port` +
        (tail ? ` (log: ${tail})` : ` (log: ${context.logPath})`)
    );
  }
  return { started: true, version };
}

async function ensureWindow(context, version) {
  const pages = await fetchPages(version.port);
  if (pages.length > 0) {
    return { created: false, pages };
  }
  const target = await withCdp(context, async (send) => {
    return await send("Target.createTarget", {
      url: START_URL,
      newWindow: true,
      background: true,
    });
  });
  for (let attempt = 0; attempt < 20; attempt += 1) {
    await sleep(100);
    const updated = await fetchPages(version.port);
    if (updated.some((page) => page.id === target.targetId)) {
      return { created: true, pages: updated, targetId: target.targetId };
    }
  }
  return {
    created: true,
    pages: await fetchPages(version.port),
    targetId: target.targetId,
  };
}

async function ensureAll(context) {
  const lifecycleEnabled = context.lifecycleEnabled === true;
  const ownerId = lifecycleEnabled ? await registerOwner(context, "operation") : null;
  try {
    const result = await withLock(context.lockPath, async () => {
      const chrome = await ensureChrome(context);
      const window = await ensureWindow(context, chrome.version);
      const windowPath = context.windowPath || path.join(context.stateDir, "window.json");
      if (window.targetId) {
        fs.mkdirSync(context.stateDir, { recursive: true, mode: 0o700 });
        fs.writeFileSync(windowPath, `${JSON.stringify({ port: chrome.version.port, target_id: window.targetId })}\n`, { mode: 0o600 });
      } else {
        try {
          const current = JSON.parse(fs.readFileSync(windowPath, "utf8"));
          if (current.port !== chrome.version.port) fs.rmSync(windowPath, { force: true });
        } catch {}
      }
      writeContextMeta(context);
      return {
        started: chrome.started,
        windowCreated: window.created,
        pages: window.pages.length,
        version: chrome.version,
      };
    });
    if (lifecycleEnabled) await startReaper(context, result.version.port);
    return result;
  } finally {
    if (ownerId) await releaseOwner(context, ownerId);
  }
}

async function closeInfrastructureTarget(context, port) {
  const windowPath = context.windowPath || path.join(context.stateDir, "window.json");
  let owned;
  try {
    owned = JSON.parse(fs.readFileSync(windowPath, "utf8"));
  } catch {
    return false;
  }
  if (owned.port !== port || !owned.target_id) return false;
  const pages = await fetchPages(port);
  const target = pages.find((page) => page.id === owned.target_id && page.url === START_URL);
  const exists = Boolean(target);
  if (exists) {
    await withCdp(context, async (send) => {
      await send("Target.closeTarget", { targetId: owned.target_id });
    });
  }
  fs.rmSync(windowPath, { force: true });
  return exists;
}

function agentChromePid(context) {
  const result = spawnSync("ps", ["-axww", "-o", "pid=,command="], {
    encoding: "utf8",
  });
  if (result.status !== 0) {
    return null;
  }
  const profileFlag = `--user-data-dir=${context.userDataDir}`;
  for (const line of result.stdout.split("\n")) {
    const match = line.trim().match(/^(\d+)\s+(.*)$/);
    if (!match) {
      continue;
    }
    const command = match[2];
    if ((" " + command + " ").includes(` ${profileFlag} `) && !command.includes("--type=")) {
      return Number(match[1]);
    }
  }
  return null;
}

async function stopChrome(context) {
  const version = await fetchVersion(context, 1000);
  if (!version) {
    return { profile_key: context.key, workspace: context.workspace, stopped: false, reason: "not running" };
  }
  const pid = agentChromePid(context);
  if (!pid) {
    return {
      profile_key: context.key,
      workspace: context.workspace,
      stopped: false,
      reason: "agent Chrome process was not found",
    };
  }
  try {
    process.kill(pid, "SIGTERM");
  } catch (error) {
    return { profile_key: context.key, workspace: context.workspace, stopped: false, reason: error.message };
  }
  for (let attempt = 0; attempt < 60; attempt += 1) {
    await sleep(100);
    if (!(await fetchVersion(context, 300))) {
      return { profile_key: context.key, workspace: context.workspace, stopped: true };
    }
  }
  return { profile_key: context.key, workspace: context.workspace, stopped: false, reason: "Chrome did not exit" };
}

module.exports = { closeInfrastructureTarget, ensureAll, fetchPageIds, fetchPages, fetchVersion, findOnPath, stopChrome, withCdp };
