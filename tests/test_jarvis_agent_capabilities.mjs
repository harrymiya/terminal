import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  createJarvis,
  jarvisToolCatalog,
  parseJarvisReply,
  truncateToolResult,
} from '../windows/native/web/src/jarvis.js';

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

// 1. Tool catalog for desktop vs browser
const desktopTools = jarvisToolCatalog(false).map((t) => t.name);
const webTools = jarvisToolCatalog(true).map((t) => t.name);
assert.ok(desktopTools.includes('send_image_to_terminal'));
assert.ok(desktopTools.includes('get_ssh_public_key'));
assert.ok(!webTools.includes('send_image_to_terminal'));
assert.ok(!webTools.includes('get_ssh_public_key'));
for (const name of [
  'get_app_state',
  'select_host',
  'add_host',
  'edit_host',
  'delete_host',
  'select_agent',
  'add_agent',
  'edit_agent',
  'delete_agent',
  'move_agent',
  'add_workspace',
  'edit_workspace',
  'delete_workspace',
  'move_workspace',
  'browse_remote_directory',
  'open_terminal',
  'focus_terminal',
  'rename_terminal',
  'set_terminal_window_state',
  'close_terminal',
  'reconnect_terminal',
  'read_terminal_screen',
  'send_terminal_text',
  'send_terminal_keys',
  'set_view_mode',
  'set_tile_layout',
  'toggle_sidebar',
  'set_ui_scale',
  'update_settings',
  'trigger_sync',
  'get_operation_logs',
  'wait',
]) {
  assert.ok(webTools.includes(name), `missing web tool ${name}`);
}

// 2. Reply parsing (tool_calls, fenced JSON, stringified args, plain fallback)
const parsedToolCalls = parseJarvisReply(
  '```json\n{"thought":"查看 A1 屏幕","tool_calls":[{"name":"read_terminal_screen","arguments":{"instance_code":"A1"}}]}\n```',
);
assert.equal(parsedToolCalls.thought, '查看 A1 屏幕');
assert.deepEqual(parsedToolCalls.toolCalls, [
  { name: 'read_terminal_screen', arguments: { instance_code: 'A1' } },
]);

const parsedStringArgs = parseJarvisReply(
  JSON.stringify({
    tool_calls: [{ name: 'rename_terminal', arguments: '{"instance_code":"A1","title":"修登录"}' }],
  }),
);
assert.deepEqual(parsedStringArgs.toolCalls, [
  { name: 'rename_terminal', arguments: { instance_code: 'A1', title: '修登录' } },
]);

const parsedPlain = parseJarvisReply('你好，有什么可以帮你的？');
assert.equal(parsedPlain.reply, '你好，有什么可以帮你的？');
assert.deepEqual(parsedPlain.toolCalls, []);

const parsedThink = parseJarvisReply('<think>需要看{A1}</think>\n```json\n{"tool_calls":[{"name":"read_terminal_screen","arguments":{"instance_code":"A1"}}]}\n```');
assert.deepEqual(parsedThink.toolCalls, [{ name: 'read_terminal_screen', arguments: { instance_code: 'A1' } }]);

const parsedDsml = parseJarvisReply(
  '先检查终端。\n<｜DSML｜calls><｜DSML｜invoke name="read_terminal_screen"><｜DSML｜parameter name="instance_code" string="true">C1</｜DSML｜parameter><｜DSML｜parameter name="tail_lines" string="false">40</｜DSML｜parameter></｜DSML｜invoke><｜DSML｜invoke name="get_app_state" /></｜DSML｜calls>',
);
assert.equal(parsedDsml.reply, '');
assert.equal(parsedDsml.thought, '先检查终端。');
assert.deepEqual(parsedDsml.toolCalls, [
  { name: 'read_terminal_screen', arguments: { instance_code: 'C1', tail_lines: 40 } },
  { name: 'get_app_state', arguments: {} },
]);

const parsedMixed = parseJarvisReply(
  '提示：{param}\n```json\n{"thought":"先看 A1"}\n```\n{"tool_calls":[{"function":{"name":"read_terminal_screen","arguments":"{\\"instance_code\\":\\"A1\\"}"}}]}\n完成 {ok}',
);
assert.equal(parsedMixed.thought, '先看 A1');
assert.deepEqual(parsedMixed.toolCalls, [
  { name: 'read_terminal_screen', arguments: { instance_code: 'A1' } },
]);

const parsedPlainBraces = parseJarvisReply('终端输出包含 ${HOME} 和 {A1}，正在运行。');
assert.equal(parsedPlainBraces.reply, '终端输出包含 ${HOME} 和 {A1}，正在运行。');
assert.deepEqual(parsedPlainBraces.toolCalls, []);

const parsedAltKey = parseJarvisReply('{"answer":"服务运行正常"}');
assert.equal(parsedAltKey.reply, '服务运行正常');

assert.throws(() => parseJarvisReply('<｜DSML｜calls><｜DSML｜invoke name="broken">'), /有效的 Jarvis JSON/);
assert.throws(() => parseJarvisReply('{"reply":'), /有效的 Jarvis JSON/);
assert.throws(() => parseJarvisReply('{"tool_calls":[{"name":""}]}'), /无效的工具调用名称/);

// 3. Tool output truncation
const big = truncateToolResult({ text: 'a'.repeat(12000), logs: new Array(50).fill('x') }, 500);
assert.ok(big.text.length < 600);
assert.ok(big.text.includes('已截断'));
assert.equal(big.logs.length, 30);

// 4. Multi-step agentic tool loop via createJarvis with DOM stubs
function makeElement(tag = 'div') {
  const listeners = new Map();
  const classes = new Set();
  const attrs = new Map();
  const el = {
    tagName: tag.toUpperCase(),
    children: [],
    style: {},
    dataset: {},
    hidden: false,
    disabled: false,
    value: '',
    textContent: '',
    scrollTop: 0,
    scrollHeight: 100,
    offsetHeight: 40,
    classList: {
      add: (...names) => names.forEach((n) => classes.add(n)),
      contains: (n) => classes.has(n),
    },
    set className(val) {
      classes.clear();
      String(val).split(/\s+/).filter(Boolean).forEach((n) => classes.add(n));
    },
    get className() {
      return [...classes].join(' ');
    },
    setAttribute: (k, v) => attrs.set(k, String(v)),
    getAttribute: (k) => attrs.get(k),
    addEventListener: (type, fn) => {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    },
    removeEventListener: (type, fn) => {
      listeners.set(type, (listeners.get(type) || []).filter((x) => x !== fn));
    },
    dispatchEvent: async (ev) => {
      for (const fn of listeners.get(ev.type) || []) await fn(ev);
    },
    append: (...nodes) => el.children.push(...nodes),
    replaceChildren: (...nodes) => { el.children = [...nodes]; },
    querySelectorAll: () => [],
    querySelector: () => null,
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 400, height: 500 }),
    setPointerCapture: () => {},
    focus: () => {},
    showModal: () => {},
    close: () => {},
    requestSubmit: () => el.dispatchEvent({ type: 'submit', preventDefault() {} }),
  };
  return el;
}

const domIds = new Map();
for (const id of [
  'jarvis-button', 'jarvis-panel', 'jarvis-header', 'jarvis-settings', 'jarvis-clear',
  'jarvis-messages', 'jarvis-input', 'jarvis-send', 'jarvis-stop', 'jarvis-status',
  'jarvis-close', 'jarvis-form', 'jarvis-settings-dialog', 'jarvis-settings-error',
  'jarvis-settings-save', 'jarvis-mode', 'jarvis-executable', 'jarvis-arguments',
  'jarvis-endpoint', 'jarvis-model', 'jarvis-key', 'jarvis-settings-cancel',
  'jarvis-settings-form',
]) {
  domIds.set(id, makeElement());
}
globalThis.document = {
  createElement: (tag) => makeElement(tag),
  addEventListener: () => {},
  querySelector: () => null,
};
globalThis.window = {
  innerWidth: 1280,
  innerHeight: 800,
  addEventListener: () => {},
};

const executedTools = [];
const llmRequests = [];
let jarvisApi;
let stepIndex = 0;

jarvisApi = createJarvis({
  $: (id) => domIds.get(id),
  post: (msg) => {
    if (msg.action === 'jarvis-complete') {
      llmRequests.push(msg.messages);
      stepIndex += 1;
      const reply = stepIndex === 1
        ? JSON.stringify({
            thought: '先查看 A1 终端屏幕',
            tool_calls: [{ name: 'read_terminal_screen', arguments: { instance_code: 'A1' } }],
          })
        : stepIndex === 2
          ? JSON.stringify({
              thought: '重命名并发送命令',
              tool_calls: [
                { name: 'rename_terminal', arguments: { instance_code: 'A1', title: '修测试' } },
                { name: 'send_terminal_text', arguments: { instance_code: 'A1', text: 'pytest -q', submit: true } },
              ],
            })
          : JSON.stringify({
              reply: 'A1 当前在执行 git status，已为你重命名为“修测试”并提交 pytest -q。',
              actions: [{ kind: 'focus', target: 'sess-a1' }],
            });
      queueMicrotask(() => jarvisApi.receive({ id: msg.id, result: reply }));
    }
  },
  getAppState: () => ({
    platform: 'web',
    sessions: [
      { session_id: 'sess-a1', instance_code: 'A1', instance_label: 'A1.app', developer_heading: 'A. Harry', connected: true },
    ],
  }),
  executeTool: async (name, args) => {
    executedTools.push([name, args]);
    if (name === 'read_terminal_screen') return { text: '$ git status\nnothing to commit', cursor: { x: 0, y: 1 } };
    if (name === 'rename_terminal') return { session: { session_id: 'sess-a1', display_name: args.title } };
    if (name === 'send_terminal_text') return { sent: true, session_id: 'sess-a1' };
    return {};
  },
  lookup: (id) => (id === 'sess-a1' ? { id: 'sess-a1', host: { name: 'Dev' }, workspace: { name: 'app' }, agent: { name: 'Harry' } } : null),
  open: () => {},
  copy: () => {},
  isBrowser: true,
});

domIds.get('jarvis-input').value = '看看 A1 在干嘛，重命名为修测试并运行 pytest -q';
await domIds.get('jarvis-form').dispatchEvent({ type: 'submit', preventDefault() {} });

assert.equal(llmRequests.length, 3);
assert.deepEqual(executedTools, [
  ['read_terminal_screen', { instance_code: 'A1' }],
  ['rename_terminal', { instance_code: 'A1', title: '修测试' }],
  ['send_terminal_text', { instance_code: 'A1', text: 'pytest -q', submit: true }],
]);
const renderedTexts = domIds.get('jarvis-messages').children.map((c) => c.textContent || c.children.map((x) => x.textContent).join(' | '));
assert.ok(renderedTexts.some((t) => t.includes('已查看') || t.includes('修测试')));

// Verify mcp-tools.json is valid JSON and contains all new tools
const mcpToolsJson = JSON.parse(fs.readFileSync(path.join(rootDir, 'windows/native/www/mcp-tools.json'), 'utf8'));
for (const expected of ['move_agent', 'rename_terminal', 'set_terminal_window_state', 'get_operation_logs', 'wait']) {
  assert.ok(mcpToolsJson.some((t) => t.name === expected), `mcp-tools.json missing ${expected}`);
}

// 5. Verify web-terminal/app.js Jarvis API config preservation, request payload, session key & CORS proxy fallback
{
  const vm = await import('node:vm');
  const localMap = new Map();
  const sessionMap = new Map([['rdt-web-token', 'tok-1']]);
  const elements = new Map([
    ['connection-status', { title: '' }],
    ['web-login', { open: false, showModal() {}, close() {}, addEventListener() {} }],
    ['web-login-error', { textContent: '', hidden: true }],
    ['web-login-form', { addEventListener() {} }],
  ]);
  const bridgeEvents = [];
  const storageStub = (map) => ({
    getItem: (k) => (map.has(k) ? map.get(k) : null),
    setItem: (k, v) => map.set(k, String(v)),
    removeItem: (k) => map.delete(k),
  });
  let fetchMode = 'direct';
  const fetchCalls = [];
  const ctx = {
    EventTarget,
    MessageEvent,
    URL,
    URLSearchParams,
    AbortSignal,
    TextEncoder,
    crypto: globalThis.crypto,
    localStorage: storageStub(localMap),
    sessionStorage: storageStub(sessionMap),
    location: { origin: 'https://panel.example', pathname: '/web/', search: '', hash: '', reload() {} },
    history: { replaceState() {} },
    document: {
      hidden: false,
      activeElement: null,
      getElementById: (id) => elements.get(id) || makeElement(),
      createElement: (tag) => makeElement(tag),
      body: { append() {} },
    },
    window: {
      chrome: {},
      addEventListener() {},
    },
    navigator: {},
    setInterval: () => 0,
    setTimeout,
    clearTimeout,
    structuredClone,
    fetch: async (url, opts = {}) => {
      fetchCalls.push({ url, method: opts.method || 'GET', headers: opts.headers || {}, body: opts.body ? JSON.parse(opts.body) : null });
      if (url === '/v1/auth/me') {
        return { ok: true, status: 200, json: async () => ({ username: 'alice', is_admin: true, theme: 'cyberpunk' }) };
      }
      if (url === '/v1/hosts') return { ok: true, status: 200, json: async () => ({ hosts: [] }) };
      if (url === '/v1/preferences') return { ok: true, status: 200, json: async () => ({ theme: 'cyberpunk' }) };
      if (url === '/v1/hosts/ssh-passwords') return { ok: true, status: 200, json: async () => ({ passwords: {} }) };
      if (url === 'https://api.deepseek.com/chat/completions') {
        if (fetchMode === 'cors_error') throw new TypeError('Failed to fetch');
        return { ok: true, status: 200, json: async () => ({ choices: [{ message: { content: '{"reply":"direct ok"}' } }] }) };
      }
      if (url === '/v1/web/jarvis-api-complete') {
        return { ok: true, status: 200, json: async () => ({ result: '{"reply":"proxy ok"}' }) };
      }
      return { ok: true, status: 200, json: async () => ({}) };
    },
  };
  ctx.window.chrome = {};
  vm.runInNewContext(fs.readFileSync(path.join(rootDir, 'web-terminal/app.js'), 'utf8'), ctx);
  const webview = ctx.window.chrome.webview;
  webview.addEventListener('message', (ev) => bridgeEvents.push(ev.data));
  const waitJarvisResult = (id) => new Promise((resolve) => {
    const handler = (ev) => {
      if (ev.data.type === 'jarvis-result' && ev.data.id === id) {
        webview.removeEventListener('message', handler);
        resolve(ev.data);
      }
    };
    webview.addEventListener('message', handler);
  });

  // Trigger initial load-config -> /v1/auth/me
  webview.postMessage({ action: 'load-config' });
  await new Promise((r) => setTimeout(r, 20));

  const savePromise = waitJarvisResult('w1');
  webview.postMessage({
    action: 'jarvis-save-settings',
    id: 'w1',
    settings: { mode: 'api', endpoint: 'https://api.deepseek.com', model: 'deepseek-chat', key: 'sk-web-1' },
  });
  const savedRes = await savePromise;
  assert.equal(savedRes.error, undefined);
  assert.equal(savedRes.result.endpoint, 'https://api.deepseek.com');
  assert.equal(savedRes.result.has_key, true);
  assert.equal(JSON.parse(localMap.get('rdt-web-jarvis:alice')).endpoint, 'https://api.deepseek.com');
  assert.equal(sessionMap.get('rdt-web-jarvis-key:alice'), 'sk-web-1');

  const directPromise = waitJarvisResult('w2');
  webview.postMessage({ action: 'jarvis-complete', id: 'w2', messages: [{ role: 'user', content: 'hi' }] });
  const directRes = await directPromise;
  assert.equal(directRes.result, '{"reply":"direct ok"}');
  const directCall = fetchCalls.find((c) => c.url === 'https://api.deepseek.com/chat/completions');
  assert.ok(directCall);
  assert.equal(directCall.headers.Authorization, 'Bearer sk-web-1');
  assert.deepEqual(directCall.body.response_format, { type: 'json_object' });
  assert.deepEqual(directCall.body.thinking, { type: 'disabled' });

  fetchMode = 'cors_error';
  const proxyPromise = waitJarvisResult('w3');
  webview.postMessage({ action: 'jarvis-complete', id: 'w3', messages: [{ role: 'user', content: 'hi' }] });
  const proxyRes = await proxyPromise;
  assert.equal(proxyRes.result, '{"reply":"proxy ok"}');
  const proxyCall = fetchCalls.find((c) => c.url === '/v1/web/jarvis-api-complete');
  assert.ok(proxyCall);
  assert.equal(proxyCall.body.endpoint, 'https://api.deepseek.com/chat/completions');
  assert.equal(proxyCall.body.key, 'sk-web-1');
}

console.log('Jarvis JS capabilities checks passed');
