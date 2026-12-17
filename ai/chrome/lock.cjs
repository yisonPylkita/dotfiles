const fs = require("node:fs");
const path = require("node:path");
const { setTimeout: sleep } = require("node:timers/promises");

const timeout = 30000;

async function withLock(directory, action) {
  fs.mkdirSync(path.dirname(directory), { recursive: true, mode: 0o700 });
  const deadline = Date.now() + timeout;
  while (true) {
    try {
      fs.mkdirSync(directory, { mode: 0o700 });
      break;
    } catch (error) {
      if (error.code !== "EEXIST") throw error;
      try {
        if (Date.now() - fs.statSync(directory).mtimeMs > timeout) {
          fs.rmdirSync(directory);
          continue;
        }
      } catch (error) {
        if (error.code === "ENOENT") continue;
        throw error;
      }
      if (Date.now() >= deadline) throw new Error(`Timed out waiting for ${directory}`);
      await sleep(50);
    }
  }
  const heartbeat = setInterval(() => {
    const now = new Date();
    fs.utimesSync(directory, now, now);
  }, timeout / 3);
  try {
    return await action();
  } finally {
    clearInterval(heartbeat);
    fs.rmdirSync(directory);
  }
}

module.exports = { withLock };
