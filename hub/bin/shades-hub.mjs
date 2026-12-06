#!/usr/bin/env node
import { HUB_VERSION, loadOrCreateBridgeToken, parseArgs } from '../src/config.mjs';
import { createHubServer } from '../src/server.mjs';

function printHelp() {
  process.stdout.write(
    `shades-hub ${HUB_VERSION}\n\n`
      + 'Usage: shades-hub [options]\n\n'
      + 'Options:\n'
      + '  --host <addr>                 Listen address (default: 127.0.0.1)\n'
      + '  --port <port>                 Listen port (default: 4798)\n'
      + '  --state-dir <dir>             State directory (default: ~/.local/state/shades-hub)\n'
      + '  --t3-origin <url>             Local T3 Code origin (default: http://127.0.0.1:3773)\n'
      + '  --t3-bin <path>               T3 CLI binary (default: t3)\n'
      + '  --bridge-token-file <path>    Mac bridge token file (default: <state-dir>/bridge-token)\n'
      + '  --kittens-dir <dir>           Local kittens folder (default: ~/kittens)\n'
      + '  -h, --help                    Show this help\n',
  );
}

async function main() {
  const config = parseArgs(process.argv.slice(2), process.env);
  if (config.help) {
    printHelp();
    return;
  }

  const bridgeToken = loadOrCreateBridgeToken(config.bridgeTokenFile);
  const hub = createHubServer({
    host: config.host,
    port: config.port,
    stateDir: config.stateDir,
    t3Origin: config.t3Origin,
    t3Bin: config.t3Bin,
    bridgeToken,
    kittensDir: config.kittensDir,
  });

  const addr = await hub.start();
  process.stdout.write(`shades-hub listening on http://${addr.host}:${addr.port}\n`);

  let stopping = false;
  const shutdown = async () => {
    if (stopping) return;
    stopping = true;
    await hub.stop();
    process.exit(0);
  };
  process.on('SIGINT', shutdown);
  process.on('SIGTERM', shutdown);
}

main().catch((err) => {
  process.stderr.write(`shades-hub failed: ${err?.message || err}\n`);
  process.exit(1);
});
