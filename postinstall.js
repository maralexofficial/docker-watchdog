#!/usr/bin/env node
'use strict';

const path = require('node:path');
const { spawnSync } = require('node:child_process');

if (process.platform !== 'linux') {
  process.stderr.write('Docker Watchdog supports Linux hosts only.\n');
  process.exit(1);
}
if (process.getuid && process.getuid() !== 0) {
  process.stderr.write(
    'Docker Watchdog npm installation requires root to configure its restricted Docker broker and system service.\n' +
    'Retry with: sudo npm install --global @maralexofficial/docker-watchdog\n'
  );
  process.exit(1);
}

const installer = path.join(__dirname, 'install.sh');
const result = spawnSync('bash', [installer], { stdio: 'inherit', env: { ...process.env, DOCKER_WATCHDOG_INSTALL_SOURCE: 'npm' } });
if (result.error) {
  process.stderr.write('Docker Watchdog system setup failed: ' + result.error.message + '\n');
  process.exit(1);
}
process.exit(result.status === null ? 1 : result.status);
