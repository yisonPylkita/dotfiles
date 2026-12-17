const { spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const homeDir = os.homedir();

function xdgDir(name, fallbackParts) {
  const value = process.env[name];
  if (value && path.isAbsolute(value)) {
    return value;
  }
  return path.join(homeDir, ...fallbackParts);
}

const dataHome = xdgDir("XDG_DATA_HOME", [".local", "share"]);
const stateHome = xdgDir("XDG_STATE_HOME", [".local", "state"]);
const cacheHome = xdgDir("XDG_CACHE_HOME", [".cache"]);
const profilesDataRoot = path.join(dataHome, "ai-chrome", "profiles");
const profilesStateRoot = path.join(stateHome, "ai-chrome", "profiles");
const cacheRoot = path.join(cacheHome, "ai-windows");

function normalizePath(value) {
  try {
    return fs.realpathSync(value);
  } catch {
    return path.resolve(value);
  }
}

function findWorkspaceRoot(startDir) {
  let current = normalizePath(startDir);
  try {
    if (!fs.statSync(current).isDirectory()) {
      current = path.dirname(current);
    }
  } catch {}
  let probe = current;
  while (true) {
    if (fs.existsSync(path.join(probe, ".git"))) {
      return probe;
    }
    const parent = path.dirname(probe);
    if (parent === probe) {
      return current;
    }
    probe = parent;
  }
}

function safeKey(value) {
  const cleaned = String(value || "")
    .trim()
    .replace(/[^A-Za-z0-9._-]+/g, "-")
    .replace(/\.{2,}/g, ".")
    .replace(/^[.-]+|[.-]+$/g, "")
    .slice(0, 80);
  if (!cleaned) {
    throw new Error(`Invalid profile key: ${value}`);
  }
  return cleaned;
}

function slugFor(workspace) {
  const base =
    path
      .basename(workspace)
      .replace(/[^A-Za-z0-9._-]+/g, "-")
      .replace(/^[.-]+|[.-]+$/g, "")
      .slice(0, 40) || "workspace";
  const hash = crypto
    .createHash("sha256")
    .update(workspace)
    .digest("hex")
    .slice(0, 12);
  return `${base}-${hash}`;
}

function profileRoot(workspace) {
  const scope = process.env.AI_CHROME_PROFILE_SCOPE || "worktree";
  if (!["worktree", "repository"].includes(scope)) {
    throw new Error("AI_CHROME_PROFILE_SCOPE must be worktree or repository");
  }
  if (scope === "worktree" || !fs.existsSync(path.join(workspace, ".git"))) {
    return workspace;
  }
  const git = spawnSync("git", [
    "-C", workspace, "rev-parse", "--path-format=absolute", "--git-common-dir",
  ], { encoding: "utf8" });
  if (git.status !== 0) {
    throw new Error(`Cannot resolve shared Git directory for ${workspace}`);
  }
  const commonDir = normalizePath(git.stdout.trimEnd());
  return path.basename(commonDir) === ".git" ? path.dirname(commonDir) : commonDir;
}

function resolveContext() {
  const cwd = normalizePath(process.env.AI_CHROME_WORKSPACE || process.cwd());
  const workspace = findWorkspaceRoot(cwd);
  const profileOverride = process.env.AI_CHROME_PROFILE
    ? path.resolve(process.env.AI_CHROME_PROFILE)
    : null;
  let key;
  if (process.env.AI_CHROME_PROFILE_KEY) {
    key = safeKey(process.env.AI_CHROME_PROFILE_KEY);
  } else if (profileOverride) {
    const hash = crypto
      .createHash("sha256")
      .update(profileOverride)
      .digest("hex")
      .slice(0, 12);
    key = `custom-${hash}`;
  } else {
    key = slugFor(profileRoot(workspace));
  }
  const userDataDir =
    profileOverride || path.join(profilesDataRoot, key, "profile");
  const stateDir = path.join(profilesStateRoot, key);
  const cacheDir = path.join(cacheRoot, key);
  return {
    key,
    workspace,
    userDataDir,
    stateDir,
    cacheDir,
    lifecycleEnabled: true,
    activePortPath: path.join(userDataDir, "DevToolsActivePort"),
    logPath: path.join(stateDir, "chrome.log"),
    lockPath: path.join(stateDir, "launch.lock"),
    windowPath: path.join(stateDir, "window.json"),
    metaPath: path.join(profilesDataRoot, key, "meta.json"),
  };
}

function writeContextMeta(context) {
  try {
    if (context.metaPath.startsWith(profilesDataRoot)) {
      fs.mkdirSync(path.dirname(context.metaPath), { recursive: true, mode: 0o700 });
      const meta = `${JSON.stringify(
        {
          profile_key: context.key,
          workspace: context.workspace,
          profile: context.userDataDir,
        },
        null,
        2
      )}\n`;
      let existing = null;
      try {
        existing = fs.readFileSync(context.metaPath, "utf8");
      } catch {}
      if (existing !== meta) {
        fs.writeFileSync(context.metaPath, meta, { mode: 0o600 });
      }
    }
  } catch {}
}

module.exports = { resolveContext, writeContextMeta };
