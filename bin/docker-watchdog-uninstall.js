#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const readline = require('node:readline');
const { spawnSync } = require('node:child_process');

const projectRoot = path.resolve(
  process.env.DOCKER_WATCHDOG_HOME || '/opt/docker-watchdog'
);
const npmBin = process.env.DOCKER_WATCHDOG_NPM_BIN || 'npm';
const packageName = '@maralexofficial/docker-watchdog';

function fail(message) {
  process.stderr.write('docker-watchdog-uninstall: ' + message + '\n');
  process.exit(1);
}

if (!process.stdin.isTTY || !process.stdout.isTTY) {
  fail('interactive terminal required; no files were removed.');
}

const home = path.resolve(os.homedir());
if (projectRoot === path.parse(projectRoot).root || projectRoot === home) {
  fail('refusing to remove an unsafe project-root path: ' + projectRoot);
}
try {
  const stat = fs.lstatSync(projectRoot);
  if (!stat.isDirectory() || stat.isSymbolicLink() || fs.realpathSync(projectRoot) !== projectRoot) {
    fail('refusing to remove a symlinked or non-canonical project root: ' + projectRoot);
  }
  const systemMarker = path.join(projectRoot, '.docker-watchdog-install');
  if (fs.existsSync(systemMarker)) {
    fail('this is a system installation; use sudo docker-watchdog-uninstall so its service and broker are removed safely.');
  }
  const marker = path.join(projectRoot, '.docker-watchdog-npm');
  const markerStat = fs.lstatSync(marker);
  if (!markerStat.isFile() || markerStat.isSymbolicLink()
    || fs.readFileSync(marker, 'utf8').trim() !== 'docker-watchdog:npm:v1') {
    fail('refusing to remove project data without a valid npm ownership marker.');
  }
} catch (error) {
  if (error.code === 'ENOENT') fail('refusing to remove project data: installation marker or project root is missing.');
  throw error;
}

const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
let finished = false;
for (const [signal, code] of [['SIGINT', 130], ['SIGTERM', 143]]) {
  process.on(signal, () => {
    if (finished) return;
    finished = true;
    process.stderr.write(signal === 'SIGINT'
      ? '[ABORT] Uninstallation interrupted by Ctrl+C. No further files will be removed.\\n'
      : '[ABORT] Uninstallation terminated (SIGTERM). No further files will be removed.\\n');
    rl.close();
    process.exitCode = code;
  });
}
rl.question(
  'This permanently removes the npm installation and all Docker Watchdog data:\n' +
  '  Project root, including .env, logs and runtime state: ' + projectRoot + '\n' +
  '  Global npm package: ' + packageName + '\n' +
  '\nDocker containers, images, volumes and Docker configuration are NOT modified.\n' +
  'Type REMOVE to confirm permanent deletion: ',
  answer => {
    if (finished) return;
    finished = true;
    rl.close();
    if (answer !== 'REMOVE') {
      process.stdout.write('Confirmation did not match. Nothing was removed.\n');
      process.exitCode = 0;
      return;
    }

    const uninstall = spawnSync(npmBin, ['uninstall', '--global', packageName], {
      stdio: 'inherit',
      env: process.env
    });
    if (uninstall.error || uninstall.status !== 0) {
      fail('npm package removal failed; project data was kept. ' +
        (uninstall.error ? uninstall.error.message : 'npm exit code: ' + uninstall.status));
    }

    try {
      fs.rmSync(projectRoot, { recursive: true, force: true });
    } catch (error) {
      fail('npm package was removed, but project data could not be fully removed: ' + error.message);
    }

    process.stdout.write('Docker Watchdog npm package and project data completely removed.\n');
  }
);
