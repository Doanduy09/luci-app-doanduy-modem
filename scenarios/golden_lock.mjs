#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync, execSync } from 'node:child_process';

const LF_EXTENSIONS = new Set([
  '.sh', '.lua', '.js', '.mjs', '.cjs', '.json', '.yml', '.yaml', '.mk', '.dts', '.dtsi', '.conf'
]);

function sha256Buffer(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}

function gitCmd(repoRoot, args) {
  return execFileSync('git', args, { cwd: repoRoot, encoding: 'utf8', maxBuffer: 20 * 1024 * 1024 });
}

function getRepoRoot(startDir) {
  try {
    return gitCmd(startDir, ['rev-parse', '--show-toplevel']).trim().replace(/\\/g, '/');
  } catch {
    return path.resolve(startDir).replace(/\\/g, '/');
  }
}

function resolveLockPath(repoRoot, explicitPath) {
  if (explicitPath) return path.resolve(repoRoot, explicitPath);
  const scenariosLock = path.join(repoRoot, 'scenarios', 'golden_lock.json');
  if (fs.existsSync(scenariosLock) || fs.existsSync(path.join(repoRoot, 'scenarios'))) {
    return scenariosLock;
  }
  return path.join(repoRoot, 'GOLDEN_LOCK.json');
}

function requiresLf(filePath, buf) {
  const ext = path.extname(filePath).toLowerCase();
  if (LF_EXTENSIONS.has(ext)) return true;
  if (buf.length >= 2 && buf[0] === 0x23 && buf[1] === 0x21) return true; // #!
  return false;
}

function hasCr(buf) {
  return buf.includes(0x0d);
}

function getGitIndexMap(repoRoot) {
  const out = gitCmd(repoRoot, ['ls-files', '-s', '-z']);
  const map = new Map();
  for (const entry of out.split('\0')) {
    if (!entry) continue;
    const tabIdx = entry.indexOf('\t');
    if (tabIdx < 0) continue;
    const meta = entry.slice(0, tabIdx).trim().split(/\s+/);
    const rel = entry.slice(tabIdx + 1).replace(/\\/g, '/');
    map.set(rel, { mode: meta[0], obj: meta[1] });
  }
  return map;
}

function readTargetFile(repoRoot, rel, indexMap, staged) {
  const idx = indexMap.get(rel);
  if (staged) {
    if (!idx) return null;
    const buf = execFileSync('git', ['cat-file', 'blob', idx.obj], {
      cwd: repoRoot,
      maxBuffer: 20 * 1024 * 1024
    });
    return { buf, mode: idx.mode };
  }
  const abs = path.join(repoRoot, rel);
  if (!fs.existsSync(abs)) return null;
  const buf = fs.readFileSync(abs);
  const mode = idx ? idx.mode : null;
  return { buf, mode };
}

function parseFlags(argv) {
  const positional = [];
  const flags = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a.startsWith('--')) {
      const key = a.slice(2);
      const next = argv[i + 1];
      if (next && !next.startsWith('--')) {
        flags[key] = next;
        i++;
      } else {
        flags[key] = true;
      }
    } else {
      positional.push(a);
    }
  }
  return { positional, flags };
}

function discoverModemGroups(repoRoot, indexMap) {
  const groups = {};
  const owned = new Set();
  const scenariosDir = path.join(repoRoot, 'scenarios');

  if (fs.existsSync(scenariosDir)) {
    const dirs = fs.readdirSync(scenariosDir)
      .filter((d) => /^0\d/.test(d) && fs.statSync(path.join(scenariosDir, d)).isDirectory())
      .sort();

    for (const d of dirs) {
      const mfPath = path.join(scenariosDir, d, 'manifest.json');
      const groupFiles = new Set();
      let title = d;
      if (fs.existsSync(mfPath)) {
        const mf = JSON.parse(fs.readFileSync(mfPath, 'utf8'));
        title = mf.title || d;
        for (const item of mf.files || []) {
          if (item.repo) {
            groupFiles.add(item.repo);
            owned.add(item.repo);
          }
        }
      }
      // Include scenario-local manifests, READMEs, and test scripts in the group itself.
      for (const rel of indexMap.keys()) {
        if (rel.startsWith(`scenarios/${d}/`)) {
          groupFiles.add(rel);
          owned.add(rel);
        }
      }
      const checks = [];
      for (const rel of [...groupFiles].sort()) {
        if (/^scenarios\/[^/]+\/check-.*\.sh$/.test(rel)) {
          checks.push(`sh ${rel}`);
        }
      }
      groups[d] = {
        title,
        status: 'OPEN',
        reason: 'Initialized',
        verified_at: null,
        verified_on: null,
        checks,
        files: Object.fromEntries([...groupFiles].sort().map((f) => [f, null]))
      };
    }
  }

  const coreFiles = [];
  const infraFiles = [];
  for (const rel of [...indexMap.keys()].sort()) {
    if (rel === 'scenarios/golden_lock.json' || rel === 'GOLDEN_LOCK.json') continue;
    if (owned.has(rel)) continue;
    if (
      rel.startsWith('.github/') ||
      rel.startsWith('.githooks/') ||
      rel.startsWith('scenarios/') ||
      rel.startsWith('atinout/') ||
      rel === 'luci-app-doanduy-modem/Makefile'
    ) {
      infraFiles.push(rel);
      owned.add(rel);
    } else if (rel.startsWith('luci-app-doanduy-modem/')) {
      coreFiles.push(rel);
      owned.add(rel);
    }
  }

  if (coreFiles.length > 0) {
    groups['00-core-shared'] = {
      title: 'Shared Core Libraries, Hotplugs, Buttons & Remote Access',
      status: 'OPEN',
      reason: 'Initialized',
      verified_at: null,
      verified_on: null,
      checks: [],
      files: Object.fromEntries(coreFiles.map((f) => [f, null]))
    };
  }
  if (infraFiles.length > 0) {
    groups['09-ci-packaging'] = {
      title: 'CI Workflows, Makefile, Packaging & Lock Runner',
      status: 'OPEN',
      reason: 'Initialized',
      verified_at: null,
      verified_on: null,
      checks: [],
      files: Object.fromEntries(infraFiles.map((f) => [f, null]))
    };
  }
  return groups;
}

function loadLock(lockPath) {
  if (!fs.existsSync(lockPath)) {
    throw new Error(`Missing lock file: ${lockPath}. Run 'golden_lock.mjs init' first.`);
  }
  return JSON.parse(fs.readFileSync(lockPath, 'utf8'));
}

function saveLock(lockPath, data) {
  fs.mkdirSync(path.dirname(lockPath), { recursive: true });
  fs.writeFileSync(lockPath, JSON.stringify(data, null, 2) + '\n', 'utf8');
}

function buildOwnersIndex(lock) {
  const owners = new Map();
  for (const [gid, g] of Object.entries(lock.groups || {})) {
    for (const f of Object.keys(g.files || {})) {
      if (!owners.has(f)) owners.set(f, []);
      owners.get(f).push(gid);
    }
  }
  return owners;
}

function cmdInit(repoRoot, lockPath, flags) {
  const indexMap = getGitIndexMap(repoRoot);
  const groups = discoverModemGroups(repoRoot, indexMap);
  const lock = {
    schema_version: 1,
    protected_roots: ['luci-app-doanduy-modem/', 'atinout/', '.github/workflows/', 'scenarios/'],
    ignore_paths: ['scenarios/golden_lock.json', 'GOLDEN_LOCK.json'],
    groups
  };

  if (flags.freeze_all || flags['freeze-all']) {
    const today = new Date().toISOString();
    const evidence = typeof (flags['verified-on'] || flags.freeze_all || flags['freeze-all']) === 'string'
      ? (flags['verified-on'] || flags.freeze_all || flags['freeze-all'])
      : 'baseline';
    for (const [gid, g] of Object.entries(lock.groups)) {
      for (const rel of Object.keys(g.files)) {
        const fileData = readTargetFile(repoRoot, rel, indexMap, false);
        if (!fileData) throw new Error(`Cannot freeze ${gid}: missing file ${rel}`);
        if (requiresLf(rel, fileData.buf) && hasCr(fileData.buf)) {
          throw new Error(`Cannot freeze ${gid}: CRLF detected in ${rel}`);
        }
        g.files[rel] = { sha256: sha256Buffer(fileData.buf), mode: fileData.mode || '100644' };
      }
      g.status = 'FROZEN';
      g.reason = null;
      g.verified_at = today;
      g.verified_on = String(evidence);
    }
  }

  saveLock(lockPath, lock);
  console.log(`Initialized ${path.relative(repoRoot, lockPath)} with ${Object.keys(lock.groups).length} groups.`);
}

function evaluateState(repoRoot, lock, staged) {
  const indexMap = getGitIndexMap(repoRoot);
  const owners = buildOwnersIndex(lock);
  const violations = [];
  const warnings = [];
  const ignore = new Set(lock.ignore_paths || ['scenarios/golden_lock.json', 'GOLDEN_LOCK.json']);

  // 1. Check every file belonging to at least one FROZEN group.
  for (const [rel, ownerGroups] of owners.entries()) {
    const frozenOwners = ownerGroups.filter((gid) => lock.groups[gid]?.status === 'FROZEN');
    if (frozenOwners.length === 0) continue;

    const current = readTargetFile(repoRoot, rel, indexMap, staged);
    if (!current) {
      violations.push(`MISSING frozen file: ${rel} (frozen by: ${frozenOwners.join(', ')})`);
      continue;
    }
    if (requiresLf(rel, current.buf) && hasCr(current.buf)) {
      violations.push(`CRLF line endings in frozen file: ${rel} (frozen by: ${frozenOwners.join(', ')})`);
    }

    const actualSha = sha256Buffer(current.buf);
    for (const gid of frozenOwners) {
      const rec = lock.groups[gid].files[rel];
      const expectedSha = typeof rec === 'string' ? rec : rec?.sha256;
      const expectedMode = typeof rec === 'object' ? rec?.mode : null;
      if (!expectedSha || actualSha !== expectedSha) {
        violations.push(
          `FROZEN DRIFT: ${rel} modified without unfreezing [${gid}] (expected=${String(expectedSha).slice(0, 12)}, actual=${actualSha.slice(0, 12)})`
        );
      } else if (expectedMode && current.mode && current.mode !== expectedMode) {
        violations.push(
          `MODE DRIFT: ${rel} mode changed under frozen [${gid}] (${expectedMode} -> ${current.mode})`
        );
      }
    }
  }

  // 2. Check for unassigned tracked files under protected_roots.
  const roots = lock.protected_roots || [];
  for (const rel of indexMap.keys()) {
    if (ignore.has(rel)) continue;
    if (roots.some((r) => rel.startsWith(r)) && !owners.has(rel)) {
      violations.push(`UNOWNED FILE under protected root: ${rel} (assign to a scenario group in GOLDEN_LOCK)`);
    }
  }

  // 3. Flag OPEN groups.
  const openGroups = Object.entries(lock.groups || {})
    .filter(([, g]) => g.status !== 'FROZEN')
    .map(([gid, g]) => `${gid}${g.reason ? ` (${g.reason})` : ''}`);
  if (openGroups.length > 0) {
    warnings.push(`OPEN groups: ${openGroups.join(', ')}`);
  }

  return { violations, warnings, openGroups, owners };
}

function cmdStatus(repoRoot, lockPath, staged) {
  const lock = loadLock(lockPath);
  const { violations, warnings, owners } = evaluateState(repoRoot, lock, staged);
  const totalFiles = owners.size;
  console.log(`Golden Lock: ${path.relative(repoRoot, lockPath)} (${Object.keys(lock.groups).length} groups, ${totalFiles} owned files)`);
  console.log('------------------------------------------------------------------------');
  for (const [gid, g] of Object.entries(lock.groups || {})) {
    const icon = g.status === 'FROZEN' ? 'FROZEN' : 'OPEN  ';
    const count = Object.keys(g.files || {}).length;
    const extra = g.status === 'FROZEN'
      ? `verified=${(g.verified_at || '').slice(0, 10)} (${g.verified_on || 'ok'})`
      : `reason="${g.reason || 'none'}"`;
    console.log(`[${icon}] ${gid.padEnd(28)} ${String(count).padStart(2)} files  ${extra}`);
  }
  console.log('------------------------------------------------------------------------');
  for (const w of warnings) console.log(`WARN: ${w}`);
  for (const v of violations) console.log(`FAIL: ${v}`);
  if (violations.length === 0) console.log('OK: All FROZEN scenario groups match recorded SHA256 hashes.');
}

function cmdUnfreeze(repoRoot, lockPath, groupId, flags) {
  if (!groupId) throw new Error('Usage: unfreeze <group-id> --reason "<why>"');
  const reason = flags.reason;
  if (!reason || typeof reason !== 'string' || reason.trim().length < 4) {
    throw new Error('Must pass --reason "<bug or explicit user target>" (>= 4 chars).');
  }
  const lock = loadLock(lockPath);
  const g = lock.groups?.[groupId];
  if (!g) throw new Error(`Unknown group: ${groupId}`);

  const owners = buildOwnersIndex(lock);
  const sharedFrozen = [];
  for (const rel of Object.keys(g.files || {})) {
    const co = (owners.get(rel) || []).filter((other) => other !== groupId && lock.groups[other]?.status === 'FROZEN');
    if (co.length > 0) sharedFrozen.push({ rel, co });
  }

  g.status = 'OPEN';
  g.reason = reason.trim();
  g.unfrozen_at = new Date().toISOString();
  saveLock(lockPath, lock);
  console.log(`UNFROZEN [${groupId}] — reason: ${g.reason}`);
  if (sharedFrozen.length > 0) {
    console.log('NOTE: Shared files below remain protected by co-owning FROZEN groups:');
    for (const s of sharedFrozen) {
      console.log(`  - ${s.rel} (still frozen by: ${s.co.join(', ')})`);
    }
  }
}

function cmdFreeze(repoRoot, lockPath, groupId, flags) {
  if (!groupId) throw new Error('Usage: freeze <group-id> [--run-checks] [--verified-on "<evidence>"]');
  const lock = loadLock(lockPath);
  const targets = groupId === 'all' ? Object.keys(lock.groups || {}) : [groupId];
  const indexMap = getGitIndexMap(repoRoot);

  for (const gid of targets) {
    const g = lock.groups?.[gid];
    if (!g) throw new Error(`Unknown group: ${gid}`);

    // Sync any files added to manifest.json if group comes from scenarios/0X*
    const mfPath = path.join(repoRoot, 'scenarios', gid, 'manifest.json');
    if (fs.existsSync(mfPath)) {
      const mf = JSON.parse(fs.readFileSync(mfPath, 'utf8'));
      for (const item of mf.files || []) {
        if (item.repo && !(item.repo in g.files)) g.files[item.repo] = null;
      }
      for (const rel of indexMap.keys()) {
        if (rel.startsWith(`scenarios/${gid}/`) && !(rel in g.files)) g.files[rel] = null;
      }
    }

    if (flags['run-checks'] && Array.isArray(g.checks) && g.checks.length > 0) {
      for (const cmd of g.checks) {
        console.log(`Running check for [${gid}]: ${cmd}`);
        execSync(cmd, { cwd: repoRoot, stdio: 'inherit' });
      }
    }

    const updated = {};
    for (const rel of Object.keys(g.files || {}).sort()) {
      const fileData = readTargetFile(repoRoot, rel, indexMap, false);
      if (!fileData) throw new Error(`Cannot freeze [${gid}]: missing file ${rel}`);
      if (requiresLf(rel, fileData.buf) && hasCr(fileData.buf)) {
        throw new Error(`Cannot freeze [${gid}]: CRLF detected in ${rel}`);
      }
      updated[rel] = {
        sha256: sha256Buffer(fileData.buf),
        mode: fileData.mode || '100644'
      };
    }

    g.files = updated;
    g.status = 'FROZEN';
    g.reason = null;
    delete g.unfrozen_at;
    g.verified_at = new Date().toISOString();
    g.verified_on = typeof flags['verified-on'] === 'string'
      ? flags['verified-on']
      : (flags['run-checks'] ? 'executed-checks' : 'manual-verified');
    console.log(`FROZEN [${gid}] (${Object.keys(updated).length} files locked)`);
  }

  saveLock(lockPath, lock);
}

function cmdCheck(repoRoot, lockPath, flags) {
  const lock = loadLock(lockPath);
  const { violations, openGroups } = evaluateState(repoRoot, lock, Boolean(flags.staged));

  if (flags.ci && openGroups.length > 0) {
    violations.push(`CI requires all scenario groups FROZEN before release/merge. Currently OPEN: ${openGroups.join(', ')}`);
  }

  if (violations.length > 0) {
    console.error('GOLDEN FREEZE VIOLATION(S):');
    for (const v of violations) console.error(`  [BLOCKED] ${v}`);
    process.exit(1);
  }
  console.log(`GOLDEN LOCK CHECK PASSED (${Object.keys(lock.groups || {}).length} groups verified, mode=${flags.staged ? 'staged' : 'working-tree'}${flags.ci ? ', strict-ci' : ''}).`);
}

function main() {
  const { positional, flags } = parseFlags(process.argv.slice(2));
  const cmd = positional[0] || 'status';
  const repoRoot = getRepoRoot(flags.repo || process.cwd());
  const lockPath = resolveLockPath(repoRoot, flags.lock);

  try {
    if (cmd === 'init') cmdInit(repoRoot, lockPath, flags);
    else if (cmd === 'status') cmdStatus(repoRoot, lockPath, Boolean(flags.staged));
    else if (cmd === 'unfreeze') cmdUnfreeze(repoRoot, lockPath, positional[1], flags);
    else if (cmd === 'freeze') cmdFreeze(repoRoot, lockPath, positional[1], flags);
    else if (cmd === 'check') cmdCheck(repoRoot, lockPath, flags);
    else {
      console.error('Usage: golden_lock.mjs [init|status|unfreeze <group> --reason "..."|freeze <group|all>|check [--staged] [--ci]]');
      process.exit(2);
    }
  } catch (err) {
    console.error(`ERROR: ${err.message}`);
    process.exit(1);
  }
}

main();
