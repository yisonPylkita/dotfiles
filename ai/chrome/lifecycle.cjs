const crypto = require("node:crypto");
const { spawn, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const { withLock } = require("./lock.cjs");

const idleTimeoutMs = 10 * 60 * 1000;

function statePath(context) {
  return path.join(context.stateDir, "lifecycle.json");
}

function lockPath(context) {
  return path.join(context.stateDir, "lifecycle.lock");
}

function readState(context) {
  try {
    const state = JSON.parse(fs.readFileSync(statePath(context), "utf8"));
    return { owners: Array.isArray(state.owners) ? state.owners : [], idle_since: state.idle_since ?? null };
  } catch {
    return { owners: [], idle_since: null };
  }
}

function writeState(context, state) {
  fs.mkdirSync(context.stateDir, { recursive: true, mode: 0o700 });
  const temporary = `${statePath(context)}.${process.pid}.${crypto.randomBytes(4).toString("hex")}`;
  fs.writeFileSync(temporary, `${JSON.stringify(state)}\n`, { mode: 0o600 });
  fs.renameSync(temporary, statePath(context));
}

function processStart(pid) {
  if (process.platform === "linux") {
    try {
      const stat = fs.readFileSync(`/proc/${pid}/stat`, "utf8");
      const fields = stat.slice(stat.lastIndexOf(")") + 2).split(" ");
      return fields[19];
    } catch {
      return null;
    }
  }
  const result = spawnSync("ps", ["-p", String(pid), "-o", "lstart="], { encoding: "utf8" });
  return result.status === 0 ? result.stdout.trim() : null;
}

function processExists(pid, start) {
  try {
    process.kill(pid, 0);
    return !start || processStart(pid) === start;
  } catch (error) {
    return error.code === "EPERM" && (!start || processStart(pid) === start);
  }
}

function pruneOwners(state) {
  state.owners = state.owners.filter((owner) => processExists(owner.pid, owner.process_start));
  return state;
}

function hasActiveOwner(state) {
  return state.owners.some((owner) => owner.active);
}

function hasRecentMcpOwner(state, now) {
  return state.owners.some(
    (owner) => owner.type === "mcp" && now - owner.last_activity < idleTimeoutMs
  );
}

async function updateState(context, update) {
  return withLock(lockPath(context), async () => {
    const state = readState(context);
    const ownerCount = state.owners.length;
    pruneOwners(state);
    const result = await update(state, { staleOwners: state.owners.length < ownerCount });
    writeState(context, state);
    return result;
  });
}

async function registerOwner(context, type) {
  const owner = {
    id: crypto.randomUUID(),
    pid: process.pid,
    process_start: processStart(process.pid),
    type,
    active: type !== "mcp",
    last_activity: Date.now(),
  };
  await updateState(context, (state) => {
    state.owners.push(owner);
    state.idle_since = null;
  });
  return owner.id;
}

async function setOwnerActive(context, id, active) {
  await updateState(context, (state) => {
    const owner = state.owners.find((entry) => entry.id === id);
    if (!owner) return;
    owner.active = active;
    if (active) owner.last_activity = Date.now();
  });
}

function cliEnvironment(context) {
  const sessionId = crypto.createHash("sha256").update(`ai-chrome-cli:${context.key}`).digest("hex").slice(0, 32);
  return { sessionId, env: { ...process.env, CHROME_DEVTOOLS_SESSION_ID: sessionId } };
}

function stopCliDaemon(context) {
  let executable;
  try {
    executable = require("./devtools.cjs").devToolsBinary("chrome-devtools");
  } catch {
    return true;
  }
  const { sessionId, env } = cliEnvironment(context);
  const stopped = spawnSync(executable, ["stop", "--sessionId", sessionId], {
    env,
    encoding: "utf8",
    timeout: 5000,
  });
  if (stopped.error) return false;
  const status = spawnSync(executable, ["status", "--sessionId", sessionId], {
    env,
    encoding: "utf8",
    timeout: 5000,
  });
  if (status.error) return false;
  const output = `${status.stdout || ""}${status.stderr || ""}`;
  if (output.includes("daemon is running.")) return false;
  try {
    fs.rmSync(path.join(context.stateDir, "cli.json"), { force: true });
  } catch {}
  return true;
}

async function releaseOwner(context, id, { immediate = false } = {}) {
  let shouldCleanup = false;
  return withLock(lockPath(context), async () => {
    const state = readState(context);
    const owner = state.owners.find((entry) => entry.id === id);
    state.owners = state.owners.filter((entry) => entry.id !== id);
    pruneOwners(state);
    const now = Date.now();
    const protectedByOwner = hasActiveOwner(state) || hasRecentMcpOwner(state, now);
    if (!state.owners.length && !state.idle_since) state.idle_since = now;
    shouldCleanup = !protectedByOwner && immediate && (owner?.type === "mcp" || state.owners.length === 0);
    writeState(context, state);
    if (shouldCleanup) return cleanupProfile(context);
  });
}

async function startReaper(context, port) {
  return withLock(path.join(context.stateDir, "reaper.lock"), async () => {
    const reaperStatePath = path.join(context.stateDir, `reaper-${port}.pid`);
    try {
      const current = JSON.parse(fs.readFileSync(reaperStatePath, "utf8"));
      if (current.port === port && isProcessAlive(current.pid, current.process_start)) return;
    } catch {}
    const child = spawn(process.execPath, [path.join(__dirname, "reaper.cjs"), JSON.stringify(context), String(port)], {
      detached: true,
      stdio: "ignore",
    });
    child.unref();
    fs.mkdirSync(context.stateDir, { recursive: true, mode: 0o700 });
    fs.writeFileSync(reaperStatePath, `${JSON.stringify({ pid: child.pid, process_start: processStart(child.pid), port })}\n`, { mode: 0o600 });
  });
}

async function cleanupProfile(context) {
  const { hasOwnedSessions } = require("./sessions.cjs");
  const { closeInfrastructureTarget, fetchPageIds, fetchVersion, stopChrome } = require("./browser.cjs");
  const version = await fetchVersion(context, 500);
  if (!version) {
    const stopped = stopCliDaemon(context);
    return { cleaned: stopped, stopped: false };
  }
  let pages;
  try {
    pages = await fetchPageIds(version.port);
  } catch {
    return { cleaned: false, stopped: false, reason: "could not inspect browser pages" };
  }
  if (hasOwnedSessions(context, pages)) return { cleaned: true, stopped: false, reason: "task tabs remain" };
  try {
    await closeInfrastructureTarget(context, version.port);
  } catch {
    return { cleaned: false, stopped: false, reason: "could not close infrastructure tab" };
  }
  try {
    pages = await fetchPageIds(version.port);
  } catch {
    return { cleaned: false, stopped: false, reason: "could not inspect browser pages" };
  }
  if (pages.length > 0) return { cleaned: true, stopped: false, unowned_pages: pages.length };
  if (!stopCliDaemon(context)) {
    return { cleaned: false, stopped: false, reason: "CLI daemon is still active" };
  }
  return { cleaned: true, ...(await stopChrome(context)) };
}

async function stopProfile(context) {
  stopCliDaemon(context);
  const { stopChrome } = require("./browser.cjs");
  return stopChrome(context);
}

async function reapProfile(context, port) {
  return withLock(lockPath(context), async () => {
    let shouldCleanup = false;
    const now = Date.now();
    const state = readState(context);
    const ownerCount = state.owners.length;
    pruneOwners(state);
    const staleOwners = state.owners.length < ownerCount;
    const busy = hasActiveOwner(state) || hasRecentMcpOwner(state, now);
    if (busy) {
      state.idle_since = null;
      writeState(context, state);
      return { cleaned: false };
    }
    state.idle_since ??= now;
    shouldCleanup = staleOwners || now - state.idle_since >= idleTimeoutMs ||
      state.owners.some((owner) => owner.type === "mcp" && now - owner.last_activity >= idleTimeoutMs);
    writeState(context, state);
    const { fetchVersion } = require("./browser.cjs");
    const version = await fetchVersion(context, 500);
    if (!version) {
      if (busy) return { cleaned: false };
      return cleanupProfile(context);
    }
    if (!shouldCleanup) return { cleaned: false };
    if (version.port !== port) return { cleaned: true, port_changed: true };
    return cleanupProfile(context);
  });
}

function isProcessAlive(pid, start) {
  return processExists(pid, start);
}

module.exports = {
  idleTimeoutMs,
  isProcessAlive,
  registerOwner,
  releaseOwner,
  reapProfile,
  setOwnerActive,
  stopProfile,
  startReaper,
};
