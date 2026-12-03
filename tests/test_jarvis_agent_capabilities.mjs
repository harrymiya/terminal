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
  '先检查终端。\n<｜DSML｜calls><｜DSML｜invoke name="read_terminal_screen"><｜DSML｜parameter name="instance_code" string="true">C1</｜DSML｜parameter><｜DSML｜parameter name="tail_lines" string="false">40</｜DSML｜parameter></｜DSML｜invoke></｜DSML｜calls>',
);
assert.equal(parsedDsml.reply, '');
assert.equal(parsedDsml.thought, '先检查终端。');
assert.deepEqual(parsedDsml.toolCalls, [
  { name: 'read_terminal_screen', arguments: { instance_code: 'C1', tail_lines: 40 } },
]);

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

console.log('Jarvis JS capabilities checks passed');
