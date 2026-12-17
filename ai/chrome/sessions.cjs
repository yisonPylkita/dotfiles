const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const { withLock } = require("./lock.cjs");
const { parseArgs } = require("node:util");
const { ensureAll, fetchPages, fetchVersion, withCdp } = require("./browser.cjs");
const { registerOwner, releaseOwner } = require("./lifecycle.cjs");

const TITLE_PREFIX = "AI · ";

function cachePath(context, session) {
  const name = session.replace(/[^A-Za-z0-9_.-]/g, "_").slice(0, 100);
  const legacy = path.join(context.cacheDir, `${name}.json`);
  const hash = crypto.createHash("sha256").update(session).digest("hex");
  const unique = path.join(context.cacheDir, `${name}~${hash}.json`);
  if (fs.existsSync(unique)) return unique;
  const existing = readSession(legacy);
  if (existing) return existing.session === session ? legacy : unique;
  return name === session ? legacy : unique;
}

function readSession(file) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return null;
  }
}

function readCache(context, session) {
  const data = readSession(cachePath(context, session));
  return data?.session === session ? data : null;
}

function writeCache(context, session, data) {
  fs.mkdirSync(context.cacheDir, { recursive: true, mode: 0o700 });
  const target = cachePath(context, session);
  fs.writeFileSync(target, `${JSON.stringify(data, null, 2)}\n`, { mode: 0o600 });
  return target;
}

function clearCache(context, session) {
  try {
    fs.rmSync(cachePath(context, session), { force: true });
  } catch {}
}

function visibleData(data) {
  const visible = {};
  for (const [key, value] of Object.entries(data)) {
    if (key === "url" || key === "opened_targets") {
      continue;
    }
    visible[key] = value;
  }
  return visible;
}

function workspaceHtml(marker) {
  const title = TITLE_PREFIX + marker;
  return (
    '<!doctype html><meta charset="utf-8">' +
    `<title>${title}</title>` +
    '<body style="font-family:system-ui;padding:40px">' +
    `<h1>${title}</h1>` +
    `<p>Task-owned Chrome tab. Marker: ${marker}</p>`
  );
}

function workspaceUrl(marker) {
  return "data:text/html;charset=utf-8," + encodeURIComponent(workspaceHtml(marker));
}

function normalizeUrl(value) {
  if (/^[A-Za-z][A-Za-z0-9+.-]*:/.test(value)) {
    return value;
  }
  return "https://" + value;
}

function sessionName(args) {
  if (args.session) {
    return args.session;
  }
  if (args.name) {
    return args.name;
  }
  for (const key of [
    "OPENCODE_SESSION_ID",
    "CODEX_SESSION_ID",
    "CODEX_THREAD_ID",
    "CLAUDE_SESSION_ID",
    "AI_SESSION_ID",
  ]) {
    const value = process.env[key];
    if (value) {
      return value;
    }
  }
  return `shell-${process.ppid}`;
}

function parseSessionArgs(args) {
  const { values } = parseArgs({
    args,
    options: {
      session: { type: "string" },
      name: { type: "string" },
      open: { type: "string" },
      close: { type: "boolean" },
      status: { type: "boolean" },
    },
  });
  for (const key of ["open", "session", "name"]) {
    if (values[key] === "") throw new Error(`--${key} requires a value`);
  }
  if ([values.open, values.close, values.status].filter(Boolean).length > 1) {
    throw new Error("Choose one of --open, --close or --status");
  }
  return values;
}

function isMarker(page, cached) {
  return cached.marker && page.url === workspaceUrl(cached.marker);
}

async function ensureSession(context, session) {
  const ensured = await ensureAll(context);
  const cached = readCache(context, session);
  const pages = await fetchPages(ensured.version.port);
  if (cached && cached.marker) {
    const existing = pages.find((page) => isMarker(page, cached));
    if (existing) {
      cached.target_id = existing.id;
      cached.profile_key = context.key;
      writeCache(context, session, cached);
      return { data: cached, created: false };
    }
  }
  const marker = "ai-" + crypto.randomBytes(4).toString("hex");
  const title = TITLE_PREFIX + marker;
  const url = workspaceUrl(marker);
  const created = await withCdp(context, async (send) => {
    const target = await send("Target.createTarget", { url, background: true });
    let windowId = null;
    try {
      const window = await send("Browser.getWindowForTarget", {
        targetId: target.targetId,
      });
      windowId = window.windowId;
    } catch {}
    return { targetId: target.targetId, windowId };
  });
  const data = {
    session,
    profile_key: context.key,
    workspace: context.workspace,
    marker,
    title,
    url,
    target_id: created.targetId,
    window_id: created.windowId,
    opened_targets: (cached?.opened_targets || []).filter((id) => pages.some((page) => page.id === id)),
  };
  const cache = writeCache(context, session, data);
  return { data: { ...data, cache }, created: true };
}

async function openSessionTab(context, session, rawUrl) {
  const { data, created } = await ensureSession(context, session);
  const url = normalizeUrl(rawUrl);
  const targetId = await withCdp(context, async (send) => {
    const target = await send("Target.createTarget", { url, background: true });
    return target.targetId;
  });
  const openedTargets = Array.isArray(data.opened_targets) ? data.opened_targets : [];
  openedTargets.push(targetId);
  const updated = {
    ...data,
    opened: url,
    tab_id: targetId,
    created,
    opened_targets: openedTargets,
  };
  delete updated.cache;
  updated.cache = writeCache(context, session, updated);
  return visibleData(updated);
}

async function closeSession(context, session) {
  const cached = readCache(context, session);
  if (!cached) {
    return { session, profile_key: context.key, closed: false, reason: "no cached window" };
  }
  let closedAny = false;
  const version = await fetchVersion(context, 500);
  if (version) {
    const pages = await fetchPages(version.port);
    const targetIds = new Set(cached.opened_targets || []);
    const marker = pages.find((page) => page.id === cached.target_id && isMarker(page, cached));
    if (marker) targetIds.add(marker.id);
    const toClose = pages.filter((page) => targetIds.has(page.id)).map((page) => page.id);
    if (toClose.length > 0) {
      await withCdp(context, async (send) => {
        for (const targetId of toClose) {
          await send("Target.closeTarget", { targetId });
          closedAny = true;
        }
      });
    }
  }
  clearCache(context, session);
  return { session, profile_key: context.key, marker: cached.marker, closed: closedAny };
}

async function sessionStatus(context, session) {
  const cached = readCache(context, session);
  if (!cached) {
    return { session, profile_key: context.key, window: false };
  }
  let exists = false;
  const version = await fetchVersion(context, 500);
  if (version) {
    try {
      const pages = await fetchPages(version.port);
      exists = pages.some((page) => isMarker(page, cached));
    } catch {}
  }
  return { session, window: exists, ...visibleData(cached) };
}

function hasOwnedSessions(context, pageIds) {
  const targets = new Set(pageIds);
  let entries = [];
  try {
    entries = fs.readdirSync(context.cacheDir, { withFileTypes: true });
  } catch {
    return false;
  }
  for (const entry of entries) {
    if (!entry.isFile() || !entry.name.endsWith(".json")) continue;
    const data = readSession(path.join(context.cacheDir, entry.name));
    if (typeof data?.session !== "string" || data.profile_key !== context.key) continue;
    if (targets.has(data.target_id)) return true;
    const openedTargets = new Set(data.opened_targets || []);
    if ([...openedTargets].some((targetId) => targets.has(targetId))) return true;
  }
  return false;
}

async function runSession(context, argv) {
  const args = parseSessionArgs(argv);
  const session = sessionName(args);
  if (args.status) return sessionStatus(context, session);
  const lifecycleEnabled = context.lifecycleEnabled === true;
  const ownerId = lifecycleEnabled ? await registerOwner(context, "operation") : null;
  try {
    const key = crypto.createHash("sha256").update(session).digest("hex");
    return await withLock(path.join(context.cacheDir, `${key}.lock`), async () => {
      if (args.close) return closeSession(context, session);
      if (args.open) return openSessionTab(context, session, args.open);
      const { data, created } = await ensureSession(context, session);
      return { ...visibleData(data), created };
    });
  } finally {
    if (ownerId) await releaseOwner(context, ownerId, { immediate: Boolean(args.close) });
  }
}

module.exports = { hasOwnedSessions, runSession };
