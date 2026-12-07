import readline from 'node:readline';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn, spawnSync } from 'node:child_process';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT_DIR = path.resolve(__dirname, '..');
const INSTALL_DRIVE = (path.win32.parse(ROOT_DIR).root.slice(0, 1) || 'd').toLowerCase();
const DEFAULT_WORKSPACE = path.join(ROOT_DIR, 'workspace');
const API_BASE = 'http://127.0.0.1:5050';
const START_BAT = path.join(ROOT_DIR, 'app', 'Start_Nedjem.bat');
const IGNORED_DIRS = new Set(['node_modules', '.git', 'build', '.gradle', 'dist', '__pycache__']);
const MEDIA_EXTS = new Set(['.mp4', '.mkv', '.mov', '.mp3', '.wav']);
const TEXT_EXTS = new Set([
  '.txt', '.md', '.js', '.mjs', '.cjs', '.ts', '.tsx', '.jsx', '.json',
  '.py', '.ps1', '.bat', '.cmd', '.html', '.css', '.xml', '.yaml', '.yml',
  '.sql', '.sh', '.env', '.ini', '.csv', '.log',
]);

function isAllowedDrive(targetPath) {
  const resolved = path.win32.resolve(targetPath);
  if (INSTALL_DRIVE === 'c') {
    const normWs = path.win32.normalize(DEFAULT_WORKSPACE).toLowerCase().replace(/\\+$/, '');
    const lowerRes = resolved.toLowerCase();
    return lowerRes === normWs || lowerRes.startsWith(`${normWs}\\`);
  }
  const allowedPrefix = `${INSTALL_DRIVE}:\\`;
  return resolved.toLowerCase().startsWith(allowedPrefix);
}

function resolveSafeCwdPath(cwd, rawRelPath) {
  if (!isAllowedDrive(cwd)) {
    throw new Error(`Host Protection: file edits and commands are only allowed on partition ${INSTALL_DRIVE.toUpperCase()}:\\`);
  }
  const trimmed = String(rawRelPath || '').trim().replace(/^["']|["']$/g, '');
  if (!trimmed) throw new Error('Host Protection: empty path rejected.');
  if (trimmed.startsWith('\\\\') || trimmed.startsWith('//')) {
    throw new Error('Host Protection: UNC network paths are blocked.');
  }
  if (/(^|[\\/])\.\.([\\/]|$)/.test(trimmed)) {
    throw new Error('Host Protection: path traversal (..) is blocked.');
  }
  if (path.win32.isAbsolute(trimmed)) {
    const normAbs = path.win32.normalize(trimmed).toLowerCase();
    const normCwd = path.win32.normalize(cwd).toLowerCase();
    if (normAbs !== normCwd && !normAbs.startsWith(`${normCwd}\\`)) {
      throw new Error('Host Protection: absolute paths outside current directory are blocked.');
    }
    return path.win32.normalize(trimmed);
  }
  const resolved = path.win32.resolve(cwd, trimmed);
  const normCwd = path.win32.normalize(cwd).toLowerCase();
  const normRes = resolved.toLowerCase();
  if (normRes !== normCwd && !normRes.startsWith(`${normCwd}\\`)) {
    throw new Error('Host Protection: path escapes current working directory.');
  }
  if (!isAllowedDrive(resolved)) {
    throw new Error(`Host Protection: target path must remain on partition ${INSTALL_DRIVE.toUpperCase()}:\\`);
  }
  return resolved;
}

function isDangerousCommand(cmd, cwd) {
  if (!isAllowedDrive(cwd)) {
    return `Host Protection: file edits and commands are only allowed on partition ${INSTALL_DRIVE.toUpperCase()}:\\`;
  }
  const raw = String(cmd || '').trim();
  if (!raw) return 'Empty command rejected.';
  const blockedPatterns = [
    /\bformat\b/i,
    /\bdiskpart\b/i,
    /\bdel\b[^\n]*\/s/i,
    /\brmdir\b[^\n]*\/s/i,
    /\brd\b[^\n]*\/s/i,
    /\bremove-item\b/i,
    /\breg\s+delete\b/i,
    /\bbcdedit\b/i,
    /\bshutdown\b/i,
    /c:\\windows/i,
    /c:\\program files/i,
    /c:\\users/i,
    /(^|\s|["'])c:\\/i,
  ];
  for (const pat of blockedPatterns) {
    if (pat.test(raw)) {
      return `Host Protection: dangerous or C:\\-targeting command blocked (${pat}).`;
    }
  }
  return null;
}

function runGuardSelfTest() {
  const checks = [];
  const dCwd = path.join(ROOT_DIR, 'workspace');
  const cCwd = 'C:\\Users\\Test';

  try {
    resolveSafeCwdPath(cCwd, 'test.txt');
    checks.push('FAIL: allowed non-D cwd');
  } catch {
    checks.push('PASS: blocked non-D cwd');
  }

  try {
    resolveSafeCwdPath(dCwd, 'C:\\Windows\\win.ini');
    checks.push('FAIL: allowed C:\\Windows\\win.ini');
  } catch {
    checks.push('PASS: blocked C:\\Windows\\win.ini');
  }

  try {
    resolveSafeCwdPath(dCwd, '..\\..\\secret.txt');
    checks.push('FAIL: allowed traversal');
  } catch {
    checks.push('PASS: blocked traversal');
  }

  const badCmds = ['del /s /q C:\\test', 'rmdir /s /q foo', 'Remove-Item C:\\Users\\x', 'format D:'];
  for (const cmd of badCmds) {
    const err = isDangerousCommand(cmd, dCwd);
    if (!err) checks.push(`FAIL: allowed "${cmd}"`);
    else checks.push(`PASS: blocked "${cmd}"`);
  }

  const okCmd = isDangerousCommand('ffmpeg -version', dCwd);
  checks.push(okCmd ? `FAIL: blocked safe command (${okCmd})` : 'PASS: allowed safe command');

  for (const c of checks) console.log(c);
  const failed = checks.some((c) => c.startsWith('FAIL:'));
  process.exit(failed ? 1 : 0);
}

function scanDirectory(rootDir, maxDepth = 2, limit = 30) {
  const results = [];
  function walk(dir, depth) {
    if (depth > maxDepth || results.length >= limit) return;
    let entries = [];
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const ent of entries) {
      if (results.length >= limit) break;
      if (IGNORED_DIRS.has(ent.name)) continue;
      const full = path.join(dir, ent.name);
      const rel = path.relative(rootDir, full);
      if (ent.isDirectory()) {
        walk(full, depth + 1);
      } else {
        results.push(rel);
      }
    }
  }
  walk(rootDir, 0);
  return results;
}

function findMediaFiles(rootDir) {
  const media = [];
  try {
    for (const ent of fs.readdirSync(rootDir, { withFileTypes: true })) {
      if (ent.isFile() && MEDIA_EXTS.has(path.extname(ent.name).toLowerCase())) {
        media.push(ent.name);
      }
    }
  } catch {}
  return media;
}

function buildDeterministicContext(userMessage, cwd) {
  const files = scanDirectory(cwd, 2, 30);
  const parts = [`Current working directory: ${cwd}`];
  parts.push(files.length > 0 ? `Files (max 30): ${files.join(', ')}` : 'Files: (empty directory)');

  const mediaKeywords = /(ffmpeg|video|audio|clip|cut|crop|9:16|مونتاج|فيديو|صوت|قص|حول|دمج)/i;
  if (mediaKeywords.test(userMessage)) {
    const media = findMediaFiles(cwd);
    if (media.length > 0) {
      parts.push(`Detected media files in cwd: ${media.join(', ')}`);
    }
  }

  if (isAllowedDrive(cwd)) {
    const lowerMsg = userMessage.toLowerCase();
    const attached = [];
    for (const rel of files) {
      if (attached.length >= 2) break;
      const base = path.basename(rel).toLowerCase();
      if (lowerMsg.includes(rel.toLowerCase()) || lowerMsg.includes(base)) {
        const ext = path.extname(rel).toLowerCase();
        if (TEXT_EXTS.has(ext) || !ext) {
          try {
            const content = fs.readFileSync(path.join(cwd, rel), 'utf8').slice(0, 6000);
            attached.push(`--- AUTO-ATTACHED FILE: ${rel} ---\n${content}\n--- END FILE ---`);
          } catch {}
        }
      }
    }
    if (attached.length > 0) parts.push(attached.join('\n'));
  }

  return parts.join('\n');
}

function buildCliSystemPrompt(cwd) {
  const driveNotice = isAllowedDrive(cwd)
    ? `Working directory is inside allowed partition ${INSTALL_DRIVE.toUpperCase()}:\\; file/command actions are allowed with user confirmation.`
    : `Working directory is outside allowed partition ${INSTALL_DRIVE.toUpperCase()}:\\; answer in chat ONLY and NEVER emit <READ>, <WRITE>, or <RUN>.`;
  return [
    'You are Nedjem (powered by Qwen3.5-0.8B offline), a precise terminal coding & media assistant.',
    'STRICT RULE: ALWAYS reply strictly in concise, clear ENGLISH ONLY. NEVER output Arabic characters even if the user writes in Arabic or Franco-Arabic.',
    'Never guess APIs, filenames, or facts; say "Cannot verify" if uncertain.',
    driveNotice,
    'ONLY when an action is truly needed, emit one XML block:',
    '- <READ>relative/path</READ> to inspect a file in cwd.',
    '- <WRITE path="relative/path">full updated file content</WRITE> to create/update a file.',
    '- <RUN>exact command</RUN> to run a single shell/ffmpeg command in cwd.',
  ].join('\n');
}

async function isServerHealthy() {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 2000);
  try {
    const res = await fetch(`${API_BASE}/api/health`, { signal: controller.signal });
    if (!res.ok) return false;
    const data = await res.json();
    return Boolean(data.ok && data.koboldUp);
  } catch {
    return false;
  } finally {
    clearTimeout(timer);
  }
}

async function ensureSharedServer() {
  if (await isServerHealthy()) return;
  console.log('[Nedjem] Starting offline engine (headless)...');
  const child = spawn('cmd.exe', ['/c', START_BAT, '--headless'], {
    detached: true,
    stdio: 'ignore',
    windowsHide: true,
  });
  child.unref();

  const deadline = Date.now() + 90000;
  while (Date.now() < deadline) {
    await new Promise((r) => setTimeout(r, 2000));
    if (await isServerHealthy()) {
      console.log('[Nedjem] Engine ready.');
      return;
    }
  }
  throw new Error('Timed out waiting for Nedjem server at http://127.0.0.1:5050');
}

async function callModel(messages) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 180000);
  try {
    const res = await fetch(`${API_BASE}/v1/chat/completions`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model: 'qwen3.5-0.8b-local',
        messages,
        max_tokens: 1024,
        chat_template_kwargs: { enable_thinking: false },
        stream: false,
      }),
      signal: controller.signal,
    });
    if (!res.ok) {
      throw new Error(`API HTTP ${res.status}: ${await res.text()}`);
    }
    const data = await res.json();
    const msg = data?.choices?.[0]?.message || {};
    let reply = String(msg.content || '').trim() || String(msg.reasoning_content || '').trim();
    if (!reply) {
      throw new Error('Model returned an empty response.');
    }

    if (/[\u0600-\u06FF]/.test(reply)) {
      const retryRes = await fetch(`${API_BASE}/v1/chat/completions`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          model: 'qwen3.5-0.8b-local',
          messages: [
            { role: 'system', content: 'Translate or rewrite the text strictly into clear English only. Output zero Arabic characters.' },
            { role: 'user', content: reply },
          ],
          max_tokens: 512,
          chat_template_kwargs: { enable_thinking: false },
          stream: false,
        }),
        signal: controller.signal,
      });
      if (retryRes.ok) {
        const retryData = await retryRes.json();
        const rMsg = retryData?.choices?.[0]?.message || {};
        const rewritten = String(rMsg.content || '').trim() || String(rMsg.reasoning_content || '').trim();
        if (rewritten) reply = rewritten;
      }
      if (/[\u0600-\u06FF]/.test(reply)) {
        reply = reply.replace(/[\u0600-\u06FF]+/g, '').replace(/\s{2,}/g, ' ').trim() || 'I am Nedjem (powered by Qwen3.5-0.8B offline).';
      }
    }
    return reply;
  } finally {
    clearTimeout(timer);
  }
}

function askQuestion(rl, prompt) {
  if (!rl) return Promise.resolve('n');
  return new Promise((resolve) => rl.question(prompt, (ans) => resolve(ans.trim())));
}

async function handleXmlActions(reply, history, cwd, rl, isInteractive) {
  let currentReply = reply;
  for (let hop = 0; hop < 3; hop += 1) {
    const readMatch = currentReply.match(/<READ>\s*([\s\S]*?)\s*<\/READ>/i);
    if (!readMatch) break;

    const target = readMatch[1].trim();
    let obs;
    try {
      const safePath = resolveSafeCwdPath(cwd, target);
      obs = `File ${target}:\n${fs.readFileSync(safePath, 'utf8').slice(0, 6000)}`;
    } catch (err) {
      obs = err.message;
    }
    history.push({ role: 'assistant', content: currentReply });
    history.push({ role: 'user', content: `${obs}\n\nRespond strictly in concise English.` });
    currentReply = await callModel(history);
  }

  console.log(`\n${currentReply.replace(/<(WRITE|RUN|READ)[\s\S]*?<\/\1>/gi, '').trim() || '(Action proposed below)'}`);

  const writeMatch = currentReply.match(/<WRITE\s+path=["']([^"']+)["']\s*>([\s\S]*?)<\/WRITE>/i);
  if (writeMatch) {
    const relTarget = writeMatch[1].trim();
    const newContent = writeMatch[2].replace(/^\r?\n/, '');
    try {
      const safePath = resolveSafeCwdPath(cwd, relTarget);
      const exists = fs.existsSync(safePath);
      const oldLines = exists ? fs.readFileSync(safePath, 'utf8').split(/\r?\n/).length : 0;
      const newLines = newContent.split(/\r?\n/).length;
      console.log(`\n[Proposed File Edit] ${relTarget} (lines: ${oldLines} -> ${newLines})`);
      if (exists && oldLines > 5 && newLines < oldLines * 0.6) {
        console.log('[WARNING] New content is less than 60% of original line count!');
      }
      console.log(newContent.split(/\r?\n/).slice(0, 12).join('\n'));
      if (!isInteractive) {
        console.log('Skipped confirmation in one-shot mode. Run interactive `nedjem` to apply.');
      } else {
        const ans = await askQuestion(rl, `Apply edit to ${relTarget}? (y/N): `);
        if (/^y(es)?$/i.test(ans)) {
          fs.mkdirSync(path.dirname(safePath), { recursive: true });
          if (exists) fs.copyFileSync(safePath, `${safePath}.bak`);
          fs.writeFileSync(safePath, newContent, 'utf8');
          console.log(`Applied edit to ${relTarget}${exists ? ` (backup: ${relTarget}.bak)` : ''}.`);
        } else {
          console.log('Edit cancelled.');
        }
      }
    } catch (err) {
      console.log(err.message);
    }
  }

  const runMatch = currentReply.match(/<RUN>([\s\S]*?)<\/RUN>/i);
  if (runMatch) {
    const cmdStr = runMatch[1].trim();
    const blockErr = isDangerousCommand(cmdStr, cwd);
    if (blockErr) {
      console.log(`\n${blockErr}`);
      return currentReply;
    }
    console.log(`\n[Proposed Command] ${cmdStr}`);
    if (!isInteractive) {
      console.log('Skipped confirmation in one-shot mode. Run interactive `nedjem` to execute.');
    } else {
      const ans = await askQuestion(rl, 'Run this command in current folder? (y/N): ');
      if (/^y(es)?$/i.test(ans)) {
        const res = spawnSync(cmdStr, { cwd, shell: true, encoding: 'utf8' });
        if (res.stdout) console.log(res.stdout);
        if (res.stderr) console.error(res.stderr);
        if (res.status !== 0) {
          const fixAns = await askQuestion(rl, `Command exited with code ${res.status}. Send error to Nedjem to fix? (y/N): `);
          if (/^y(es)?$/i.test(fixAns)) {
            history.push({ role: 'assistant', content: currentReply });
            history.push({ role: 'user', content: `Command failed (exit ${res.status}):\n${(res.stderr || res.stdout || '').slice(0, 3000)}\nSuggest fix in concise English.` });
            const fixReply = await callModel(history);
            console.log(`\n${fixReply}`);
          }
        }
      } else {
        console.log('Command cancelled.');
      }
    }
  }

  return currentReply;
}

async function processTurn(userInput, history, cwd, rl, isInteractive) {
  const ctx = buildDeterministicContext(userInput, cwd);
  const systemPrompt = buildCliSystemPrompt(cwd);
  if (history.length === 0) {
    history.push({ role: 'system', content: systemPrompt });
  }
  history.push({ role: 'user', content: `[Workspace Context]\n${ctx}\n\n[User Request]\n${userInput}` });
  const reply = await callModel(history);
  const finalReply = await handleXmlActions(reply, history, cwd, rl, isInteractive);
  history.push({ role: 'assistant', content: finalReply });
  if (history.length > 15) {
    history.splice(1, history.length - 15);
  }
}

async function main() {
  const args = process.argv.slice(2);
  if (args.includes('--self-test-guard')) {
    runGuardSelfTest();
    return;
  }

  const cwd = process.cwd();
  await ensureSharedServer();

  const oneShotPrompt = args.join(' ').trim();
  const history = [];

  if (oneShotPrompt) {
    await processTurn(oneShotPrompt, history, cwd, null, false);
    return;
  }

  console.log(`Nedjem CLI (English-Only Terminal) | CWD: ${cwd}`);
  if (!isAllowedDrive(cwd)) {
    console.log(`Host Protection: Folder outside partition ${INSTALL_DRIVE.toUpperCase()}:\\ detected. Chat allowed; file edits and commands are blocked.`);
  }
  console.log('Type your request naturally, "clear" to reset context, or "exit" to quit.\n');

  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  while (true) {
    const line = await askQuestion(rl, 'nedjem> ');
    if (!line) continue;
    if (line.toLowerCase() === 'exit' || line.toLowerCase() === 'quit') break;
    if (line.toLowerCase() === 'clear') {
      history.length = 0;
      console.log('Context cleared.\n');
      continue;
    }
    try {
      await processTurn(line, history, cwd, rl, true);
      console.log('');
    } catch (err) {
      console.error(`Error: ${err.message}\n`);
    }
  }
  rl.close();
}

main().catch((err) => {
  console.error(`Fatal error: ${err.message}`);
  process.exit(1);
});
