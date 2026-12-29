import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  annotateSessionGroups,
  buildSessionSyncItem,
  developerGroupCode,
  findExistingSession,
  findExistingSyncedSession,
  formatDeveloperGroupHeading,
  formatGroupedInstanceLabel,
  formatSessionTitle,
  groupSessionsByDeveloper,
  isValidSessionId,
  mergeSessionSyncItems,
  normalizeSessionId,
  planSyncedSessionChanges,
  sessionWorkspaceLabel,
} from '../windows/native/web/src/session-sync.js';
import {
  clampFloatingRect,
  computeDraggedFloatingRect,
  defaultFloatingRect,
} from '../windows/native/web/src/floating-layout.js';

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

// 1. Session ID normalization and payload completeness
assert.equal(normalizeSessionId('AABBCCDD-1122-3344-5566-77889900AABB'), 'aabbccdd11223344556677889900aabb');
assert.equal(isValidSessionId('aabbccdd-1122-3344-5566-77889900aabb'), true);
assert.equal(isValidSessionId('not-a-valid-id'), false);

const syncItem = buildSessionSyncItem({
  id: 'AABBCCDD-1122-3344-5566-77889900AABB',
  workspace: { name: '', path: '/home/dev/app' },
  agent: { name: '', command: 'codex' },
  title: '',
});
assert.deepEqual(syncItem, {
  id: 'aabbccdd11223344556677889900aabb',
  directory_path: '/home/dev/app',
  directory_name: '/home/dev/app',
  agent_name: 'codex',
  agent_command: 'codex',
  display_name: 'codex · /home/dev/app',
  title_source: 'default',
});
assert.equal(formatSessionTitle({
  workspace: { name: 'project', path: '/project' },
  agent: { name: 'Codex', command: 'codex' },
  title: 'project · Codex',
}), 'Codex · project');
assert.equal(formatSessionTitle({
  workspace: { name: 'project', path: '/project' },
  agent: { name: 'Codex', command: 'codex' },
  title: 'My custom session',
}), 'My custom session');
const codexSessions = [
  { id: 'c1', title: 'Codex · project', workspace: { name: 'project' }, agent: { name: 'Codex', command: 'codex' } },
  { id: 'c2', title: 'another · Codex', workspace: { name: 'another' }, agent: { name: 'Codex', command: 'codex' } },
  { id: 'a1', title: 'Antigravity · docs', workspace: { name: 'docs' }, agent: { name: 'Antigravity', command: 'agy' } },
];
assert.deepEqual(groupSessionsByDeveloper(codexSessions).map(group => group.sessions.length), [2, 1]);
assert.equal(sessionWorkspaceLabel(codexSessions[0]), 'project');
assert.equal(sessionWorkspaceLabel(codexSessions[1]), 'another');
assert.equal(sessionWorkspaceLabel({ ...codexSessions[0], title: 'My custom session' }), 'My custom session');
assert.equal(developerGroupCode(0), 'A');
assert.equal(developerGroupCode(1), 'B');
assert.equal(formatDeveloperGroupHeading('Harry', 'A'), 'A. Harry');
assert.equal(formatGroupedInstanceLabel(codexSessions[0], 1, 'A'), 'A1.project');
const annotatedGroups = annotateSessionGroups([
  { id: 'h1', title: 'Harry · app', workspace: { name: 'app' }, agent: { name: 'Harry', command: 'harry' } },
  { id: 'h2', title: '修bug', workspace: { name: 'api' }, agent: { name: 'Harry', command: 'harry' } },
  { id: 's1', title: 'Shell · home', workspace: { name: 'home' }, agent: { name: 'Shell', command: 'bash' } },
  { id: 'p1', title: 'Pro · web', workspace: { name: 'web' }, agent: { name: 'Pro', command: 'pro' } },
  { id: 'p2', title: '优化样式', workspace: { name: 'ui' }, agent: { name: 'Pro', command: 'pro' } },
]);
assert.equal(annotatedGroups.get('h1').developerHeading, 'A. Harry');
assert.equal(annotatedGroups.get('h1').instanceLabel, 'A1.app');
assert.equal(annotatedGroups.get('h2').instanceLabel, 'A2.修bug');
assert.equal(annotatedGroups.get('s1').grouped, false);
assert.equal(annotatedGroups.get('s1').groupCode, 'B');
assert.equal(annotatedGroups.get('s1').instanceCode, 'B');
assert.equal(annotatedGroups.get('s1').instanceLabel, 'B. Shell · home');
assert.equal(annotatedGroups.get('p1').developerHeading, 'C. Pro');
assert.equal(annotatedGroups.get('p1').instanceLabel, 'C1.web');
assert.equal(annotatedGroups.get('p2').instanceLabel, 'C2.优化样式');

const parallelAnnotations = annotateSessionGroups([
  { id: 'p1', workspace: { name: 'project' }, agent: { name: 'Codex', command: 'codex' } },
  { id: 'p2', workspace: { name: 'project' }, agent: { name: 'Codex', command: 'codex' } },
], { developerIndexForSession: () => 0, workspaceIndexForSession: () => 0 });
assert.equal(parallelAnnotations.get('p1').instanceCode, 'A1');
assert.equal(parallelAnnotations.get('p2').instanceCode, 'A1-2');
assert.equal(parallelAnnotations.get('p2').instanceLabel, 'A1-2. project');

// 2. Merge remote items with pending PUT/DELETE mutations and deduplicate by workspace
const id1 = '1'.repeat(32);
const id2 = '2'.repeat(32);
const id3 = '3'.repeat(32);
const id4 = '4'.repeat(32);
const merged = mergeSessionSyncItems(
  [
    { id: id1, directory_path: '/proj/a', directory_name: 'a', agent_name: 'Codex', agent_command: 'codex', display_name: 'a · Codex' },
    { id: id2, directory_path: '/proj/b', directory_name: 'b', agent_name: 'Shell', agent_command: 'bash -l', display_name: 'b · Shell' },
  ],
  [
    { session_id: id2, method: 'DELETE' },
    {
      session_id: id3,
      method: 'PUT',
      item: { id: id3, directory_path: '/proj/a', directory_name: 'a', agent_name: 'Codex', agent_command: 'codex', display_name: 'a · renamed' },
    },
    {
      session_id: id4,
      method: 'PUT',
      item: { id: id4, directory_path: '/proj/c', directory_name: 'c', agent_name: 'Agy', agent_command: 'agy', display_name: 'c · Agy' },
    },
  ],
);
assert.equal(merged.length, 3);
assert.deepEqual(merged.map((x) => x.id), [id1, id3, id4]);
assert.equal(merged[1].display_name, 'a · renamed');

// 3. findExistingSession matches by id, remoteId, or (hostId, directoryPath, agentCommand)
const localSession = {
  id: id1,
  remoteId: id3,
  host: { id: 'host-1' },
  workspace: { path: '/proj/a' },
  agent: { command: 'codex' },
};
assert.equal(findExistingSession([localSession], { id: id1 }), localSession);
assert.equal(findExistingSession([localSession], { id: id3 }), localSession);
assert.equal(
  findExistingSession([localSession], { hostId: 'host-1', directoryPath: '/proj/a', agentCommand: 'codex' }),
  localSession,
);
assert.equal(
  findExistingSession([localSession], { hostId: 'host-1', directoryPath: '/PROJ/A', agentCommand: 'codex' }),
  localSession,
);
assert.equal(
  findExistingSession([localSession], { hostId: 'host-2', directoryPath: '/proj/a', agentCommand: 'codex' }),
  null,
);
assert.equal(findExistingSyncedSession([localSession], { id: id3, hostId: 'host-1' }), localSession);
assert.equal(findExistingSyncedSession([localSession], { id: id2, hostId: 'host-1' }), null);

// 4. planSyncedSessionChanges opens remote sessions, updates names & host remaps, closes removed sessions after grace
const hostCanon = { id: 'canon-host', name: 'DevBox', username: 'dev', lan_address: '10.0.0.5', lan_port: 22 };
const now = 100_000;
const plan = planSyncedSessionChanges({
  currentSessions: [
    // Old session matching remote item id1 with updated display_name and remapped host ID
    {
      id: id1,
      remoteId: id1,
      host: { id: 'old-host', name: 'Old', username: 'dev' },
      workspace: { path: '/proj/a' },
      agent: { command: 'codex' },
      title: 'Old Title',
      startedAt: now - 30_000,
    },
    // Old session removed remotely -> should close after 15s grace
    {
      id: id2,
      remoteId: id2,
      host: hostCanon,
      workspace: { path: '/proj/removed' },
      agent: { command: 'bash -l' },
      title: 'Removed',
      startedAt: now - 30_000,
    },
    // Brand-new local session (<15s) not yet on remote -> keep during grace period
    {
      id: id3,
      remoteId: id3,
      host: hostCanon,
      workspace: { path: '/proj/new-local' },
      agent: { command: 'agy' },
      title: 'Local Grace',
      startedAt: now - 2_000,
    },
  ],
  hosts: [hostCanon],
  syncedHosts: {
    'canon-host': [
      { id: id1, directory_path: '/proj/a', directory_name: 'a', agent_name: 'Codex', agent_command: 'codex', display_name: 'Remote Renamed' },
      { id: id4, directory_path: '/proj/remote-only', directory_name: 'remote-only', agent_name: 'Shell', agent_command: 'bash -l', display_name: 'remote-only · Shell' },
    ],
  },
  remappedHosts: { 'old-host': 'canon-host' },
  now,
});

assert.equal(plan.hostUpdates.length, 1);
assert.equal(plan.hostUpdates[0].sessionId, id1);
assert.equal(plan.hostUpdates[0].host.id, 'canon-host');
assert.deepEqual(plan.renames, [{ sessionId: id1, remoteId: id1, title: 'Remote Renamed', titleSource: 'default' }]);
assert.deepEqual(plan.toClose, [id2]);
assert.equal(plan.toOpen.length, 1);
assert.equal(plan.toOpen[0].host.id, 'canon-host');
assert.equal(plan.toOpen[0].item.id, id4);

const coldStartRestorePlan = planSyncedSessionChanges({
  currentSessions: [],
  hosts: [hostCanon],
  syncedHosts: {
    'canon-host': [
      { id: id1, directory_path: '/proj/a', directory_name: 'a', agent_name: 'Codex', agent_command: 'codex' },
      { id: id4, directory_path: '/proj/remote-only', directory_name: 'remote-only', agent_name: 'Shell', agent_command: 'bash -l' },
    ],
  },
  now,
});
assert.deepEqual(coldStartRestorePlan.toOpen.map(({ item }) => item.id), [id1, id4]);

const parallelSessionSnapshot = {
  currentSessions: [{
    id: id1,
    remoteId: id1,
    host: hostCanon,
    workspace: { path: '/proj/same' },
    agent: { command: 'codex' },
    startedAt: now - 30_000,
  }],
  hosts: [hostCanon],
  syncedHosts: {
    'canon-host': [
      { id: id1, directory_path: '/proj/same', directory_name: 'same', agent_name: 'Codex', agent_command: 'codex' },
      { id: id2, directory_path: '/proj/same', directory_name: 'same', agent_name: 'Codex', agent_command: 'codex' },
    ],
  },
  now,
};
assert.deepEqual(planSyncedSessionChanges(parallelSessionSnapshot).toOpen, []);
const openParallel = planSyncedSessionChanges({ ...parallelSessionSnapshot, dedupeByWorkspace: false });
assert.deepEqual(openParallel.toOpen.map(({ item }) => item.id), [id2]);

const duplicateWorkspaceSnapshot = {
  currentSessions: [
    {id: id1, remoteId: id1, host: hostCanon, workspace: {path: '/proj/once'}, agent: {command: 'codex'}, startedAt: now - 30_000},
    {id: id2, remoteId: id2, host: hostCanon, workspace: {path: '/PROJ/ONCE'}, agent: {command: 'codex'}, startedAt: now - 30_000},
  ],
  hosts: [hostCanon],
  syncedHosts: {
    'canon-host': [
      {id: id1, directory_path: '/proj/once', directory_name: 'once', agent_name: 'Codex', agent_command: 'codex'},
      {id: id2, directory_path: '/PROJ/ONCE', directory_name: 'once', agent_name: 'Codex', agent_command: 'codex'},
    ],
  },
  now,
};
const duplicateWorkspacePlan = planSyncedSessionChanges(duplicateWorkspaceSnapshot);
assert.deepEqual(duplicateWorkspacePlan.toClose, [id2]);
assert.deepEqual(duplicateWorkspacePlan.toOpen, []);

const keepParallel = planSyncedSessionChanges({ ...duplicateWorkspaceSnapshot, dedupeByWorkspace: false });
assert.deepEqual(keepParallel.toClose, []);
assert.deepEqual(keepParallel.toOpen, []);

const parallelItems = parallelSessionSnapshot.syncedHosts['canon-host'];
const restoreParallel = planSyncedSessionChanges({
  ...parallelSessionSnapshot,
  currentSessions: [],
  syncedHosts: { 'canon-host': [...parallelItems, parallelItems[1]] },
  dedupeByWorkspace: false,
});
assert.deepEqual(restoreParallel.toOpen.map(({ item }) => item.id), [id1, id2]);

const closeOne = planSyncedSessionChanges({
  ...duplicateWorkspaceSnapshot,
  syncedHosts: { 'canon-host': [parallelItems[1]] },
  dedupeByWorkspace: false,
});
assert.deepEqual(closeOne.toClose, [id1]);
assert.deepEqual(closeOne.toOpen, []);

const manualTitlePlan = planSyncedSessionChanges({
  currentSessions: [{
    id: id1,
    remoteId: id1,
    host: hostCanon,
    workspace: { path: '/proj/a', name: 'a' },
    agent: { command: 'codex', name: 'Codex' },
    title: 'My instance name',
    titleSource: 'manual',
    startedAt: now - 30_000,
  }],
  hosts: [hostCanon],
  syncedHosts: {
    'canon-host': [{
      id: id1,
      directory_path: '/proj/a',
      directory_name: 'a',
      agent_name: 'Codex',
      agent_command: 'codex',
      display_name: 'Agent generated title',
      title_source: 'agent',
    }],
  },
  now,
});
assert.deepEqual(manualTitlePlan.renames, [{
  sessionId: id1,
  remoteId: id1,
  title: 'My instance name',
  titleSource: 'manual',
}]);

// 5. Respects the 20-session cap when closing + opening in the same sync pass
const twentyIds = Array.from({ length: 20 }, (_, idx) => String(idx + 1).repeat(32));
const newCapacitySessionId = 'f'.repeat(32);
const capacityPlan = planSyncedSessionChanges({
  currentSessions: twentyIds.map((sid, idx) => ({
    id: sid,
    remoteId: sid,
    host: hostCanon,
    workspace: { path: `/proj/${idx}` },
    agent: { command: 'codex' },
    title: `S${idx}`,
    startedAt: now - 30_000,
  })),
  hosts: [hostCanon],
  syncedHosts: {
    'canon-host': [
      ...twentyIds.slice(1).map((sid, idx) => ({
        id: sid,
        directory_path: `/proj/${idx + 1}`,
        directory_name: `${idx + 1}`,
        agent_name: 'Codex',
        agent_command: 'codex',
        display_name: `S${idx + 1}`,
      })),
      {
        id: newCapacitySessionId,
        directory_path: '/proj/new',
        directory_name: 'new',
        agent_name: 'Codex',
        agent_command: 'codex',
        display_name: 'S9',
      },
    ],
  },
  now,
});
assert.deepEqual(capacityPlan.toClose, [twentyIds[0]]);
assert.equal(capacityPlan.toOpen.length, 1);
assert.equal(capacityPlan.toOpen[0].item.id, newCapacitySessionId);

// 6. CSS checks for top-right zoom step buttons and floating header drag cursor
const layoutCss = fs.readFileSync(path.join(rootDir, 'windows/native/www/layout.css'), 'utf8');
const windowsUi = fs.readFileSync(path.join(rootDir, 'windows/native/web/src/main.js'), 'utf8');
const windowsSsh = fs.readFileSync(path.join(rootDir, 'windows/native/SshTerminalSession.cs'), 'utf8');
const windowsNative = fs.readFileSync(path.join(rootDir, 'windows/native/MainWindow.xaml.cs'), 'utf8');
const scaleCss = fs.readFileSync(path.join(rootDir, 'windows/native/www/scale.css'), 'utf8');
assert.match(layoutCss, /\.scale-control\s+\.scale-step\s*\{[^}]*display:\s*inline-flex;[^}]*align-items:\s*center;[^}]*justify-content:\s*center;[^}]*padding:\s*0;/s);
assert.match(scaleCss, /\.toolbar\s+\.scale-control\s+\.scale-step\s*\{[^}]*padding:\s*0;/s);
assert.match(layoutCss, /\.terminal-card\.terminal-floating\s+\.terminal-head\s*\{[^}]*cursor:\s*move;/s);
assert.match(layoutCss, /\.terminal-card-title\s*\{[^}]*flex:\s*0 1 auto;[^}]*max-width:\s*45%;[^}]*overflow:\s*visible;/s);
assert.match(layoutCss, /\.terminal-card-name\s*\{[^}]*max-width:\s*36ch;/s);
assert.match(windowsUi, /formatSessionTitle\(\{workspace,agent\}\)/);
assert.match(windowsUi, /card\.querySelector\('\.terminal-close\.minimize-session'\)\.hidden = viewMode === 'tabs'/);
assert.match(windowsUi, /if \(viewMode === 'grid'\) actionItems\.push\(\['✎', '编辑实例名称'/);
assert.match(windowsUi, /actionItems\.push\(\['×', '关闭终端'/);
assert.match(windowsUi, /for \(const group of groupSessionsByDeveloper\(items\)\)/);
assert.match(windowsUi, /name\.textContent = grouped \? formatGroupedInstanceLabel\(session, groupIndex, groupCode\) : formatSingleInstanceLabel\(session, groupCode\)/);
assert.match(windowsUi, /developerName\.textContent = formatDeveloperGroupHeading/);
assert.match(windowsUi, /term\.onTitleChange/);
assert.match(windowsUi, /applyAgentSessionTitle\(session, title\)/);
assert.match(windowsUi, /function sessionMatchesHost\(session, host\)/);
assert.match(windowsUi, /const all = \[\.\.\.sessions\.values\(\)\]\.filter\(s => sessionMatchesHost\(s, host\)\);/);
assert.match(windowsUi, /sessionMatchesHost\(session, host\)/);
assert.match(windowsUi, /function renderOperationLogs\(\)/);
assert.match(windowsUi, /function activateRestoredSession\(session\)[\s\S]*connectSession\(session\);/);
assert.match(windowsUi, /if\(msg\.type==='config'\)\{normalizeConfig\(msg\.config\);restoreLocalSessions\(\);reconcileSyncedSessions\(config\.shared_sessions\|\|\{\}\);return;\}/);
assert.match(windowsUi, /findExistingSession\(sessions\.values\(\), \{\s*hostId: host\.id,\s*directoryPath: entry\.directory_path,\s*agentCommand: entry\.agent_command/);
assert.doesNotMatch(windowsUi, /term\.onFocus\(/, 'xterm 5.5 has no public Terminal.onFocus event');
assert.doesNotMatch(windowsUi, /term\.onBlur\(/, 'xterm 5.5 has no public Terminal.onBlur event');
assert.match(windowsUi, /s\.term\.textarea\.addEventListener\('focus'/);
assert.match(windowsUi, /s\.term\.textarea\.addEventListener\('blur'/);
assert.match(windowsUi, /setSessionTitle\(session,\s*name,\s*'manual'\)/);
assert.match(windowsUi, /function agentsForHost\(host\)[\s\S]*host\.agents\s*=\s*\(config\.agents\|\|\[\]\)\.map/);
assert.match(windowsUi, /function allHosts\(\)\s*\{\s*return \[config\.local_host, \...\(config\.hosts \|\| \[\]\)\]/);
assert.match(windowsUi, /if\(!host\.is_local\)post\(\{action:'session-sync'/);
assert.match(windowsUi, /if\(host\?\.is_local\)return;/);
assert.match(windowsUi, /function editLocalHost\(host\)/);
assert.match(windowsUi, /config\.dirty_agent_hosts\.includes\(host\.id\)/);
assert.match(windowsNative, /"\/v1\/agents\/" \+ Uri\.EscapeDataString\(hostId\)/);
assert.match(windowsNative, /username\.Trim\(\)\.ToLowerInvariant\(\) \+ ":" \+ hostId\.ToLowerInvariant\(\)/);
assert.match(windowsNative, /private static JsonObject BuildHostProfile\(JsonObject host, JsonObject config\)[\s\S]*host\["agents"\] as JsonArray/);
assert.match(windowsNative, /config\["local_host"\] as JsonObject/);
assert.match(windowsNative, /Bool\(host, "is_local"\)[\s\S]*CreateLocalAgentCommandStartInfo/);
assert.match(windowsNative, /ReadCodexQuotaAsync\(JsonObject host, string executable\)[\s\S]*app-server --listen stdio:\/\//);
assert.match(windowsNative, /case "mcp-info": ShowMcpInfo\(\); break;/);
assert.match(windowsNative, /private void ShowMcpInfo\(\)[\s\S]*Dispatcher\.CheckAccess\(\)/);
assert.match(windowsNative, /server\.Start\(\);\s*_mcpServer = server;/);
assert.match(windowsSsh, /conversation_summaries\.db/);
assert.match(windowsSsh, /public void StartLocal\(string directory, string agent, int columns, int rows\)/);
assert.match(windowsNative, /\["is_local"\] = true/);
assert.match(layoutCss, /body\.view-tabs \.terminal-quota:not\(\[hidden\]\)\s*\{[^}]*display:\s*inline-flex;/s);
assert.match(layoutCss, /\.instance-developer-children\s*\{[^}]*border-left:\s*1px dotted/s);
assert.match(layoutCss, /\.instance-developer-children\s*\{[^}]*gap:\s*4px;/s);

// 7. Floating header drag & geometry clamping checks
const firstFloat = defaultFloatingRect(1000, 700, 0);
const secondFloat = defaultFloatingRect(1000, 700, 1);
assert.equal(secondFloat.left - firstFloat.left, 24);
assert.equal(secondFloat.top - firstFloat.top, 24);

const moved = computeDraggedFloatingRect({
  originLeft: firstFloat.left,
  originTop: firstFloat.top,
  deltaX: 80,
  deltaY: -40,
  width: firstFloat.width,
  height: firstFloat.height,
  stageWidth: 1000,
  stageHeight: 700,
  headHeight: 29,
});
assert.equal(moved.left, firstFloat.left + 80);
assert.equal(moved.top, firstFloat.top - 40);

// Prevents dragging header above toolbar (top < 0) or completely off-screen
const clampedEdges = computeDraggedFloatingRect({
  originLeft: 100,
  originTop: 100,
  deltaX: 5000,
  deltaY: -500,
  width: 600,
  height: 400,
  stageWidth: 1000,
  stageHeight: 700,
  headHeight: 29,
});
assert.equal(clampedEdges.top, 0);
assert.equal(clampedEdges.left, 880);

const clampedBottom = clampFloatingRect(
  { left: -900, top: 2000, width: 600, height: 400 },
  1000,
  700,
  29,
);
assert.equal(clampedBottom.left, -480);
assert.equal(clampedBottom.top, 671);

console.log('All Windows native sync, floating drag & zoom CSS checks passed.');
