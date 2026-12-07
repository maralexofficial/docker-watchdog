#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { spawn } = require('node:child_process');

const packageRoot = path.resolve(__dirname, '..');
const packagedEntrypoint = path.join(packageRoot, 'docker-watchdog');
const projectRoot = path.resolve(process.env.DOCKER_WATCHDOG_HOME || '/opt/docker-watchdog');
const projectEntrypoint = path.join(projectRoot, 'docker-watchdog');
const templatePath = path.join(projectRoot, '.env.example');
const configPath = path.join(projectRoot, '.env');

function fatal(message, error) {
  process.stderr.write('docker-watchdog: ' + message + (error ? ': ' + error.message : '') + '\n');
  process.exit(1);
}
function configKeys(content) {
  const keys = new Set();
  for (const line of content.split(/\r?\n/)) {
    const match = line.match(/^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=/);
    if (match) keys.add(match[1]);
  }
  return keys;
}
function migrateProjectConfig() {
  if (!fs.existsSync(configPath)) return;
  const stat = fs.lstatSync(configPath);
  if (!stat.isFile() || stat.isSymbolicLink()) {
    throw new Error('Refusing to migrate a configuration file that is not a regular file: ' + configPath);
  }
  const current = fs.readFileSync(configPath, 'utf8');
  const template = fs.readFileSync(templatePath, 'utf8');
  const currentKeys = configKeys(current);
  const schemaKey = 'DOCKER_WATCHDOG_CONFIG_VERSION';
  const templateSchemaMatch = template.match(/^\s*DOCKER_WATCHDOG_CONFIG_VERSION\s*=\s*([0-9]+)\s*$/m);
  if (!templateSchemaMatch) throw new Error('The packaged .env.example has no valid configuration schema version.');
  const targetSchemaVersion = Number(templateSchemaMatch[1]);
  const currentSchemaMatch = current.match(/^\s*(?:export\s+)?DOCKER_WATCHDOG_CONFIG_VERSION\s*=\s*['"]?([0-9]+)['"]?\s*$/m);
  if (currentKeys.has(schemaKey) && !currentSchemaMatch) {
    throw new Error('The existing DOCKER_WATCHDOG_CONFIG_VERSION value is invalid.');
  }
  const currentSchemaVersion = currentSchemaMatch ? Number(currentSchemaMatch[1]) : 0;
  if (currentSchemaMatch && currentSchemaVersion > targetSchemaVersion) {
    throw new Error('The existing .env configuration schema is newer than this Docker Watchdog package.');
  }
  let updatedCurrent = current;
  if (currentSchemaMatch && currentSchemaVersion < targetSchemaVersion) {
    updatedCurrent = current.replace(/^\s*(?:export\s+)?DOCKER_WATCHDOG_CONFIG_VERSION\s*=.*$/m,
      schemaKey + '=' + targetSchemaVersion);
  }
  const additions = [];
  for (const line of template.split(/\r?\n/)) {
    const match = line.match(/^\s*((?:export\s+)?[A-Za-z_][A-Za-z0-9_]*\s*=.*)$/);
    if (!match) continue;
    const keyMatch = match[1].match(/^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=/);
    if (keyMatch && !currentKeys.has(keyMatch[1])) {
      additions.push(match[1]);
      currentKeys.add(keyMatch[1]);
    }
  }
  if (additions.length === 0 && updatedCurrent === current) return;
  const timestamp = new Date().toISOString().replace(/[:.]/g, '-');
  const backupPath = configPath + '.backup-' + timestamp + '-' + process.pid;
  fs.copyFileSync(configPath, backupPath, fs.constants.COPYFILE_EXCL);
  fs.chmodSync(backupPath, 0o600);
  const heading = [
    '',
    '# -----------------------------------------------------------------------------',
    '# Docker Watchdog configuration migration',
    '# Missing settings added automatically; existing values were preserved.',
    '# Review these defaults when upgrading Docker Watchdog.',
    '# -----------------------------------------------------------------------------'
  ].join('\n');
  const migrationBlock = additions.length > 0
    ? heading + '\n' + additions.join('\n') + '\n'
    : '';
  const updated = updatedCurrent.replace(/\s*$/, '') + migrationBlock;
  const stagedPath = configPath + '.tmp-' + process.pid;
  let descriptor;
  try {
    descriptor = fs.openSync(stagedPath, 'wx', 0o600);
    fs.writeFileSync(descriptor, updated, 'utf8');
    fs.fsyncSync(descriptor);
    fs.fchmodSync(descriptor, 0o600);
    fs.closeSync(descriptor);
    descriptor = undefined;
    fs.renameSync(stagedPath, configPath);
    fs.chmodSync(configPath, 0o600);
  } catch (error) {
    if (descriptor !== undefined) fs.closeSync(descriptor);
    try { fs.unlinkSync(stagedPath); } catch (cleanupError) {
      if (cleanupError.code !== 'ENOENT') throw cleanupError;
    }
    throw error;
  }
  process.stderr.write('Updated Docker Watchdog configuration with ' + additions.length
    + ' missing setting(s). Backup: ' + backupPath + '\n');
}
function ensureProjectLink(name, type) {
  const source = path.join(packageRoot, name);
  const target = path.join(projectRoot, name);
  if (!fs.existsSync(source)) throw new Error('Bash runtime component is missing: ' + source);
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
try {
  const systemMarker = path.join(projectRoot, '.docker-watchdog-install');
  if (fs.existsSync(systemMarker)) {
    const markerStat = fs.lstatSync(systemMarker);
    if (!markerStat.isFile() || markerStat.isSymbolicLink()
      || fs.readFileSync(systemMarker, 'utf8').trim() !== 'docker-watchdog:system:v1') {
      throw new Error('Invalid system installation ownership marker: ' + systemMarker);
    }
    const stat = fs.lstatSync(projectEntrypoint);
    if (!stat.isFile() || stat.isSymbolicLink()) {
      throw new Error('System installation entrypoint is missing or unsafe: ' + projectEntrypoint);
    }
    const env = { ...process.env, WATCHDOG_DATA_DIR: projectRoot };
    const child = spawn('bash', [projectEntrypoint, ...process.argv.slice(2)], {
      cwd: process.cwd(), env, stdio: 'inherit'
    });
    for (const signal of ['SIGINT', 'SIGTERM']) {
      process.on(signal, () => { if (!child.killed) child.kill(signal); });
    }
    child.on('error', error => fatal('could not start system installation runtime', error));
    child.on('exit', (code, signal) => {
      process.exitCode = code === null ? (signal === 'SIGINT' ? 130 : 143) : code;
    });
    return;
  }
} catch (error) {
  fatal('cannot use system installation at "' + projectRoot + '"', error);
}

try {
  let projectRootExisted = false;
  try {
    const rootStat = fs.lstatSync(projectRoot);
    projectRootExisted = true;
    if (!rootStat.isDirectory() || rootStat.isSymbolicLink()) {
      throw new Error('Project root must be a real directory, not a symlink: ' + projectRoot);
    }
    const markerPath = path.join(projectRoot, '.docker-watchdog-npm');
    if (!fs.existsSync(markerPath)) {
      const allowedEntries = new Set(['.env', '.env.example', 'VERSION', 'bootstrap', 'src',
        'docker-watchdog', 'scripts', 'var', 'log']);
      const unexpected = fs.readdirSync(projectRoot).filter(name =>
        !allowedEntries.has(name) && !name.startsWith('.env.backup-'));
      if (unexpected.length) throw new Error('Refusing to adopt a project root containing unmanaged entries: ' + unexpected.join(', '));
    }
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
  }
  fs.mkdirSync(projectRoot, { recursive: true, mode: 0o755 });
  if (!projectRootExisted) fs.chmodSync(projectRoot, 0o755);
  if (fs.realpathSync(projectRoot) !== projectRoot) throw new Error('Project root resolves through a symlink or non-canonical path: ' + projectRoot);
  for (const [name, type] of [['bootstrap', 'dir'], ['src', 'dir'], ['scripts', 'dir'], ['.env.example', 'file'], ['VERSION', 'file'], ['docker-watchdog', 'file']]) {
    ensureProjectLink(name, type);
  }
  if (!fs.existsSync(configPath)) {
    const template = fs.readFileSync(templatePath);
    let descriptor;
    try {
      descriptor = fs.openSync(configPath, 'wx', 0o600);
      fs.writeFileSync(descriptor, template);
      fs.fchmodSync(descriptor, 0o600);
    } catch (error) {
      if (error.code !== 'EEXIST') throw error;
    } finally {
      if (descriptor !== undefined) fs.closeSync(descriptor);
    }
    if (fs.existsSync(configPath)) process.stderr.write('Created default project configuration: ' + configPath + '\n');
  }
  migrateProjectConfig();
  const markerPath = path.join(projectRoot, '.docker-watchdog-npm');
  if (fs.existsSync(markerPath)) {
    const markerStat = fs.lstatSync(markerPath);
    if (!markerStat.isFile() || markerStat.isSymbolicLink()
      || fs.readFileSync(markerPath, 'utf8').trim() !== 'docker-watchdog:npm:v1') {
      throw new Error('Invalid npm installation ownership marker: ' + markerPath);
    }
  } else {
    const markerFd = fs.openSync(markerPath, 'wx', 0o644);
    try { fs.writeFileSync(markerFd, 'docker-watchdog:npm:v1\n'); fs.fsyncSync(markerFd); }
    finally { fs.closeSync(markerFd); }
  }
} catch (error) {
  fatal('cannot prepare project root "' + projectRoot + '"', error);
}
const env = { ...process.env, WATCHDOG_DATA_DIR: projectRoot };
const child = spawn('bash', [projectEntrypoint, ...process.argv.slice(2)], {
  cwd: process.cwd(), env, stdio: 'inherit'
});
for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => { if (!child.killed) child.kill(signal); });
}
child.on('error', error => fatal('could not start Bash runtime', error));
child.on('exit', (code, signal) => {
  process.exitCode = code === null ? (signal === 'SIGINT' ? 130 : 143) : code;
});
