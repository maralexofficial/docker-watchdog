#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const installRoot = path.resolve(process.env.DOCKER_WATCHDOG_INSTALL_DIR || '/opt/docker-watchdog');
const marker = path.join(installRoot, '.docker-watchdog-install');
const entrypoint = path.join(installRoot, 'docker-watchdog');

function fail(message) {
  process.stderr.write('docker-watchdog: ' + message + '\n');
  process.exit(1);
}

try {
  const markerStat = fs.lstatSync(marker);
  if (!markerStat.isFile() || markerStat.isSymbolicLink()
    || !fs.readFileSync(marker, 'utf8').startsWith('docker-watchdog:system:v1\n')) {
    fail('invalid system installation ownership marker: ' + marker);
  }
  const entryStat = fs.lstatSync(entrypoint);
  if (!entryStat.isFile() || entryStat.isSymbolicLink()) {
    fail('system installation entrypoint is missing or unsafe: ' + entrypoint);
  }
} catch (error) {
  if (error.code === 'ENOENT') {
    fail('system installation not found. Install Docker Watchdog with install.sh or npm global postinstall first.');
  }
  throw error;
}

const result = spawnSync('bash', [entrypoint, ...process.argv.slice(2)], {
  cwd: installRoot,
  env: { ...process.env, WATCHDOG_DATA_DIR: installRoot },
  stdio: 'inherit'
});
if (result.error) fail('could not start system installation runtime: ' + result.error.message);
process.exit(result.status === null ? 1 : result.status);
