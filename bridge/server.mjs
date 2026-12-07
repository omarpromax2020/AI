import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT_DIR = path.resolve(__dirname, '..');
const INSTALL_DRIVE = (path.win32.parse(ROOT_DIR).root.slice(0, 1) || 'd').toLowerCase();
const HOST = '127.0.0.1';
const PORT = 5050;
const KOBOLD_BASE = 'http://127.0.0.1:5001';
const DEFAULT_WORKSPACE = path.join(ROOT_DIR, 'workspace');
const CHATS_DIR = path.join(DEFAULT_WORKSPACE, 'chats');
const APP_SYSTEM_PROMPT_PATH = path.join(ROOT_DIR, 'app', 'system_prompt.txt');
const LEGACY_SYSTEM_PROMPT_PATH = path.join(ROOT_DIR, 'system_prompt.txt');
const POINTER_FILE_PATH = path.join(ROOT_DIR, 'settings_pointer.json');

function resolveSettingsDir() {
  try {
    if (fs.existsSync(POINTER_FILE_PATH)) {
      const ptr = JSON.parse(fs.readFileSync(POINTER_FILE_PATH, 'utf8').replace(/^\uFEFF/, ''));
      if (ptr?.settingsDir && typeof ptr.settingsDir === 'string') {
        return path.win32.resolve(ptr.settingsDir);
      }
    }
  } catch {}
  const localAppData = process.env.LOCALAPPDATA;
  if (localAppData && fs.existsSync(path.join(localAppData, 'Nedjem', 'settings.json'))) {
    return path.join(localAppData, 'Nedjem');
  }
  return path.join(ROOT_DIR, 'mcp');
}

const SETTINGS_DIR = resolveSettingsDir();
const SETTINGS_FILE_PATH = path.join(SETTINGS_DIR, 'settings.json');
const MCP_CONFIG_PATH = path.join(SETTINGS_DIR, 'mcp_config.json');
const PID_FILE_PATH = path.join(ROOT_DIR, 'tmp', 'bridge.pid');
const VERSION_FILE_PATH = path.join(ROOT_DIR, 'version.json');
const NODE_EXE_PATH = path.join(ROOT_DIR, 'runtime', 'node', 'node.exe');
const UPDATE_PS1_PATH = path.join(ROOT_DIR, 'app', 'Update_Nedjem.ps1');
const STOP_BAT_PATH = path.join(ROOT_DIR, 'app', 'Stop_Nedjem.bat');
const INDEX_HTML_PATH = path.join(__dirname, 'index.html');
const MODEL_ID = 'qwen3.5-0.8b-local';
const MAX_TOOL_HOPS = 4;
const KOBOLD_TIMEOUT_MS = 180000;

const LOCKED_SAMPLING = Object.freeze({
  temperature: 0.2,
  top_p: 0.85,
  min_p: 0.05,
  repeat_penalty: 1.1,
});

const COMPACT_TOOL_SPECS = Object.freeze({
  list_directory: {
    description: 'List files and folders in a directory.',
    props: ['path'],
    required: ['path'],
  },
  read_text_file: {
    description: 'Read a UTF-8 text file.',
    props: ['path', 'head', 'tail'],
    required: ['path'],
  },
  write_file: {
    description: 'Create or overwrite a text file.',
    props: ['path', 'content'],
    required: ['path', 'content'],
  },
  edit_file: {
    description: 'Make line-based edits to a text file.',
    props: ['path', 'edits'],
    required: ['path', 'edits'],
  },
  search_files: {
    description: 'Search files by glob/name pattern.',
    props: ['path', 'pattern'],
    required: ['path', 'pattern'],
  },
  read_graph: {
    description: 'Read the persistent knowledge memory graph.',
    props: [],
    required: [],
  },
});

const IGNORED_SCAN_DIRS = new Set(['node_modules', '.git', 'build', '.gradle', 'dist', '__pycache__']);

let activeWorkspace = DEFAULT_WORKSPACE;
let mcpConfigData = { mcpServers: {} };
const mcpClients = new Map();
const mcpServerStatus = {};
const toolRegistry = new Map();
const pendingDecisions = new Map();

function writePidFile() {
  fs.mkdirSync(path.dirname(PID_FILE_PATH), { recursive: true });
  fs.writeFileSync(PID_FILE_PATH, String(process.pid), 'utf8');
}

function removePidFile() {
  try {
    if (fs.existsSync(PID_FILE_PATH)) fs.unlinkSync(PID_FILE_PATH);
  } catch {}
}

function ensureDirectories() {
  fs.mkdirSync(DEFAULT_WORKSPACE, { recursive: true });
  fs.mkdirSync(CHATS_DIR, { recursive: true });
  fs.mkdirSync(path.join(DEFAULT_WORKSPACE, 'repos'), { recursive: true });
}

function readSettingsJson() {
  try {
    if (!fs.existsSync(SETTINGS_FILE_PATH)) return {};
    return JSON.parse(fs.readFileSync(SETTINGS_FILE_PATH, 'utf8').replace(/^\uFEFF/, ''));
  } catch {
    return {};
  }
}

function saveSettingsJson(patch) {
  try {
    fs.mkdirSync(SETTINGS_DIR, { recursive: true });
    const next = { ...readSettingsJson(), ...patch };
    fs.writeFileSync(SETTINGS_FILE_PATH, JSON.stringify(next, null, 2), 'utf8');
  } catch {}
}

function readVersionMeta() {
  const fallback = { name: 'Nedjem', version: '1.0.1', repo: 'omarpromax2020/AI' };
  try {
    if (!fs.existsSync(VERSION_FILE_PATH)) return fallback;
    const raw = JSON.parse(fs.readFileSync(VERSION_FILE_PATH, 'utf8').replace(/^\uFEFF/, ''));
    return {
      name: String(raw?.name || fallback.name),
      version: String(raw?.version || fallback.version).replace(/^v/i, ''),
      repo: String(raw?.repo || fallback.repo),
    };
  } catch {
    return fallback;
  }
}

function compareSemver(a, b) {
  const pa = String(a || '0').replace(/^v/i, '').split('.').map((n) => parseInt(n, 10) || 0);
  const pb = String(b || '0').replace(/^v/i, '').split('.').map((n) => parseInt(n, 10) || 0);
  const len = Math.max(pa.length, pb.length);
  for (let i = 0; i < len; i += 1) {
    const va = pa[i] || 0;
    const vb = pb[i] || 0;
    if (va > vb) return 1;
    if (va < vb) return -1;
  }
  return 0;
}

function readSystemPrompt() {
  try {
    if (fs.existsSync(APP_SYSTEM_PROMPT_PATH)) {
      return fs.readFileSync(APP_SYSTEM_PROMPT_PATH, 'utf8').trim();
    }
    return fs.readFileSync(LEGACY_SYSTEM_PROMPT_PATH, 'utf8').trim();
  } catch {
    return 'You are Nedjem (Qwen3.5-0.8B offline). Reply concisely and say "Cannot verify" if unsure.';
  }
}

function sanitizeChatId(rawId) {
  const cleaned = String(rawId || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 64);
  return cleaned || `chat_${Date.now()}_${crypto.randomBytes(3).toString('hex')}`;
}

function getChatFilePath(chatId) {
  return path.join(CHATS_DIR, `${sanitizeChatId(chatId)}.json`);
}

function loadChat(chatId) {
  const filePath = getChatFilePath(chatId);
  if (!fs.existsSync(filePath)) return null;
  try {
    return JSON.parse(fs.readFileSync(filePath, 'utf8'));
  } catch {
    return null;
  }
}

function saveChat(chatObj) {
  const safeId = sanitizeChatId(chatObj.id);
  const payload = {
    id: safeId,
    title: String(chatObj.title || 'New Chat').slice(0, 80),
    createdAt: chatObj.createdAt || new Date().toISOString(),
    updatedAt: new Date().toISOString(),
    messages: Array.isArray(chatObj.messages) ? chatObj.messages : [],
  };
  fs.writeFileSync(getChatFilePath(safeId), JSON.stringify(payload, null, 2), 'utf8');
  return payload;
}

function listChats() {
  if (!fs.existsSync(CHATS_DIR)) return [];
  const files = fs.readdirSync(CHATS_DIR).filter((f) => f.endsWith('.json'));
  const items = [];
  for (const f of files) {
    try {
      const data = JSON.parse(fs.readFileSync(path.join(CHATS_DIR, f), 'utf8'));
      items.push({
        id: data.id || f.replace(/\.json$/, ''),
        title: data.title || 'Untitled Chat',
        updatedAt: data.updatedAt || data.createdAt || '',
        messageCount: Array.isArray(data.messages) ? data.messages.length : 0,
      });
    } catch {}
  }
  items.sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
  return items;
}

function isPathAllowedForPartition(resolvedPath) {
  if (INSTALL_DRIVE === 'c') {
    const normWs = path.win32.normalize(DEFAULT_WORKSPACE).toLowerCase().replace(/\\+$/, '');
    const lowerRes = path.win32.normalize(resolvedPath).toLowerCase();
    return lowerRes === normWs || lowerRes.startsWith(`${normWs}\\`);
  }
  const drivePrefix = `${INSTALL_DRIVE}:\\`;
  return path.win32.normalize(resolvedPath).toLowerCase().startsWith(drivePrefix);
}

function validateWorkspacePath(rawPath) {
  if (typeof rawPath !== 'string' || !rawPath.trim()) {
    throw new Error('Host Protection: Workspace path is required.');
  }
  const trimmed = rawPath.trim().replace(/^["']|["']$/g, '');
  if (trimmed.startsWith('\\\\') || trimmed.startsWith('//')) {
    throw new Error('Host Protection: UNC network paths are blocked.');
  }
  if (/(^|[\\/])\.\.([\\/]|$)/.test(trimmed)) {
    throw new Error('Host Protection: Path traversal (..) is blocked.');
  }
  const resolved = path.win32.resolve(trimmed);
  if (!isPathAllowedForPartition(resolved)) {
    const scopeDesc = INSTALL_DRIVE === 'c'
      ? `inside ${DEFAULT_WORKSPACE}`
      : `strictly on drive ${INSTALL_DRIVE.toUpperCase()}:\\`;
    throw new Error(`Host Protection: Workspace must be ${scopeDesc} (rejected: ${resolved})`);
  }
  if (!fs.existsSync(resolved) || !fs.statSync(resolved).isDirectory()) {
    throw new Error(`Host Protection: Directory does not exist (${resolved})`);
  }
  return resolved;
}

function isPathInsideRoot(rawValue, rootDir) {
  if (typeof rawValue !== 'string') return false;
  const trimmed = rawValue.trim();
  if (!trimmed) return false;
  if (trimmed.startsWith('\\\\') || trimmed.startsWith('//')) return false;
  if (/(^|[\\/])\.\.([\\/]|$)/.test(trimmed)) return false;

  const driveMatch = trimmed.match(/^([a-zA-Z]):/);
  if (driveMatch && driveMatch[1].toLowerCase() !== INSTALL_DRIVE) return false;

  const normalizedRoot = path.win32.normalize(rootDir).toLowerCase().replace(/\\+$/, '');
  const resolved = path.win32.isAbsolute(trimmed)
    ? path.win32.normalize(trimmed)
    : path.win32.resolve(rootDir, trimmed);
  const lowerResolved = resolved.toLowerCase();

  return (lowerResolved === normalizedRoot || lowerResolved.startsWith(`${normalizedRoot}\\`)) && isPathAllowedForPartition(resolved);
}

function validateToolArguments(serverName, toolName, args) {
  const pathKeyPattern = /path|dir|file|source|dest|destination|target/i;
  const jailRoot = serverName === 'filesystem' ? activeWorkspace : DEFAULT_WORKSPACE;

  function inspect(val, keyName = '') {
    if (val === null || val === undefined) return;
    if (Array.isArray(val)) {
      for (const item of val) inspect(item, keyName);
      return;
    }
    if (typeof val === 'object') {
      for (const [k, v] of Object.entries(val)) inspect(v, k);
      return;
    }
    if (typeof val !== 'string') return;

    const looksLikePath =
      serverName === 'filesystem' ||
      pathKeyPattern.test(keyName) ||
      /^[a-zA-Z]:[\\/]/.test(val) ||
      /(^|[\\/])\.\.([\\/]|$)/.test(val);

    if (!looksLikePath) return;
    if (serverName !== 'filesystem' && !pathKeyPattern.test(keyName) && !/^[a-zA-Z]:/.test(val) && !val.includes('..')) {
      return;
    }

    if (!isPathInsideRoot(val, jailRoot)) {
      throw new Error(`Host Protection: Path denied outside ${jailRoot} (${toolName}: "${val}")`);
    }
  }

  inspect(args, '');
}

function buildCompactOpenAITools() {
  const tools = [];
  for (const [toolName, spec] of Object.entries(COMPACT_TOOL_SPECS)) {
    const entry = toolRegistry.get(toolName);
    if (!entry) continue;
    const origProps = entry.inputSchema?.properties || {};
    const trimmedProps = {};
    for (const pName of spec.props) {
      if (origProps[pName]) {
        trimmedProps[pName] = { type: origProps[pName].type || 'string' };
        if (origProps[pName].items) trimmedProps[pName].items = origProps[pName].items;
      } else {
        trimmedProps[pName] = { type: pName === 'edits' ? 'array' : 'string' };
      }
    }
    tools.push({
      type: 'function',
      function: {
        name: toolName,
        description: spec.description,
        parameters: {
          type: 'object',
          properties: trimmedProps,
          ...(spec.required.length > 0 ? { required: spec.required } : {}),
        },
      },
    });
  }
  return tools;
}

async function connectMcpServer(serverName, spec) {
  try {
    const transport = new StdioClientTransport({
      command: spec.command,
      args: Array.isArray(spec.args) ? spec.args : [],
      env: { ...process.env, ...(spec.env || {}) },
      stderr: 'pipe',
    });
    const client = new Client({ name: 'nedjem-bridge', version: readVersionMeta().version }, { capabilities: {} });
    await client.connect(transport);
    const listRes = await client.listTools();
    const tools = Array.isArray(listRes?.tools) ? listRes.tools : [];
    for (const tool of tools) {
      toolRegistry.set(tool.name, {
        serverName,
        name: tool.name,
        description: tool.description || '',
        inputSchema: tool.inputSchema || { type: 'object', properties: {} },
      });
    }
    mcpClients.set(serverName, client);
    mcpServerStatus[serverName] = { connected: true, tools: tools.map((t) => t.name) };
    console.log(`[MCP] Connected "${serverName}" (${tools.length} tools)`);
  } catch (err) {
    mcpServerStatus[serverName] = { connected: false, error: err.message };
    console.error(`[MCP] Failed "${serverName}":`, err.message);
  }
}

function buildMcpConfig(workspaceDir) {
  const nodeCmd = fs.existsSync(NODE_EXE_PATH) ? NODE_EXE_PATH : process.execPath;
  const nmDir = path.join(__dirname, 'node_modules');
  return {
    mcpServers: {
      filesystem: {
        command: nodeCmd,
        args: [path.join(nmDir, '@modelcontextprotocol', 'server-filesystem', 'dist', 'index.js'), workspaceDir],
      },
      'sequential-thinking': {
        command: nodeCmd,
        args: [path.join(nmDir, '@modelcontextprotocol', 'server-sequential-thinking', 'dist', 'index.js')],
      },
      memory: {
        command: nodeCmd,
        args: [path.join(nmDir, '@modelcontextprotocol', 'server-memory', 'dist', 'index.js')],
        env: {
          MEMORY_FILE_PATH: path.join(DEFAULT_WORKSPACE, 'memory.json'),
        },
      },
    },
  };
}

function ensureMcpConfig(workspaceDir = activeWorkspace) {
  const cfg = buildMcpConfig(workspaceDir);
  fs.mkdirSync(path.dirname(MCP_CONFIG_PATH), { recursive: true });
  fs.writeFileSync(MCP_CONFIG_PATH, JSON.stringify(cfg, null, 2), 'utf8');
  return cfg;
}

async function initMcpServers() {
  const savedCfg = readSettingsJson();
  if (savedCfg?.activeWorkspace) {
    try {
      activeWorkspace = validateWorkspacePath(savedCfg.activeWorkspace);
    } catch {}
  }
  mcpConfigData = ensureMcpConfig(activeWorkspace);
  const servers = mcpConfigData.mcpServers || {};
  for (const [serverName, spec] of Object.entries(servers)) {
    await connectMcpServer(serverName, spec);
  }
}

async function restartFilesystemMcp(newWorkspace) {
  mcpConfigData = ensureMcpConfig(newWorkspace);
  const fsSpec = mcpConfigData?.mcpServers?.filesystem;
  if (!fsSpec) throw new Error('Filesystem MCP configuration missing.');

  const oldClient = mcpClients.get('filesystem');
  if (oldClient) {
    try { await oldClient.close(); } catch {}
    mcpClients.delete('filesystem');
  }
  for (const [toolName, entry] of toolRegistry.entries()) {
    if (entry.serverName === 'filesystem') toolRegistry.delete(toolName);
  }

  const entrypoint = fsSpec.args?.[0];
  if (!entrypoint) throw new Error('Filesystem MCP entrypoint missing.');
  const updatedSpec = { ...fsSpec, args: [entrypoint, newWorkspace] };
  await connectMcpServer('filesystem', updatedSpec);
  if (!mcpServerStatus.filesystem?.connected) {
    throw new Error(mcpServerStatus.filesystem?.error || 'Failed to restart filesystem MCP');
  }
  activeWorkspace = newWorkspace;
  saveSettingsJson({ activeWorkspace });
}

function scanWorkspaceFiles(rootDir, maxDepth = 2, limit = 40) {
  const files = [];
  function walk(dir, depth) {
    if (depth > maxDepth || files.length >= limit) return;
    let entries = [];
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
    for (const ent of entries) {
      if (files.length >= limit) break;
      if (IGNORED_SCAN_DIRS.has(ent.name)) continue;
      const full = path.join(dir, ent.name);
      if (ent.isDirectory()) walk(full, depth + 1);
      else files.push(path.relative(rootDir, full));
    }
  }
  walk(rootDir, 0);
  return files;
}

function pickFolderDialog(startDir) {
  return new Promise((resolve, reject) => {
    const escapedStart = String(startDir || DEFAULT_WORKSPACE).replace(/'/g, "''");
    const psScript = `
Add-Type -AssemblyName System.Windows.Forms
[System.Windows.Forms.Application]::EnableVisualStyles()
$owner = New-Object System.Windows.Forms.Form
$owner.TopMost = $true
$owner.StartPosition = 'Manual'
$owner.Location = New-Object System.Drawing.Point(-32000, -32000)
$owner.ShowInTaskbar = $false
$dlg = New-Object System.Windows.Forms.FolderBrowserDialog
$dlg.Description = 'Select Nedjem Workspace Folder (Drive ${INSTALL_DRIVE.toUpperCase()}:\\)'
$dlg.SelectedPath = '${escapedStart}'
$dlg.ShowNewFolderButton = $true
$res = $dlg.ShowDialog($owner)
$owner.Dispose()
if ($res -eq [System.Windows.Forms.DialogResult]::OK -and $dlg.SelectedPath) {
  Write-Output $dlg.SelectedPath
} else {
  Write-Output '__CANCELLED__'
}
`;
    const child = spawn('powershell.exe', ['-NoProfile', '-STA', '-Command', psScript], { windowsHide: false });
    let stdout = '';
    let stderr = '';
    child.stdout.on('data', (d) => { stdout += d.toString(); });
    child.stderr.on('data', (d) => { stderr += d.toString(); });
    child.on('error', (err) => reject(err));
    child.on('close', (code) => {
      if (code !== 0 && !stdout.trim()) {
        return reject(new Error(stderr.trim() || `Folder picker exited with code ${code}`));
      }
      const line = stdout.trim().split(/\r?\n/).pop() || '__CANCELLED__';
      resolve(line === '__CANCELLED__' ? null : line);
    });
  });
}

async function executeMcpTool(toolName, rawArgs) {
  const entry = toolRegistry.get(toolName);
  if (!entry) throw new Error(`Unknown MCP tool: ${toolName}`);
  const args = rawArgs && typeof rawArgs === 'object' ? rawArgs : {};
  validateToolArguments(entry.serverName, toolName, args);

  const client = mcpClients.get(entry.serverName);
  if (!client) throw new Error(`MCP server "${entry.serverName}" is not connected`);
  const result = await client.callTool({ name: toolName, arguments: args });
  const textParts = [];
  if (Array.isArray(result?.content)) {
    for (const block of result.content) {
      if (block?.type === 'text') textParts.push(block.text);
      else textParts.push(JSON.stringify(block));
    }
  }
  const outputText = textParts.join('\n') || JSON.stringify(result);
  if (result?.isError) throw new Error(outputText);
  return outputText;
}

function stripThinkTags(content) {
  const raw = String(content || '');
  const thinkMatches = [];
  const cleaned = raw
    .replace(/<think>([\s\S]*?)<\/think>/gi, (_, inner) => {
      if (inner.trim()) thinkMatches.push(inner.trim());
      return '';
    })
    .replace(/<think>[\s\S]*$/i, (match) => {
      const inner = match.replace(/^<think>/i, '').trim();
      if (inner) thinkMatches.push(inner);
      return '';
    })
    .trim();

  return { text: cleaned, reasoning: thinkMatches.join('\n').trim() };
}

function extractAssistantText(choiceMsg) {
  const { text, reasoning } = stripThinkTags(choiceMsg?.content || '');
  if (text) return text;
  if (reasoning) return reasoning;
  const rc = stripThinkTags(choiceMsg?.reasoning_content || '');
  if (rc.text) return rc.text;
  if (rc.reasoning) return rc.reasoning;
  return '';
}

function extractFallbackToolCalls(text) {
  if (!text) return [];
  const calls = [];
  const patterns = [
    /<tool_call>\s*([\s\S]*?)\s*<\/tool_call>/gi,
    /```(?:json)?\s*(\{[\s\S]*?\})\s*```/gi,
  ];
  for (const regex of patterns) {
    let match;
    while ((match = regex.exec(text)) !== null) {
      try {
        const parsed = JSON.parse(match[1]);
        const name = parsed.name || parsed.tool;
        const args = parsed.arguments || parsed.args || parsed.input || {};
        if (name && toolRegistry.has(name)) {
          calls.push({
            id: `call_${crypto.randomBytes(4).toString('hex')}`,
            name,
            arguments: typeof args === 'string' ? JSON.parse(args) : args,
          });
        }
      } catch {}
    }
  }
  return calls;
}

async function checkKoboldHealth() {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 2500);
  try {
    const res = await fetch(`${KOBOLD_BASE}/api/v1/model`, { signal: controller.signal });
    if (!res.ok) return { up: false, modelName: null };
    const data = await res.json();
    return { up: true, modelName: data?.result || null };
  } catch {
    return { up: false, modelName: null };
  } finally {
    clearTimeout(timer);
  }
}

async function callKobold(messages, options = {}) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), KOBOLD_TIMEOUT_MS);
  const onExternalAbort = () => controller.abort();
  if (options.signal) {
    if (options.signal.aborted) controller.abort();
    else options.signal.addEventListener('abort', onExternalAbort, { once: true });
  }

  try {
    const body = {
      model: options.model || MODEL_ID,
      messages,
      temperature: LOCKED_SAMPLING.temperature,
      top_p: LOCKED_SAMPLING.top_p,
      min_p: LOCKED_SAMPLING.min_p,
      repeat_penalty: LOCKED_SAMPLING.repeat_penalty,
      max_tokens: Number.isFinite(Number(options.max_tokens)) ? Number(options.max_tokens) : 1024,
      chat_template_kwargs: { enable_thinking: false },
      stream: Boolean(options.stream),
    };
    if (Array.isArray(options.tools) && options.tools.length > 0) {
      body.tools = options.tools;
      body.tool_choice = options.tool_choice || 'auto';
    }
    if (Array.isArray(options.stop) && options.stop.length > 0) {
      body.stop = options.stop;
    }

    const res = await fetch(`${KOBOLD_BASE}/v1/chat/completions`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
      signal: controller.signal,
    });
    if (!res.ok) {
      const errText = await res.text();
      throw new Error(`KoboldCpp HTTP ${res.status}: ${errText}`);
    }
    if (options.stream) return res;
    return await res.json();
  } finally {
    clearTimeout(timer);
    if (options.signal) options.signal.removeEventListener('abort', onExternalAbort);
  }
}

function buildToolSystemInstruction(useTools) {
  const base = readSystemPrompt();
  if (!useTools || toolRegistry.size === 0) return base;
  const compactTools = buildCompactOpenAITools();
  const toolSummary = compactTools
    .map((t) => `- ${t.function.name}: ${t.function.description}`)
    .join('\n');
  return `${base}\nActive workspace: ${activeWorkspace}\nTools (use ONLY inside ${activeWorkspace}):\n${toolSummary}\nIf needed without native tool_calls, output <tool_call>{"name":"tool_name","arguments":{...}}</tool_call>.`;
}

function extractTextContent(content) {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return String(content || '');
  return content
    .map((part) => {
      if (typeof part === 'string') return part;
      if (part?.type === 'text') return part.text || '';
      if (part?.type === 'tool_result') return typeof part.content === 'string' ? part.content : JSON.stringify(part.content);
      return JSON.stringify(part);
    })
    .join('\n');
}

function normalizeIncomingMessages(rawMessages, systemText) {
  const out = [{ role: 'system', content: systemText }];
  for (const m of rawMessages || []) {
    if (!m || m.role === 'system') continue;
    out.push({ role: m.role === 'assistant' ? 'assistant' : 'user', content: extractTextContent(m.content) });
  }
  return out;
}

function parsePendingToolCalls(choiceMessage, cleanedText) {
  const toolCalls = [];
  if (Array.isArray(choiceMessage?.tool_calls) && choiceMessage.tool_calls.length > 0) {
    for (const tc of choiceMessage.tool_calls) {
      const fnName = tc?.function?.name;
      if (!fnName) continue;
      let parsedArgs = {};
      try {
        parsedArgs = typeof tc.function.arguments === 'string'
          ? JSON.parse(tc.function.arguments || '{}')
          : (tc.function.arguments || {});
      } catch {
        parsedArgs = {};
      }
      toolCalls.push({
        id: tc.id || `call_${crypto.randomBytes(4).toString('hex')}`,
        name: fnName,
        arguments: parsedArgs,
      });
    }
  }
  if (toolCalls.length === 0) return extractFallbackToolCalls(cleanedText);
  return toolCalls;
}

async function executeToolBatch(state, calls, approved = true) {
  const resultsSummary = [];
  for (const call of calls) {
    if (!approved) {
      const deniedMsg = `User denied tool execution for ${call.name}.`;
      state.toolTrace.push({ tool: call.name, arguments: call.arguments, ok: false, output: deniedMsg });
      resultsSummary.push(`Tool ${call.name} DENIED by user.`);
      continue;
    }
    try {
      const output = await executeMcpTool(call.name, call.arguments);
      state.toolTrace.push({ tool: call.name, arguments: call.arguments, ok: true, output: output.slice(0, 4000) });
      resultsSummary.push(`Tool ${call.name} result:\n${output.slice(0, 3500)}`);
    } catch (err) {
      state.toolTrace.push({ tool: call.name, arguments: call.arguments, ok: false, output: err.message });
      resultsSummary.push(`Tool ${call.name} error: ${err.message}`);
    }
  }
  state.llmMessages.push({
    role: 'assistant',
    content: `Requested tools: ${calls.map((c) => c.name).join(', ')}`,
  });
  state.llmMessages.push({
    role: 'user',
    content: `Tool execution results:\n${resultsSummary.join('\n\n')}\n\nNow answer the user concisely based strictly on these results.`,
  });
}

async function runAgentLoop(state) {
  const openAITools = state.useTools ? buildCompactOpenAITools() : [];
  const exposedTools = openAITools.map((t) => t.function.name);

  while (state.hop < MAX_TOOL_HOPS) {
    state.hop += 1;
    const rawResp = await callKobold(state.llmMessages, {
      tools: openAITools,
      max_tokens: state.maxTokens,
    });
    const choiceMsg = rawResp?.choices?.[0]?.message || {};
    const extracted = extractAssistantText(choiceMsg);
    const calls = state.useTools ? parsePendingToolCalls(choiceMsg, extracted) : [];

    if (calls.length === 0) {
      if (!extracted) {
        throw new Error('Model returned an empty response.');
      }
      state.uiMessages.push({
        role: 'assistant',
        content: extracted,
        toolTrace: state.toolTrace,
        timestamp: new Date().toISOString(),
      });
      const saved = saveChat({
        id: state.chatId,
        title: state.title,
        createdAt: state.createdAt,
        messages: state.uiMessages,
      });
      return {
        status: 'completed',
        chatId: saved.id,
        reply: extracted,
        toolTrace: state.toolTrace,
        exposedTools,
        chat: saved,
      };
    }

    if (state.requireApproval && !state.approvedCurrentBatch) {
      const decisionId = crypto.randomBytes(8).toString('hex');
      state.pendingCalls = calls;
      pendingDecisions.set(decisionId, state);
      return {
        status: 'approval_required',
        decisionId,
        chatId: state.chatId,
        pendingTools: calls,
        toolTrace: state.toolTrace,
        exposedTools,
      };
    }

    state.approvedCurrentBatch = false;
    await executeToolBatch(state, calls);
  }

  const fallbackReply = 'Reached tool step limit. Here are the verified tool results so far.';
  state.uiMessages.push({
    role: 'assistant',
    content: fallbackReply,
    toolTrace: state.toolTrace,
    timestamp: new Date().toISOString(),
  });
  const saved = saveChat({
    id: state.chatId,
    title: state.title,
    createdAt: state.createdAt,
    messages: state.uiMessages,
  });
  return {
    status: 'completed',
    chatId: saved.id,
    reply: fallbackReply,
    toolTrace: state.toolTrace,
    exposedTools,
    chat: saved,
  };
}

class ThinkTagStreamFilter {
  constructor() {
    this.inThink = false;
    this.buffer = '';
  }

  push(chunk) {
    this.buffer += chunk;
    let out = '';
    while (this.buffer.length > 0) {
      if (this.inThink) {
        const endIdx = this.buffer.indexOf('</think>');
        if (endIdx === -1) {
          if (this.buffer.length > 16) this.buffer = this.buffer.slice(-16);
          break;
        }
        this.buffer = this.buffer.slice(endIdx + 8);
        this.inThink = false;
      } else {
        const startIdx = this.buffer.indexOf('<think>');
        if (startIdx === -1) {
          const safeLen = Math.max(0, this.buffer.length - 6);
          if (safeLen === 0) break;
          out += this.buffer.slice(0, safeLen);
          this.buffer = this.buffer.slice(safeLen);
          break;
        }
        out += this.buffer.slice(0, startIdx);
        this.buffer = this.buffer.slice(startIdx + 7);
        this.inThink = true;
      }
    }
    return out;
  }

  flush() {
    if (this.inThink) {
      this.buffer = '';
      return '';
    }
    const rest = this.buffer;
    this.buffer = '';
    return rest;
  }
}

async function handleStreamingChat(req, res, ctx) {
  setCorsHeaders(res);
  res.writeHead(200, {
    'Content-Type': 'text/event-stream; charset=utf-8',
    'Cache-Control': 'no-cache',
    Connection: 'keep-alive',
  });

  const sendEvent = (obj) => {
    if (!res.writableEnded) res.write(`data: ${JSON.stringify(obj)}\n\n`);
  };

  const abortController = new AbortController();
  const onAbort = () => abortController.abort();
  req.on('close', onAbort);

  sendEvent({ type: 'meta', chatId: ctx.chatId });

  try {
    const upstream = await callKobold(ctx.llmMessages, {
      stream: true,
      max_tokens: ctx.maxTokens,
      signal: abortController.signal,
    });

    if (!upstream.body) {
      throw new Error('KoboldCpp returned an empty stream.');
    }

    const decoder = new TextDecoder();
    const filter = new ThinkTagStreamFilter();
    let sseBuf = '';
    let visibleReply = '';
    let reasoningFallback = '';

    for await (const rawChunk of upstream.body) {
      if (abortController.signal.aborted) break;
      sseBuf += decoder.decode(rawChunk, { stream: true });
      const lines = sseBuf.split(/\r?\n/);
      sseBuf = lines.pop() || '';

      for (const line of lines) {
        const trimmed = line.trim();
        if (!trimmed || !trimmed.startsWith('data:')) continue;
        const payload = trimmed.slice(5).trim();
        if (payload === '[DONE]') continue;
        try {
          const parsed = JSON.parse(payload);
          const delta = parsed?.choices?.[0]?.delta || {};
          if (typeof delta.reasoning_content === 'string' && delta.reasoning_content) {
            reasoningFallback += delta.reasoning_content;
          }
          if (typeof delta.content === 'string' && delta.content) {
            const cleanPiece = filter.push(delta.content);
            if (cleanPiece) {
              visibleReply += cleanPiece;
              sendEvent({ type: 'token', token: cleanPiece });
            }
          }
        } catch {}
      }
    }

    const tail = filter.flush();
    if (tail) {
      visibleReply += tail;
      sendEvent({ type: 'token', token: tail });
    }

    if (abortController.signal.aborted) {
      res.end();
      return;
    }

    let finalReply = visibleReply.trim();
    if (!finalReply) {
      finalReply = stripThinkTags(reasoningFallback).text;
      if (finalReply) sendEvent({ type: 'token', token: finalReply });
    }
    if (!finalReply) {
      sendEvent({ type: 'error', error: 'Model returned an empty response.' });
      res.end();
      return;
    }

    ctx.uiMessages.push({
      role: 'assistant',
      content: finalReply,
      toolTrace: [],
      timestamp: new Date().toISOString(),
    });
    const saved = saveChat({
      id: ctx.chatId,
      title: ctx.title,
      createdAt: ctx.createdAt,
      messages: ctx.uiMessages,
    });
    sendEvent({ type: 'done', chatId: saved.id, reply: finalReply, chat: saved });
    res.end();
  } catch (err) {
    if (!abortController.signal.aborted) {
      sendEvent({ type: 'error', error: err.message || 'Streaming error' });
    }
    if (!res.writableEnded) res.end();
  } finally {
    req.off('close', onAbort);
  }
}

function setCorsHeaders(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization, x-api-key, anthropic-version');
}

function sendJson(res, statusCode, data) {
  setCorsHeaders(res);
  res.writeHead(statusCode, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(data));
}

async function readJsonBody(req) {
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > 10 * 1024 * 1024) throw new Error('Request payload too large');
    chunks.push(chunk);
  }
  const raw = Buffer.concat(chunks).toString('utf8').trim();
  if (!raw) return {};
  return JSON.parse(raw);
}

async function handleOpenAIChatCompletions(req, res) {
  const body = await readJsonBody(req);
  const messages = Array.isArray(body.messages) ? body.messages : [];
  const useStream = Boolean(body.stream);
  const koboldRes = await callKobold(messages, {
    model: body.model || MODEL_ID,
    max_tokens: body.max_tokens || 1024,
    tools: body.tools,
    stop: body.stop,
    stream: useStream,
  });

  if (useStream) {
    setCorsHeaders(res);
    res.writeHead(koboldRes.status, {
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache',
      Connection: 'keep-alive',
    });
    if (koboldRes.body) {
      for await (const chunk of koboldRes.body) res.write(chunk);
    }
    res.end();
    return;
  }

  const choiceMsg = koboldRes?.choices?.[0]?.message;
  if (choiceMsg) {
    const extracted = extractAssistantText(choiceMsg);
    if (!extracted) {
      return sendJson(res, 502, { ok: false, error: 'Model returned an empty response.' });
    }
    choiceMsg.content = extracted;
  }
  koboldRes.model = body.model || MODEL_ID;
  sendJson(res, 200, koboldRes);
}

function anthropicToOpenAIMessages(body) {
  const out = [];
  if (body.system) out.push({ role: 'system', content: extractTextContent(body.system) });
  for (const msg of body.messages || []) {
    out.push({ role: msg.role === 'assistant' ? 'assistant' : 'user', content: extractTextContent(msg.content) });
  }
  return out;
}

async function handleAnthropicMessages(req, res) {
  const body = await readJsonBody(req);
  const messages = anthropicToOpenAIMessages(body);
  const modelName = body.model || MODEL_ID;
  const maxTokens = Number.isFinite(Number(body.max_tokens)) ? Number(body.max_tokens) : 1024;
  const msgId = `msg_${crypto.randomBytes(8).toString('hex')}`;

  const rawResp = await callKobold(messages, {
    model: modelName,
    max_tokens: maxTokens,
    stop: Array.isArray(body.stop_sequences) ? body.stop_sequences : undefined,
  });

  const text = extractAssistantText(rawResp?.choices?.[0]?.message || {});
  if (!text) {
    return sendJson(res, 502, { type: 'error', error: { type: 'api_error', message: 'Model returned an empty response.' } });
  }
  const inputTokens = rawResp?.usage?.prompt_tokens || Math.ceil(JSON.stringify(messages).length / 4);
  const outputTokens = rawResp?.usage?.completion_tokens || Math.ceil(text.length / 4);

  if (body.stream) {
    setCorsHeaders(res);
    res.writeHead(200, {
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache',
      Connection: 'keep-alive',
    });
    const sendEvent = (event, payload) => {
      res.write(`event: ${event}\ndata: ${JSON.stringify(payload)}\n\n`);
    };
    sendEvent('message_start', {
      type: 'message_start',
      message: {
        id: msgId, type: 'message', role: 'assistant', model: modelName,
        content: [], stop_reason: null, stop_sequence: null,
        usage: { input_tokens: inputTokens, output_tokens: 0 },
      },
    });
    sendEvent('content_block_start', { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } });
    sendEvent('content_block_delta', { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text } });
    sendEvent('content_block_stop', { type: 'content_block_stop', index: 0 });
    sendEvent('message_delta', { type: 'message_delta', delta: { stop_reason: 'end_turn', stop_sequence: null }, usage: { output_tokens: outputTokens } });
    sendEvent('message_stop', { type: 'message_stop' });
    res.end();
    return;
  }

  sendJson(res, 200, {
    id: msgId, type: 'message', role: 'assistant', model: modelName,
    content: [{ type: 'text', text }],
    stop_reason: 'end_turn', stop_sequence: null,
    usage: { input_tokens: inputTokens, output_tokens: outputTokens },
  });
}

async function checkGitHubUpdates() {
  const meta = readVersionMeta();
  const releaseBaseUrl = `https://github.com/${meta.repo}/releases`;
  const apiUrl = `https://api.github.com/repos/${meta.repo}/releases/latest`;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 8000);
  try {
    const res = await fetch(apiUrl, {
      headers: {
        'User-Agent': `Nedjem/${meta.version}`,
        Accept: 'application/vnd.github+json',
      },
      signal: controller.signal,
    });
    if (res.status === 404) {
      return {
        ok: true,
        status: 'no_releases',
        currentVersion: meta.version,
        latestVersion: meta.version,
        updateAvailable: false,
        releaseNotes: '',
        downloadUrl: '',
        releaseUrl: releaseBaseUrl,
      };
    }
    if (!res.ok) {
      return {
        ok: true,
        offline: true,
        currentVersion: meta.version,
        latestVersion: meta.version,
        updateAvailable: false,
        error: `GitHub API returned HTTP ${res.status}`,
      };
    }
    const rel = await res.json();
    const latestVersion = String(rel?.tag_name || meta.version).replace(/^v/i, '');
    const assets = Array.isArray(rel?.assets) ? rel.assets : [];
    const matchedAsset = assets.find((a) => /^Nedjem-v[\d.]+\.zip$/i.test(String(a?.name || '')));
    return {
      ok: true,
      currentVersion: meta.version,
      latestVersion,
      updateAvailable: compareSemver(latestVersion, meta.version) > 0,
      releaseNotes: String(rel?.body || ''),
      downloadUrl: matchedAsset?.browser_download_url || '',
      releaseUrl: String(rel?.html_url || releaseBaseUrl),
    };
  } catch {
    return {
      ok: true,
      offline: true,
      currentVersion: meta.version,
      latestVersion: meta.version,
      updateAvailable: false,
      error: 'Unable to reach GitHub right now.',
    };
  } finally {
    clearTimeout(timer);
  }
}

function launchSelfUpdaterDetached() {
  const escapedPs1 = UPDATE_PS1_PATH.replace(/'/g, "''");
  const psScript = `
$taskName = 'Nedjem_SelfUpdate'
$tr = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \`"${escapedPs1}\`" -Silent"
& cmd.exe /c "schtasks /Create /TN $taskName /TR \`"$tr\`" /SC ONCE /ST 00:00 /F" | Out-Null
if ($LASTEXITCODE -eq 0) {
  & cmd.exe /c "schtasks /Run /TN $taskName" | Out-Null
  Start-Sleep -Seconds 3
  & cmd.exe /c "schtasks /Delete /TN $taskName /F" | Out-Null
} else {
  Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', '${escapedPs1}', '-Silent' -WindowStyle Hidden
}
`;
  const child = spawn('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', psScript], {
    detached: true,
    stdio: 'ignore',
    windowsHide: true,
  });
  child.unref();
}

function launchShutdownDetached() {
  setTimeout(() => {
    if (fs.existsSync(STOP_BAT_PATH)) {
      const child = spawn('cmd.exe', ['/c', STOP_BAT_PATH], {
        detached: true,
        stdio: 'ignore',
        windowsHide: true,
      });
      child.unref();
    } else {
      process.exit(0);
    }
  }, 300);
}

const server = http.createServer(async (req, res) => {
  setCorsHeaders(res);
  if (req.method === 'OPTIONS') {
    res.writeHead(204);
    res.end();
    return;
  }

  const url = new URL(req.url || '/', `http://${HOST}:${PORT}`);
  const pathname = url.pathname;

  try {
    if (req.method === 'GET' && pathname === '/') {
      const html = fs.readFileSync(INDEX_HTML_PATH, 'utf8');
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      res.end(html);
      return;
    }

    if (req.method === 'GET' && pathname === '/api/health') {
      const kobold = await checkKoboldHealth();
      const meta = readVersionMeta();
      sendJson(res, 200, {
        ok: true,
        app: meta.name,
        version: meta.version,
        repo: meta.repo,
        installDrive: INSTALL_DRIVE.toUpperCase(),
        settingsDir: SETTINGS_DIR,
        koboldUp: kobold.up,
        koboldModel: kobold.modelName,
        model: MODEL_ID,
        workspace: activeWorkspace,
        activeWorkspace,
        mcpServers: mcpServerStatus,
        toolCount: toolRegistry.size,
        compactTools: Object.keys(COMPACT_TOOL_SPECS).filter((t) => toolRegistry.has(t)),
      });
      return;
    }

    if (req.method === 'POST' && pathname === '/api/shutdown') {
      sendJson(res, 200, { ok: true, status: 'stopping' });
      launchShutdownDetached();
      return;
    }

    if (req.method === 'GET' && pathname === '/api/update/check') {
      const updateInfo = await checkGitHubUpdates();
      return sendJson(res, 200, updateInfo);
    }

    if (req.method === 'POST' && pathname === '/api/update/apply') {
      if (!fs.existsSync(UPDATE_PS1_PATH)) {
        return sendJson(res, 404, { ok: false, error: 'Update_Nedjem.ps1 not found.' });
      }
      launchSelfUpdaterDetached();
      return sendJson(res, 200, {
        ok: true,
        status: 'updating',
        message: 'Updater launched. Nedjem will restart automatically.',
      });
    }

    if (req.method === 'GET' && pathname === '/api/workspace/files') {
      return sendJson(res, 200, {
        ok: true,
        workspace: activeWorkspace,
        files: scanWorkspaceFiles(activeWorkspace, 2, 40),
      });
    }

    if (req.method === 'POST' && pathname === '/api/workspace/set') {
      const body = await readJsonBody(req);
      let validated;
      try {
        validated = validateWorkspacePath(body.path);
      } catch (err) {
        return sendJson(res, 403, { ok: false, error: err.message, workspace: activeWorkspace });
      }
      await restartFilesystemMcp(validated);
      return sendJson(res, 200, { ok: true, workspace: activeWorkspace });
    }

    if (req.method === 'POST' && pathname === '/api/workspace/pick') {
      const picked = await pickFolderDialog(activeWorkspace);
      if (!picked) {
        return sendJson(res, 200, { ok: false, cancelled: true, workspace: activeWorkspace });
      }
      let validated;
      try {
        validated = validateWorkspacePath(picked);
      } catch (err) {
        return sendJson(res, 403, { ok: false, error: err.message, workspace: activeWorkspace });
      }
      await restartFilesystemMcp(validated);
      return sendJson(res, 200, { ok: true, workspace: activeWorkspace });
    }

    if (req.method === 'GET' && pathname === '/api/chats') {
      return sendJson(res, 200, { ok: true, chats: listChats() });
    }

    if (pathname.startsWith('/api/chats/')) {
      const rawId = decodeURIComponent(pathname.slice('/api/chats/'.length));
      const safeId = sanitizeChatId(rawId);
      if (req.method === 'GET') {
        const chat = loadChat(safeId);
        if (!chat) return sendJson(res, 404, { ok: false, error: 'Chat not found' });
        return sendJson(res, 200, { ok: true, chat });
      }
      if (req.method === 'DELETE') {
        const filePath = getChatFilePath(safeId);
        if (fs.existsSync(filePath)) fs.unlinkSync(filePath);
        return sendJson(res, 200, { ok: true, id: safeId });
      }
    }

    if (req.method === 'POST' && pathname === '/api/chat') {
      const body = await readJsonBody(req);
      const useTools = Boolean(body.useTools);
      const requireApproval = Boolean(body.requireApproval);
      const wantsStream = !useTools && (Boolean(body.stream) || String(req.headers.accept || '').includes('text/event-stream'));

      const chatId = sanitizeChatId(body.chatId);
      const existing = loadChat(chatId);
      const uiMessages = existing ? [...existing.messages] : [];
      const userMessageText = typeof body.message === 'string' ? body.message.trim() : '';

      if (userMessageText) {
        uiMessages.push({ role: 'user', content: userMessageText, timestamp: new Date().toISOString() });
      } else if (Array.isArray(body.messages) && body.messages.length > 0 && uiMessages.length === 0) {
        for (const m of body.messages) {
          uiMessages.push({ role: m.role, content: extractTextContent(m.content), timestamp: new Date().toISOString() });
        }
      }

      if (uiMessages.length === 0) {
        return sendJson(res, 400, { ok: false, error: 'Message is required' });
      }

      const firstUserMsg = uiMessages.find((m) => m.role === 'user')?.content || 'New Chat';
      const title = existing?.title || firstUserMsg.slice(0, 48);
      const systemInstruction = buildToolSystemInstruction(useTools);
      const llmMessages = normalizeIncomingMessages(uiMessages.slice(-14), systemInstruction);

      if (wantsStream) {
        await handleStreamingChat(req, res, {
          chatId,
          title,
          createdAt: existing?.createdAt || new Date().toISOString(),
          uiMessages,
          llmMessages,
          maxTokens: body.max_tokens || 1024,
        });
        return;
      }

      const result = await runAgentLoop({
        chatId,
        title,
        createdAt: existing?.createdAt || new Date().toISOString(),
        uiMessages,
        llmMessages,
        useTools,
        requireApproval,
        approvedCurrentBatch: false,
        hop: 0,
        maxTokens: body.max_tokens || 1024,
        toolTrace: [],
      });
      return sendJson(res, 200, { ok: true, ...result });
    }

    if (req.method === 'POST' && pathname === '/api/tool-decision') {
      const body = await readJsonBody(req);
      const state = pendingDecisions.get(body.decisionId);
      if (!state) return sendJson(res, 404, { ok: false, error: 'Pending tool decision not found or expired' });
      pendingDecisions.delete(body.decisionId);
      await executeToolBatch(state, state.pendingCalls, Boolean(body.approved));
      state.pendingCalls = null;
      const result = await runAgentLoop(state);
      return sendJson(res, 200, { ok: true, ...result });
    }

    if (req.method === 'POST' && pathname === '/api/mcp/call') {
      const body = await readJsonBody(req);
      try {
        const output = await executeMcpTool(body.tool, body.arguments || {});
        return sendJson(res, 200, { ok: true, tool: body.tool, result: output });
      } catch (err) {
        const status = err.message.startsWith('Host Protection:') ? 403 : 400;
        return sendJson(res, status, { ok: false, error: err.message });
      }
    }

    if (req.method === 'GET' && pathname === '/v1/models') {
      return sendJson(res, 200, {
        object: 'list',
        data: [
          { id: MODEL_ID, object: 'model', created: 1700000000, owned_by: 'nedjem' },
          { id: 'nedjem-local', object: 'model', created: 1700000000, owned_by: 'nedjem' },
          { id: 'qwen-local', object: 'model', created: 1700000000, owned_by: 'nedjem' },
        ],
      });
    }

    if (req.method === 'POST' && pathname === '/v1/chat/completions') {
      await handleOpenAIChatCompletions(req, res);
      return;
    }

    if (req.method === 'POST' && pathname === '/v1/messages/count_tokens') {
      const body = await readJsonBody(req);
      return sendJson(res, 200, { input_tokens: Math.max(1, Math.ceil(JSON.stringify(body).length / 4)) });
    }

    if (req.method === 'POST' && pathname === '/v1/messages') {
      await handleAnthropicMessages(req, res);
      return;
    }

    sendJson(res, 404, { ok: false, error: 'Not found' });
  } catch (err) {
    console.error('[HTTP Error]', err);
    if (!res.headersSent) sendJson(res, 500, { ok: false, error: err.message || 'Internal server error' });
    else res.end();
  }
});

async function main() {
  ensureDirectories();
  writePidFile();
  process.on('exit', removePidFile);
  process.on('SIGINT', () => { removePidFile(); process.exit(0); });
  process.on('SIGTERM', () => { removePidFile(); process.exit(0); });

  await initMcpServers();
  server.listen(PORT, HOST, () => {
    console.log(`Nedjem Bridge listening on http://${HOST}:${PORT} (workspace: ${activeWorkspace})`);
  });
}

main().catch((err) => {
  console.error('Fatal startup error:', err);
  removePidFile();
  process.exit(1);
});
