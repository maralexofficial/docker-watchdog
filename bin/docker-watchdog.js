#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');

const packageRoot = path.resolve(__dirname, '..');
const entrypoint = path.join(packageRoot, 'docker-watchdog');
const dataHome = path.resolve(
  process.env.DOCKER_WATCHDOG_HOME
    || path.join(process.env.XDG_DATA_HOME || path.join(os.homedir(), '.local', 'share'), 'docker-watchdog')
);
const customConfig = Boolean(process.env.DOCKER_WATCHDOG_ENV);
const configPath = path.resolve(process.env.DOCKER_WATCHDOG_ENV || path.join(dataHome, '.env'));
const templatePath = path.join(packageRoot, '.env.example');

function fatal(message, error) {
  process.stderr.write('docker-watchdog: ' + message + (error ? ': ' + error.message : '') + '\n');
  process.exit(1);
}

let createdConfig = false;
try {
  fs.mkdirSync(dataHome, { recursive: true, mode: 0o700 });
  fs.chmodSync(dataHome, 0o700);

  if (!customConfig && !fs.existsSync(configPath)) {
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
  fatal('cannot prepare configuration directory "' + dataHome + '"', error);
}

if (!fs.existsSync(entrypoint)) {
  fatal('Bash runtime is missing at "' + entrypoint + '"');
}

const env = {
  ...process.env,
  DOCKER_WATCHDOG_ENV: configPath,
  WATCHDOG_DATA_DIR: process.env.WATCHDOG_DATA_DIR || dataHome
};

if (createdConfig) {
  process.stderr.write('Created configuration: ' + configPath + '\n');
  process.stderr.write('Review this file before running container checks.\n');
}

let configurationNeedsReview = false;
try {
  configurationNeedsReview = fs.readFileSync(configPath).equals(fs.readFileSync(templatePath));
} catch (error) {
  if (error.code !== 'ENOENT') fatal('cannot read configuration for first-run safety check', error);
}

if (configurationNeedsReview && (process.argv[2] || 'help') === 'check') {
  process.stderr.write('The configuration is still the untouched template; edit it and run docker-watchdog check again.\n');
  process.exit(2);
}

const child = spawn('bash', [entrypoint, ...process.argv.slice(2)], {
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
