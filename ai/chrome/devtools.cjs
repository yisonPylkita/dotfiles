const { spawn, spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const net = require("node:net");
const path = require("node:path");
const { once } = require("node:events");
const { ensureAll, findOnPath } = require("./browser.cjs");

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

async function startLazyProxy(ensure) {
  let starting;
  const server = net.createServer(async (client) => {
    client.on("error", () => client.destroy());
    try {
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
  return server;
}

async function runMcp(context, extraArgs) {
  const executable = devToolsBinary("chrome-devtools-mcp");
  const proxy = await startLazyProxy(() => ensureAll(context));
  const endpoint = `http://127.0.0.1:${proxy.address().port}`;
  const child = spawn(executable, [
    "--browserUrl", endpoint, "--pageIdRouting", ...DEVTOOLS_ARGS, ...extraArgs,
  ], { stdio: "inherit" });
  for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) {
    process.once(signal, () => child.kill(signal));
  }
  try {
    const [code, signal] = await once(child, "exit");
    process.exitCode = code ?? (signal ? 1 : 0);
  } finally {
    proxy.close();
  }
}

async function runCli(context, argv) {
  if (argv.length === 0) {
    throw new Error("cli requires a chrome-devtools command");
  }
  const executable = devToolsBinary("chrome-devtools");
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
      process.exit(startResult.status === null ? 1 : startResult.status);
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
  process.exit(result.status === null ? 1 : result.status);
}

module.exports = { runCli, runMcp, startLazyProxy };
