const { spawn, spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const net = require("node:net");
const path = require("node:path");
const { once } = require("node:events");
const { ensureAll, findOnPath } = require("./browser.cjs");
const { registerOwner, releaseOwner, setOwnerActive } = require("./lifecycle.cjs");

const DEVTOOLS_ARGS = [
  "--categoryExtensions",
  "--backgroundNewPages",
  "--no-usage-statistics",
  "--no-performance-crux",
  "--redact-network-headers",
];

function devToolsBinary(name) {
  const server = findOnPath("chrome-devtools-mcp");
  if (server) {
    const binary = path.join(path.dirname(server), name);
    try {
      fs.accessSync(binary, fs.constants.X_OK);
      return binary;
    } catch {}
  }
  throw new Error("Install chrome-devtools-mcp and chrome-devtools together with dotfiles-opencode-setup");
}

async function startLazyProxy(ensure, { onConnections, onActivity } = {}) {
  let starting;
  const clients = new Set();
  const updateConnections = () => {
    if (!onConnections) return Promise.resolve();
    return Promise.resolve(onConnections(clients.size > 0)).catch(() => {});
  };
  const server = net.createServer(async (client) => {
    client.pause();
    clients.add(client);
    const connectionUpdate = updateConnections();
    client.on("data", () => {
      if (onActivity) Promise.resolve(onActivity()).catch(() => {});
    });
    client.once("close", () => {
      clients.delete(client);
      updateConnections();
    });
    client.on("error", () => client.destroy());
    try {
      await connectionUpdate;
      starting ??= ensure().finally(() => { starting = undefined; });
      const { version } = await starting;
      if (client.destroyed) return;
      const upstream = net.connect({ host: "127.0.0.1", port: version.port });
      client.once("close", () => upstream.destroy());
      upstream.once("error", () => client.destroy());
      upstream.once("close", () => client.end());
      client.pipe(upstream).pipe(client);
    } catch (error) {
      console.error(`ai-chrome: ${error.message}`);
      client.end("HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\nContent-Length: 0\r\n\r\n");
    }
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  server.closeClients = () => {
    for (const client of clients) client.destroy();
  };
  return server;
}

async function runMcp(context, extraArgs) {
  const executable = devToolsBinary("chrome-devtools-mcp");
  const ownerId = await registerOwner(context, "mcp");
  let proxy;
  let child;
  const signals = ["SIGINT", "SIGTERM", "SIGHUP"];
  const handlers = new Map();
  try {
    proxy = await startLazyProxy(() => ensureAll(context), {
      onConnections: (active) => setOwnerActive(context, ownerId, active),
      onActivity: () => setOwnerActive(context, ownerId, true),
    });
    const endpoint = `http://127.0.0.1:${proxy.address().port}`;
    child = spawn(executable, [
      "--browserUrl", endpoint, "--pageIdRouting", "--idleTimeout=10m", ...DEVTOOLS_ARGS, ...extraArgs,
    ], { stdio: "inherit" });
    for (const signal of signals) {
      const handler = () => child?.kill(signal);
      handlers.set(signal, handler);
      process.once(signal, handler);
    }
    const [code, signal] = await once(child, "exit");
    process.exitCode = code ?? (signal ? 1 : 0);
  } finally {
    for (const [signal, handler] of handlers) process.removeListener(signal, handler);
    proxy?.close();
    proxy?.closeClients();
    await releaseOwner(context, ownerId, { immediate: true });
  }
}

async function runCli(context, argv) {
  if (argv.length === 0) {
    throw new Error("cli requires a chrome-devtools command");
  }
  const executable = devToolsBinary("chrome-devtools");
  const ownerId = await registerOwner(context, "cli");
  try {
    const ensured = await ensureAll(context);
    const { endpoint, port } = ensured.version;
    const sessionId = crypto
      .createHash("sha256")
      .update("ai-chrome-cli:" + context.key)
      .digest("hex")
      .slice(0, 32);
    const cliStatePath = path.join(context.stateDir, "cli.json");
    let saved = null;
    try {
      saved = JSON.parse(fs.readFileSync(cliStatePath, "utf8"));
    } catch {}
    const env = { ...process.env, CHROME_DEVTOOLS_SESSION_ID: sessionId };
    const statusResult = spawnSync(executable, ["status"], {
      env,
      encoding: "utf8",
    });
    const statusOutput = `${statusResult.stdout || ""}${statusResult.stderr || ""}`;
    const daemonReady =
      statusResult.status === 0 &&
      statusOutput.includes("daemon is running.") &&
      !statusOutput.includes("does not match CLI version") &&
      saved?.port === port;
    if (!daemonReady) {
      const startArgs = [
        "start",
        "--sessionId",
        sessionId,
        "--browserUrl",
        endpoint,
        ...DEVTOOLS_ARGS,
      ];
      const startResult = spawnSync(executable, startArgs, {
        env,
        encoding: "utf8",
      });
      if (startResult.error) {
        throw new Error(`failed to launch chrome-devtools CLI: ${startResult.error.message}`);
      }
      if (startResult.status !== 0) {
        process.stderr.write(startResult.stdout || "");
        process.stderr.write(startResult.stderr || "");
        process.exitCode = startResult.status === null ? 1 : startResult.status;
        return;
      }
      fs.mkdirSync(context.stateDir, { recursive: true, mode: 0o700 });
      fs.writeFileSync(
        cliStatePath,
        `${JSON.stringify({ session_id: sessionId, port, endpoint })}\n`,
        { mode: 0o600 }
      );
    }
    const result = spawnSync(executable, argv, { env, stdio: "inherit" });
    if (result.error) {
      throw new Error(`failed to run chrome-devtools CLI: ${result.error.message}`);
    }
    process.exitCode = result.status === null ? 1 : result.status;
  } finally {
    await releaseOwner(context, ownerId);
  }
}

module.exports = { devToolsBinary, runCli, runMcp, startLazyProxy };
