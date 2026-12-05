#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');

const packageRoot = path.resolve(__dirname, '..');
const packagedEntrypoint = path.join(packageRoot, 'docker-watchdog');
const projectEntrypoint = path.join(projectRoot, 'docker-watchdog');
const projectRoot = path.resolve(
  process.env.DOCKER_WATCHDOG_HOME
    || path.join(process.env.XDG_DATA_HOME || path.join(os.homedir(), '.local', 'share'), 'docker-watchdog')
);
const templatePath = path.join(projectRoot, '.env.example');
const configPath = path.join(projectRoot, '.env');

function fatal(message, error) {
  process.stderr.write('docker-watchdog: ' + message + (error ? ': ' + error.message : '') + '\n');
  process.exit(1);
}

function ensureProjectLink(name, type) {
  const source = path.join(packageRoot, name);
  const target = path.join(projectRoot, name);

  if (!fs.existsSync(source)) {
    throw new Error('Bash runtime component is missing: ' + source);
  }

  try {
    const targetStat = fs.lstatSync(target);
    if (!targetStat.isSymbolicLink() || fs.realpathSync(target) !== fs.realpathSync(source)) {
      throw new Error('Refusing to replace existing project-root entry: ' + target);
    }
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    fs.symlinkSync(source, target, type);
  }
}

let createdConfig = false;
try {
  fs.mkdirSync(projectRoot, { recursive: true, mode: 0o700 });
  fs.chmodSync(projectRoot, 0o700);

  for (const [name, type] of [['bootstrap', 'dir'], ['src', 'dir'], ['.env.example', 'file'], ['VERSION', 'file']]) {
    ensureProjectLink(name, type);
  }

  if (!fs.existsSync(configPath)) {
    const template = fs.readFileSync(templatePath);
    let descriptor;
    try {
      descriptor = fs.openSync(configPath, 'wx', 0o600);
      fs.writeFileSync(descriptor, template);
      fs.fchmodSync(descriptor, 0o600);
      createdConfig = true;
    } catch (error) {
      if (error.code !== 'EEXIST') throw error;
    } finally {
      if (descriptor !== undefined) fs.closeSync(descriptor);
    }
  }
} catch (error) {
  fatal('cannot prepare project root "' + projectRoot + '"', error);
}

try {
  if (fs.existsSync(projectEntrypoint)) {
    const stat = fs.lstatSync(projectEntrypoint);
    if (!stat.isFile() || stat.isSymbolicLink()) {
      throw new Error('Refusing to replace non-regular project entrypoint: ' + projectEntrypoint);
    }
  }
  const stagedEntrypoint = path.join(projectRoot, '.docker-watchdog.tmp-' + process.pid);
  fs.copyFileSync(packagedEntrypoint, stagedEntrypoint);
  fs.chmodSync(stagedEntrypoint, 0o755);
  fs.renameSync(stagedEntrypoint, projectEntrypoint);
} catch (error) {
  fatal('cannot prepare project-root CLI entrypoint', error);
}

if (createdConfig) {
  process.stderr.write('Created project configuration: ' + configPath + '\n');
  process.stderr.write('Review this file before running container checks.\n');
}

let configurationNeedsReview = false;
try {
  configurationNeedsReview = fs.readFileSync(configPath).equals(fs.readFileSync(templatePath));
} catch (error) {
  if (error.code !== 'ENOENT') fatal('cannot read project configuration for first-run safety check', error);
}

if (configurationNeedsReview && (process.argv[2] || 'help') === 'check') {
  process.stderr.write('The project-root .env is still the untouched template; edit it and run docker-watchdog check again.\n');
  process.exit(2);
}

const env = {
  ...process.env,
  WATCHDOG_DATA_DIR: projectRoot
};

const child = spawn('bash', [projectEntrypoint, ...process.argv.slice(2)], {
  cwd: process.cwd(),
  env,
  stdio: 'inherit'
});

for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => {
    if (!child.killed) child.kill(signal);
  });
}

child.on('error', error => fatal('could not start Bash runtime', error));
child.on('exit', (code, signal) => {
  process.exitCode = code === null ? (signal === 'SIGINT' ? 130 : 143) : code;
});
