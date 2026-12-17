const fs = require("node:fs");
const { setTimeout: sleep } = require("node:timers/promises");
const { reapProfile } = require("./lifecycle.cjs");

async function main() {
  const context = JSON.parse(process.argv[2]);
  const port = Number(process.argv[3]);
  const reaperStatePath = `${context.stateDir}/reaper-${port}.pid`;
  try {
    while (true) {
      const result = await reapProfile(context, port);
      if (result.cleaned) return;
      await sleep(5000);
    }
  } finally {
    try {
      const current = JSON.parse(fs.readFileSync(reaperStatePath, "utf8"));
      if (current.pid === process.pid) fs.rmSync(reaperStatePath, { force: true });
    } catch {}
  }
}

main().catch(() => {
  process.exitCode = 1;
});
