import { Terminal } from '@xterm/xterm';
import { describeSshEndpoint, findHostForEdit, hostEndpointFields, hostSshEndpoints, sshEndpointSignature } from './ssh-endpoints.js';
import { FitAddon } from '@xterm/addon-fit';
import THEMES from './themes.json';
import AGENT_ICONS from '../../../../assets/agent-icons/catalog.json';
import { createAutoConfirmState, observeAutoConfirm, resetAutoConfirm } from './auto-confirm.js';
import { createRemoteAutoConfirmState, createRemoteInputQueue, deliverRemoteEvents, remoteAutoConfirmMode, remoteAutoConfirmMonitorReady, remoteMonitorPaneName } from './remote-auto-confirm.js';
import { agentAvailable, createJarvis, promptReady } from './jarvis.js';
import {
  annotateSessionGroups,
  buildSessionSyncItem,
  developerGroupCode,
  findExistingSession,
  findExistingSyncedSession,
  formatDeveloperGroupHeading,
  formatGroupedInstanceLabel,
  formatSessionTitle,
  formatSingleInstanceLabel,
  groupSessionsByDeveloper,
  isValidSessionId,
  normalizeSessionId,
  planSyncedSessionChanges,
  sessionWorkspaceLabel,
} from './session-sync.js';
import {
  clampFloatingRect,
  computeDraggedFloatingRect,
  defaultFloatingRect,
} from './floating-layout.js';
import {
  attachTerminalShiftSelection,
  rememberTerminalSelection,
  resolveTerminalSelection,
} from './terminal-selection.js';

const $ = (id) => document.getElementById(id);
const browserClient = window.chrome?.webview?.browser === true;
const hostList = $('host-list');
const agentList = $('agent-list');
const workspaceList = $('workspace-list');
const stage = $('session-stage');
const terminalGrid = $('terminal-grid');
const emptyState = $('empty-state');
const formDialog = $('form-dialog');
const form = formDialog.querySelector('form');
let formHostId = '';
const browseDialog = $('browse-dialog');
const downloadDialog = $('download-dialog');
const imageDialog = $('image-dialog');
let imageTargetSession = null;
let selectedImage = null;
let selectedFile = null;
let imageUploadBusy = false;
let clipboardReadPending = false;
let config = { hosts: [], agents: [], tiled: true, ui_scale: 100 };
let settingsThemeBeforePreview = null;
let syncAuthPending = false;
let activeHost = '';
let activeSession = '';
let viewMode = 'tabs';
let tileLayout = 'grid';
let editing = false;
let lastConfigSnapshot = '';
let directoryBrowser = null;
let downloadBrowser = null;
let floatZCounter = 5;
const floatingObservers = [];
let activeFloatDragCleanup = null;
const pendingMcp = new Map();
const pendingRemoteAutoConfirm = new Map();
const pendingTerminalCopies = new Map();
const pendingClipboardReads = new Map();
const sessions = new Map();
const MAX_SESSIONS = 20;
const metricsByHost = new Map();
const quotaByAgent = new Map();
const sshEndpoints = new Map();
const encoder = new TextEncoder();
const tileLayouts = {grid:'⊞ 网格', columns:'⬓ 左右', rows:'⬒ 上下'};
const uiScale = {min:50, max:200, step:browserClient ? 1 : 5};
const tileResizeWeights = new Map();
const pendingTileFitIds = new Set();
let tileFitFrame = 0;

function post(message) {
  if (window.chrome?.webview) window.chrome.webview.postMessage(message);
  else showError('请从 Remote Dev Terminal Windows 程序启动此界面。');
}
function requestRemoteAutoConfirm(session, operation, fields = {}) {
  const requestId = makeId();
  return new Promise((resolve, reject) => {
    const timeout = setTimeout(() => {
      pendingRemoteAutoConfirm.delete(requestId);
      reject(new Error('远端自动确认请求超时。'));
    }, operation === 'sync' ? 45000 : 15000);
    pendingRemoteAutoConfirm.set(requestId, { resolve, reject, timeout });
    post({ action: 'remote-auto-confirm', request_id: requestId, id: session.id,
      remote_session_id: session.remoteId || session.id,
      attempt: session.attempt, operation, ...fields });
  });
}
function remoteMode(session) {
  return remoteAutoConfirmMode({ isRemote: !session.host?.is_local,
    enabled: Boolean(config.auto_enter), state: session.remoteAutoConfirm });
}
function remoteInputError(session, error) {
  if (!session || sessions.get(session.id) !== session) return;
  const message = error instanceof Error ? error.message : String(error || '远端输入协调失败');
  session.term.write(`\r\n\x1b[31m[远端输入未发送：${message}]\x1b[0m\r\n`);
}
function sendTerminalInput(session, data) {
  const mode = remoteMode(session);
  if (mode === 'remote') {
    session.remoteInputQueue.enqueue(data);
  } else if (mode === 'unavailable') {
    if (!session.remoteUnavailableShown) {
      session.remoteUnavailableShown = true;
      remoteInputError(session, session.remoteAutoConfirm?.error || '远端监视器尚未就绪');
    }
  } else {
    post({ action: 'input', id: session.id, data });
  }
}
async function syncRemoteAutoConfirm(session) {
  if (!session || session.host?.is_local || !session.connected) return;
  const state = session.remoteAutoConfirm;
  const revision = state.revision = (state.revision || 0) + 1;
  state.syncPending = true;
  state.error = '';
  try {
    const result = await requestRemoteAutoConfirm(session, 'sync', {
      enabled: Boolean(config.auto_enter),
      monitoring_enabled: true,
      delay_seconds: Math.max(1, Math.min(30, Math.ceil((Number(config.auto_enter_delay) || 1000) / 1000))),
    });
    if (state.revision !== revision) return;
    state.syncPending = false;
    state.configureReply = result.configure_reply || null;
    state.startReply = result.start_reply || null;
    state.error = result.error || '';
    state.monitorReady = remoteAutoConfirmMonitorReady(state);
    state.ready = remoteMode(session) === 'remote';
    session.remoteUnavailableShown = false;
    if (session.terminalFocused) void session.remoteInputQueue.setFocused(state.ready);
    if (state.monitorReady && !session.remoteEventsTimer) {
      session.remoteEventsTimer = setInterval(() => { void pollRemoteAutoConfirmEvents(session); }, 6000);
      void pollRemoteAutoConfirmEvents(session);
    } else if (!state.monitorReady) {
      clearInterval(session.remoteEventsTimer);
      session.remoteEventsTimer = null;
    }
  } catch (error) {
    if (state.revision !== revision) return;
    state.syncPending = false;
    state.error = error instanceof Error ? error.message : String(error);
    state.ready = false;
    state.monitorReady = false;
    remoteInputError(session, state.error);
  }
}
function syncRemoteAutoConfirmSettings() {
  for (const session of sessions.values()) {
    if (!session.host?.is_local && session.connected) void syncRemoteAutoConfirm(session);
  }
}
let taskEventAudioContext = null;
function publishRemoteTaskEvent(session, event) {
  if (!session || sessions.get(session.id) !== session) return false;
  session.remoteAutoConfirm.eventsPublished ||= new Set();
  if (session.remoteAutoConfirm.eventsPublished.has(event.event_id)) return true;
  const failed = event.kind === 'failed';
  const title = failed ? '任务执行失败' : '任务已完成';
  const detail = String(event.detail || '').replace(/[\r\n\x00-\x1f]+/g, ' ').slice(-220);
  session.term.write(`\r\n\x1b[1;${failed ? '31' : '32'}m[远端任务${title}] ${detail}\x07\x1b[0m\r\n`);
  try {
    taskEventAudioContext ||= new AudioContext();
    if (taskEventAudioContext.state === 'suspended') void taskEventAudioContext.resume();
    const oscillator = taskEventAudioContext.createOscillator();
    const gain = taskEventAudioContext.createGain();
    oscillator.frequency.value = failed ? 880 : 660;
    gain.gain.setValueAtTime(0.12, taskEventAudioContext.currentTime);
    gain.gain.exponentialRampToValueAtTime(0.001, taskEventAudioContext.currentTime + 0.32);
    oscillator.connect(gain); gain.connect(taskEventAudioContext.destination);
    oscillator.start(); oscillator.stop(taskEventAudioContext.currentTime + 0.33);
  } catch {}
  session.remoteAutoConfirm.eventsPublished.add(event.event_id);
  return true;
}
async function pollRemoteAutoConfirmEvents(session) {
  if (!session.remoteAutoConfirm.monitorReady || session.remoteEventsBusy) return;
  session.remoteEventsBusy = true;
  try {
    const result = await requestRemoteAutoConfirm(session, 'events');
    const pane = remoteMonitorPaneName(session.remoteId || session.id);
    const events = (result.events || []).filter(event => event.session_id === pane);
    await deliverRemoteEvents(events,
      event => publishRemoteTaskEvent(session, event),
      eventId => requestRemoteAutoConfirm(session, 'ack', { event_id: eventId }));
  } catch {} finally { session.remoteEventsBusy = false; }
}
function copyTerminalSelection(session) {
  if (!session?.term) return false;
  const liveText = currentTerminalSelection(session);
  const text = resolveTerminalSelection(liveText, session.selectedText);
  if (!text) {
    showTerminalCopyFeedback(session, false, '没有可复制的选中文字。');
    return false;
  }
  if (liveText) session.selectedText = rememberTerminalSelection(session.selectedText, liveText);
  const requestId = makeId();
  const timeout = setTimeout(() => {
    pendingTerminalCopies.delete(requestId);
    showTerminalCopyFeedback(session, false, '复制没有收到系统确认，请重试。', requestId);
  }, 5000);
  pendingTerminalCopies.set(requestId, { session, text, timeout });
  post({ action: 'write-clipboard-text', request_id: requestId, text });
  return true;
}

function browserTerminalSelection(session) {
  const terminalElement = session?.term?.element;
  const selection = window.getSelection?.();
  if (!terminalElement || !selection || selection.isCollapsed) return '';
  if (!terminalElement.contains(selection.anchorNode) || !terminalElement.contains(selection.focusNode)) return '';
  return selection.toString();
}

function currentTerminalSelection(session) {
  if (session.shiftSelection?.text) return session.shiftSelection.text;
  const browserText = browserTerminalSelection(session);
  if (browserText) return browserText;
  const xtermText = session?.term?.hasSelection() ? session.term.getSelection() : '';
  return xtermText;
}
function showTerminalCopyFeedback(session, success, message, token = makeId()) {
  const button = session?.card?.querySelector('.copy-session');
  if (!button) return;
  button.dataset.copyFeedback = token;
  button.textContent = success ? '✓' : '!';
  button.title = message;
  setTimeout(() => {
    if (button.dataset.copyFeedback !== token) return;
    button.textContent = '⧉';
    button.title = '复制选中文字；按住 Shift 拖动可选择';
    delete button.dataset.copyFeedback;
  }, 1800);
}
function escapeHtml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (c) => ({ '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;' })[c]);
}
function allHosts() { return [config.local_host, ...(config.hosts || [])].filter(host => host && (!browserClient || !host.is_local)); }
function visibleHosts() { return allHosts().filter(host => !host.hidden); }
function currentHost() { return allHosts().find((h) => h.id === activeHost) || null; }
function sessionMatchesHost(session, host) {
  if (!session) return false;
  if (!host) return true;
  const sh = session.host;
  if (!sh) return true;
  if (sh.id && host.id && sh.id === host.id) return true;
  if (sh.sync_id && host.sync_id && sh.sync_id === host.sync_id) return true;
  if (sh.name && host.name && sh.name === host.name) return true;
  const sAddr = sh.address || sh.lan_address || sh.external_address || '';
  const hAddr = host.address || host.lan_address || host.external_address || '';
  if (sAddr && hAddr && sAddr === hAddr && (sh.username || '') === (host.username || '')) return true;
  return false;
}
function agentsForHost(host) {
  if (!host) return config.agents || [];
  if (!Array.isArray(host.agents)) host.agents=(config.agents||[]).map(agent=>({...agent}));
  return host.agents;
}
function mutableAgents(host) { return agentsForHost(host); }
function currentAgent() { const list=agentsForHost(currentHost()); return list[Math.max(0, Number(currentHost()?.selected_agent)||0)] || null; }
function quotaKey(hostId,command) { return `${hostId||''}\0${command||''}`; }
function agentExecutable(command) {
  const word = String(command || '').trimStart().match(/^"([^"]+)"|^'([^']+)'|^([^\s"']+)/);
  return (word?.[1] || word?.[2] || word?.[3] || '').split(/[\\/]/).pop().toLowerCase();
}
function supportsQuota(command) { return ['codex','codex2','codx','agy','agy2'].includes(agentExecutable(command)); }
function makeId() { return crypto.randomUUID().replaceAll('-', ''); }
function currentTheme(themeName=config.theme) { return THEMES[themeName] || THEMES.cyberpunk; }
function applyTheme(themeName=config.theme) {
  const t=currentTheme(themeName), root=document.documentElement;
  themeName=Object.hasOwn(THEMES,themeName)?themeName:'cyberpunk';
  const vars={bg:t.win_bg,panel:t.surface,panel2:t.control_bg,panel3:t.control_hover,line:t.border,text:t.fg,muted:t.subtitle,accent:t.accent,'accent-dark':t.accent_bg,danger:t.quota_low,'sidebar-bg':t.sidebar_bg,'toolbar-bg':t.toolbar_bg,'popup-bg':t.popup_bg,'control-fg':t.control_fg,brand:t.brand,section:t.section,'manage-fg':t.manage_fg,'tab-fg':t.tab_fg,'tile-grid-bg':t.tile_grid_bg,'tile-header-bg':t.tile_header_bg,'tile-focused-bg':t.tile_focused_bg,'drop-border':t.drop_border,'drop-bg':t.drop_bg,'drop-header':t.drop_header,'hover-overlay':t.hover_overlay,'quota-ok':t.quota_ok,'quota-warn':t.quota_warn,'dot-idle':t.dot_idle,'dot-run':t.dot_run,'dot-wait':t.dot_wait,'term-bg':t.term_bg,'term-fg':t.term_fg,'accent-text':t.accent_text,'accent-fg':t.accent_fg};
  for(const [key,value] of Object.entries(vars)) root.style.setProperty(`--${key}`,value);
  root.dataset.theme=themeName;
  root.style.colorScheme=themeName==='light'?'light':'dark';
  $('theme-select').value=themeName;
  for(const s of sessions.values()) s.term.options.theme=terminalTheme(t);
}
function terminalTheme(t=currentTheme()) {
  const palette=t.term_palette||['#182230','#b91c1c','#15803d','#a16207','#1d4ed8','#7e22ce','#0e7490','#475569','#64748b','#dc2626','#16a34a','#ca8a04','#2563eb','#9333ea','#0284c7','#0f172a'];
  return {background:t.term_bg,foreground:t.term_fg,cursor:t.cursor_color||t.accent,selectionBackground:t.highlight_bg||t.accent_bg,selectionForeground:t.highlight_fg||t.accent_fg,black:palette[0],red:palette[1],green:palette[2],yellow:palette[3],blue:palette[4],magenta:palette[5],cyan:palette[6],white:palette[7],brightBlack:palette[8],brightRed:palette[9],brightGreen:palette[10],brightYellow:palette[11],brightBlue:palette[12],brightMagenta:palette[13],brightCyan:palette[14],brightWhite:palette[15]};
}
function terminalFontSize(scale=config.ui_scale) {
  const factor=scale>=100?scale/100:Math.max(.88,1-(1-scale/100)*.24);
  return 13*factor;
}
function sidebarMinimumWidth(scale=config.ui_scale) {
  const target=scale>=100?Math.round(250*scale/100):Math.max(210,Math.round(250*scale/100));
  return target+32;
}
function applyUiScale(scale=config.ui_scale) {
  const value=Math.max(uiScale.min,Math.min(uiScale.max,Math.round(Number(scale) || 100)));
  config.ui_scale=value;
  $('scale-value').value=value + '%';
  $('scale-down').disabled=value === uiScale.min;
  $('scale-up').disabled=value === uiScale.max;
  document.documentElement.style.setProperty('--ui-scale',String(value/100));
  const minimum=sidebarMinimumWidth(value);
  config.sidebar_width=Math.min(2000,Math.max(minimum,Number(config.sidebar_width)||294));
  document.querySelector('.sidebar').style.width=`${config.sidebar_width}px`;
  for(const session of sessions.values()) {
    session.term.options.fontSize=terminalFontSize(value);
    try{session.fit.fit();}catch{}
  }
}
function fitSessions(){for(const session of sessions.values())try{session.fit.fit();}catch{}}
function sendConfig(sshPasswordChange) {
  config.local_sessions = [...sessions.values()]
    .filter(session => session.host?.is_local)
    .map(session => ({
      id: session.id,
      directory_path: session.workspace.path,
      directory_name: session.workspace.name,
      agent_name: session.agent.name,
      agent_command: session.agent.command,
      display_name: session.title,
      title_source: session.titleSource || 'default',
    }));
  const previous=lastConfigSnapshot?JSON.parse(lastConfigSnapshot):{hosts:[],agents:[]};
  const oldHosts=new Map((previous.hosts||[]).map(h=>[h.id,h]));
  config.dirty_host_profiles ||= [];
  config.dirty_workspaces ||= [];
  config.dirty_workspace_orders ||= [];
  config.dirty_agent_hosts ||= [];
  for(const host of config.hosts){
    const old=oldHosts.get(host.id);
    if(!old||['name','username','lan_address','lan_port','external_address','external_port','sync_id','icon','selected_agent'].some(k=>JSON.stringify(old[k]??'')!==JSON.stringify(host[k]??'')))
      if(!config.dirty_host_profiles.includes(host.id))config.dirty_host_profiles.push(host.id);
    if(!old||JSON.stringify(old.directories||[])!==JSON.stringify(host.directories||[]))
      if(!config.dirty_workspaces.includes(host.id))config.dirty_workspaces.push(host.id);
    if(!old||JSON.stringify(old.agents||[])!==JSON.stringify(host.agents||[])) {
      if(!config.dirty_agent_hosts.includes(host.id))config.dirty_agent_hosts.push(host.id);
      if(!config.dirty_host_profiles.includes(host.id))config.dirty_host_profiles.push(host.id);
    }
  }
  for(const old of previous.hosts||[])if(!config.hosts.some(h=>h.id===old.id)){config.deleted_host_profiles ||= [];if(!config.deleted_host_profiles.includes(old.id))config.deleted_host_profiles.push(old.id);}
  config.agents_dirty=false;
  config.current_host_id = activeHost;
  config.tiled = viewMode === 'grid';
  config.tile_layout = tileLayout;
  lastConfigSnapshot=JSON.stringify(config);
  post({ action: 'save-config', config, ...(sshPasswordChange ? {ssh_password_change:sshPasswordChange} : {}) });
}
function setBusy(value) { $('connection-status').classList.toggle('busy', value); }
function showError(message) { window.alert(message); }
function hasSyncSession(value = config) {
  return Boolean(value.sync_url && value.sync_token);
}

function renderSyncSetupGuide() {
  const guide = $('sync-setup-guide');
  if (!guide) return;
  const savedUrl = normalizeSyncUrl(config.sync_url);
  const draftUrl = normalizeSyncUrl($('sync-url')?.value);
  const currentStep = draftUrl !== savedUrl || !savedUrl
    ? 1
    : !hasSyncSession()
      ? 2
      : !config.auto_sync_enabled
        ? 3
        : 0;
  guide.hidden = currentStep === 0;
  guide.dataset.step = String(currentStep);
  for (const item of guide.querySelectorAll('[data-sync-step]')) {
    const step = Number(item.dataset.syncStep);
    const complete = currentStep === 0 || step < currentStep;
    const current = step === currentStep;
    item.classList.toggle('is-complete', complete);
    item.classList.toggle('is-current', current);
    if (current) item.setAttribute('aria-current', 'step');
    else item.removeAttribute('aria-current');
  }
}

function renderSyncAccount() {
  const signedIn = hasSyncSession();
  $('sync-account').textContent = signedIn ? config.sync_username || '已登录' : '未登录';
  $('sync-account-mode').textContent = signedIn ? (config.offline_mode ? ' · 已登录，离线模式下同步已暂停' : ' · 已登录') : '';
  $('sync-login').hidden = signedIn;
  $('sync-logout').hidden = !signedIn;
  $('sync-login').disabled = $('sync-logout').disabled = syncAuthPending;
  $('sync-admin-users').hidden = !signedIn || !config.sync_is_admin;
  renderSyncSetupGuide();
}

function showSyncAuthStatus(message) {
  const status = $('sync-auth-status');
  status.hidden = !message;
  status.textContent = message;
}

function requestSyncAuth(mode, credentials = {}) {
  syncAuthPending = true;
  renderSyncAccount();
  showSyncAuthStatus(mode === 'login' ? '正在登录…' : '正在退出登录…');
  post({ action: 'sync-auth', mode, ...credentials });
}

function normalizeSyncUrl(value) {
  return String(value ?? '').trim().replace(/\/+$/, '');
}

function setSyncUrl(value) {
  const url = normalizeSyncUrl(value);
  if (url === normalizeSyncUrl(config.sync_url)) return;
  config.sync_url = url;
  config.sync_token = '';
  config.sync_username = '';
  config.sync_is_admin = false;
}

function autoEnterSignature(term) {
  const buffer=term.buffer.active;
  const start=Math.max(0,buffer.viewportY ?? buffer.baseY ?? 0);
  const lines=[];
  for(let row=start;row<start+term.rows;row++) {
    let line=buffer.getLine(row)?.translateToString(true)||'';
    line=line.trim().replace(/^[│┃║| ]+|[│┃║| ]+$/g,'').trim();
    if(line&&!/^\[(?:rdt_[0-9a-fA-F]+|\d+)\]\s+\d+:\S+/.test(line))lines.push(line);
  }
  const normalize=value=>value.replace(/\b\d{1,2}:\d{2}(?::\d{2})?\b/g,'').replace(/\(\d+(?:\.\d+)?s\)/g,'').replace(/[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]/g,'').trim();
  const option=/^\s*(?:[›❯>➜→*●◉]|\[[xX*]\]|\([xX*]\))\s*(?:\d+[.)]\s*)?(.*)$/;
  const cursor=/^\s*(?:[›❯●◉]|\[[xX*]\]|\([xX*]\))/;
  const affirmative=/^(?:yes\b|allow\b|approve\b|proceed\b|continue\b|always\b|允许|批准|同意|继续|确认|总是)/i;
  const request=/(?:approv(?:e|al)|allow|would you like|do you want|proceed|continue|permission|confirm|execute|apply|install|run|resume|recover|restore|授权|批准|是否允许|需要确认|是否继续|确认执行|[?？])/i;
  const enterPrompt=/(?:press\s+(?:enter|return)\s+to\s+(?:continue|confirm|approve)|按\s*(?:回车|enter)\s*(?:继续|确认|批准|同意))[:\s?.!]*$/i;
  const yesDefault=/[\[(](?:Y\/(?:n|no)|Yes\/no)[\])][:\s?.]*$/;
  for(let index=lines.length-1;index>Math.max(-1,lines.length-45);index--){
    const match=option.exec(lines[index]);if(!match)continue;
    if(!affirmative.test(match[1]))return '';
    for(let question=index-1;question>Math.max(-1,index-150);question--){
      if(request.test(lines[question]))return normalize(lines.slice(Math.max(0,question-4),index+1).join('\n'));
    }
    if(cursor.test(lines[index]))return normalize(lines.slice(Math.max(0,index-4),index+1).join('\n'));
    return '';
  }
  for(let index=lines.length-1;index>Math.max(-1,lines.length-20);index--)
    if(yesDefault.test(lines[index])||enterPrompt.test(lines[index]))return normalize(lines.slice(Math.max(0,index-4),index+1).join('\n'));

  const clean=lines.filter(line=>!Array.from(line).every(char=>'─━═╭╮╰╯┌┐└┘+ '.includes(char)));
  const footerPattern=/^press\s+(?:enter|return)\s+to\s+confirm\s+or\s+(?:esc|escape)\s+to\s+cancel[.!]?$/i;
  let footer=-1;
  for(let index=clean.length-1;index>Math.max(-1,clean.length-5);index--)
    if(footerPattern.test(clean.slice(index).join(' '))){footer=index;break;}
  if(footer<0)return '';
  const approvalCursor=/^(?:[›❯➜●◉]|>\s*\d+[.)])/;
  let selected=-1;
  for(let index=footer-1;index>=0;index--)if(approvalCursor.test(clean[index])){selected=index;break;}
  if(selected<0)return '';
  const choice=/^(?:[›❯>➜●◉]\s*)?\d+[.)]\s*(.*)$/.exec(clean[selected]);
  if(!choice)return '';
  const parts=[choice[1]];
  for(const line of clean.slice(selected+1,Math.min(footer,selected+6))){if(/^(?:[›❯>➜●◉]\s*)?\d+[.)]/.test(line))break;parts.push(line);}
  const label=parts.join(' ').replace(/\s+/g,' ').trim();
  if(parts.length===1||! /^(?:yes,\s*(?:proceed|just this once|grant these permissions for this turn|grant for this turn with strict auto review)|allow once)\s*(?:\([a-z]\))?$/i.test(label))return '';
  return normalize([...clean.slice(Math.max(0,selected-2),selected),label].join('\n'));
}
function watchAutoEnter(session) {
  if(remoteMode(session)!=='local'||!config.auto_enter||!session.connected||sessions.get(session.id)!==session){resetAutoConfirm(session.autoState);return;}
  const signature=autoEnterSignature(session.term);
  if(observeAutoConfirm(session.autoState,signature,Date.now(),config.auto_enter_delay))post({action:'input',id:session.id,data:'\r'});
}
function updateEditing() {
  document.body.classList.toggle('editing', editing);
  $('edit-mode').classList.toggle('selected', editing);
  $('edit-mode').title = editing ? '完成管理' : '管理主机、开发者和工作区';
  $('edit-mode').setAttribute('aria-label', $('edit-mode').title);
  $('edit-mode').querySelector('.edit-label').hidden = editing;
  $('edit-mode').querySelector('.done-label').hidden = !editing;
  renderHosts();
  renderAgents();
  renderWorkspaces();
}
function normalizeConfig(raw, remappedHosts = {}) {
  const hadConfig = Boolean(lastConfigSnapshot);
  const previous = hadConfig ? JSON.parse(lastConfigSnapshot) : null;
  const previousActiveHost = activeHost;
  const previousViewMode = viewMode;
  const previousTileLayout = tileLayout;
  config = raw && typeof raw === 'object' ? raw : { hosts: [], agents: [] };
  if (formDialog.open && Object.hasOwn(remappedHosts, formHostId)) formHostId = remappedHosts[formHostId];
  if (previous && ((previous.sync_username || '') !== (config.sync_username || '')
      || Boolean(previous.offline_mode) !== Boolean(config.offline_mode))) jarvis.reset();
  if (!Array.isArray(config.local_sessions)) config.local_sessions=[];
  if (!Array.isArray(config.hosts)) config.hosts=[];
  if (!Array.isArray(config.agents)) config.agents=[];
  if (!config.agents.length) config.agents=[{name:'Codex',command:'codex'},{name:'OpenCode',command:'opencode'},{name:'Antigravity',command:'agy'},{name:'Shell',command:'bash -l',icon:'brand:shell'}];
  if (!config.local_host || typeof config.local_host !== 'object') config.local_host={id:'__local__',name:'本机',username:'',is_local:true,selected_agent:0,agents:config.agents.map(agent=>({...agent})),directories:[]};
  config.local_host.id='__local__';
  config.local_host.is_local=true;
  config.local_host.name=String(config.local_host.name||'本机');
  config.local_host.agents=Array.isArray(config.local_host.agents)?config.local_host.agents:config.agents.map(agent=>({...agent}));
  config.local_host.directories=Array.isArray(config.local_host.directories)?config.local_host.directories:[];
  config.local_host.selected_agent=Number.isInteger(config.local_host.selected_agent)?config.local_host.selected_agent:0;
  config.local_host.hidden=Boolean(config.local_host.hidden);
  for (const [i,host] of config.hosts.entries()) {
    host.id ||= makeId();
    host.directories ||= [];
    host.legacy_address ??= host.address || '';
    host.lan_address ??= '';
    host.external_address ??= host.address || '';
    host.selected_agent=Number.isInteger(host.selected_agent) ? host.selected_agent : 0;
    if (!Array.isArray(host.agents)) host.agents=config.agents.map(agent=>({...agent}));
  }
  if (!Array.isArray(config.dirty_agent_hosts)) config.dirty_agent_hosts=[];
  if (!config.agent_sync_revisions || typeof config.agent_sync_revisions !== 'object') config.agent_sync_revisions={};
  const hasHost = id => allHosts().some(host => host.id === id);
  const remappedActiveHost = Object.hasOwn(remappedHosts, previousActiveHost) ? remappedHosts[previousActiveHost] : previousActiveHost;
  const savedHost = hadConfig && hasHost(remappedActiveHost) ? remappedActiveHost : '';
  activeHost = savedHost || (hasHost(config.default_host_id) ? config.default_host_id : hasHost(config.current_host_id) ? config.current_host_id : visibleHosts()[0]?.id || '');
  if (allHosts().find(host=>host.id===activeHost)?.hidden) activeHost=visibleHosts()[0]?.id||'';
  if (!hasHost(config.default_host_id) || allHosts().find(host=>host.id===config.default_host_id)?.hidden) config.default_host_id=visibleHosts()[0]?.id||'';
  if (!hasHost(config.default_host_id) && activeHost) config.default_host_id = activeHost;
  viewMode = config.tiled ? 'grid' : 'tabs';
  tileLayout=Object.hasOwn(tileLayouts,config.tile_layout)?config.tile_layout:'grid';
  document.body.classList.toggle('sidebar-hidden',Boolean(config.sidebar_hidden));
  renderSyncAccount();
  const hostsChanged = !previous || JSON.stringify(previous.hosts) !== JSON.stringify(config.hosts) || JSON.stringify(previous.local_host)!==JSON.stringify(config.local_host) || previousActiveHost !== activeHost;
  const agentsChanged = !previous || JSON.stringify(previous.agents) !== JSON.stringify(config.agents);
  const themeChanged = !previous || previous.theme !== config.theme;
  const scaleChanged = !previous || Number(previous.ui_scale) !== Number(config.ui_scale) || Number(previous.sidebar_width) !== Number(config.sidebar_width);
  const sidebarHiddenChanged = !previous || Boolean(previous.sidebar_hidden) !== Boolean(config.sidebar_hidden);
  const viewChanged = !previous || previousViewMode !== viewMode || previousTileLayout !== tileLayout;
  const syncChanged = !previous || previous.offline_mode !== config.offline_mode || previous.auto_sync_enabled !== config.auto_sync_enabled || previous.sync_username !== config.sync_username || previous.sync_url !== config.sync_url || hasSyncSession(previous) !== hasSyncSession();
  if (!hadConfig || themeChanged) applyTheme();
  if (!hadConfig || scaleChanged) applyUiScale();
  if (hadConfig && sidebarHiddenChanged && !scaleChanged) fitSessions();
  lastConfigSnapshot=JSON.stringify(config);
  if (!hadConfig || viewChanged || themeChanged) {
    render();
    return;
  }
  if (hostsChanged) {
    renderHosts();
    renderWorkspaces();
  } else if (syncChanged) {
    renderSyncStatus();
  }
  if (agentsChanged || hostsChanged) {
    renderAgents();
    syncSessionHostAndIconVisuals();
  }
}

function openSettings() {
  settingsThemeBeforePreview=config.theme||'cyberpunk';
  $('theme-select').value=config.theme||'cyberpunk';
  $('auto-enter').checked = Boolean(config.auto_enter);
  $('auto-enter-delay').value=String(Math.min(30000,Math.max(50,Number(config.auto_enter_delay)||1000)));
  $('quota-interval').value=String(Math.min(300,Math.max(15,Number(config.agent_quota_interval_seconds)||60)));
  $('metrics-interval').value=String(Math.min(300,Math.max(5,Number(config.host_metrics_interval_seconds)||5)));
  $('sync-interval').value=String(Math.min(300,Math.max(5,Number(config.sync_interval_seconds)||5)));
  $('sync-url').value=config.sync_url||'';
  $('auto-sync').checked=Boolean(config.auto_sync_enabled);
  $('offline-mode').checked=Boolean(config.offline_mode);
  if (!syncAuthPending) showSyncAuthStatus('');
  renderSyncAccount();
  $('settings-dialog').showModal();
}
function hostMetric(label, value, description, warning) {
  const metric = document.createElement('span');
  metric.className = 'host-metric';
  const ring = document.createElement('span');
  ring.className = 'host-metric-ring';
  ring.setAttribute('aria-hidden', 'true');
  const percent = Number.isFinite(value) ? Math.max(0, Math.min(100, value)) : null;
  if (percent !== null) {
    ring.style.setProperty('--metric-value', percent + '%');
    ring.classList.add(warning ? 'warning' : 'measured');
  }
  const text = document.createElement('span');
  text.textContent = label + ' ' + (percent === null ? '—' : Math.round(percent) + '%');
  metric.title = description + ' ' + (percent === null ? '暂不可用' : Math.round(percent) + '%');
  metric.append(ring, text);
  return metric;
}

function renderHosts() {
  hostList.replaceChildren();
  allHosts().forEach((host,index)=>{
    if(host.hidden&&!editing)return;
    const row=document.createElement('div');row.className='flat-list-row';
    const button=document.createElement('button');button.type='button';button.className=`flat-list-button${host.id===activeHost?' selected':''}`;
    button.classList.add('with-indicators');
    const identity = document.createElement('span');
    identity.className = 'host-identity';
    const icon = document.createElement('span');
    icon.className = 'host-icon';
    icon.setAttribute('aria-hidden', 'true');
    const hostIcon = typeof host.icon === 'string' ? host.icon.trim() : '';
    if (hostIcon && hostIcon !== '⌘') {
      icon.textContent = hostIcon;
    } else {
      icon.classList.add('host-icon-default');
    }
    const label=document.createElement('span');
    label.className='host-label';
    const name=document.createElement('span');name.className='flat-list-name';name.textContent=host.name||host.username||'主机';
    const remembered=host.is_local?null:sshEndpoints.get(host.id);
    const endpoint=remembered?.signature===sshEndpointSignature(host)?remembered:null;
    const detail=document.createElement('span');detail.className='flat-list-detail';
    detail.textContent = host.is_local ? '本机终端' : describeSshEndpoint(host, endpoint);
    label.append(name,detail);
    identity.append(icon, label);
    const metrics=host.is_local?null:metricsByHost.get(host.id);
    const metricPair=document.createElement('span');
    metricPair.className='host-metrics';
    metricPair.append(
      hostMetric('MEM',metrics?.memory,'内存余量',metrics?.memory<20),
      hostMetric('CPU',metrics?.cpu,'CPU 占用率',metrics?.cpu>80),
    );
    button.append(identity,metricPair);
    button.title=`${detail.textContent}\n点击切换主机`;
    button.addEventListener('click',()=>{activeHost=host.id;sendConfig();render();});row.append(button);
    if(editing){const actions=document.createElement('span');actions.className='flat-list-actions';const edit=document.createElement('button');edit.type='button';edit.textContent='✎';edit.title=host.is_local?'编辑本机名称':'编辑主机';edit.addEventListener('click',()=>host.is_local?editLocalHost(host):editHost(host));const makeDefault=document.createElement('button');makeDefault.type='button';makeDefault.textContent=config.default_host_id===host.id?'★':'☆';makeDefault.title=config.default_host_id===host.id?'默认启动主机':'设为默认启动主机';makeDefault.disabled=Boolean(host.hidden);makeDefault.setAttribute('aria-label',makeDefault.title);makeDefault.addEventListener('click',()=>{config.default_host_id=host.id;sendConfig();renderHosts();});actions.append(edit,makeDefault);if(host.is_local){const hide=document.createElement('button');hide.type='button';hide.textContent=host.hidden?'显示':'隐藏';hide.title=host.hidden?'显示本机主机入口':'隐藏本机主机入口';hide.disabled=!host.hidden&&visibleHosts().length<=1;hide.addEventListener('click',()=>{host.hidden=!host.hidden;if(host.hidden&&activeHost===host.id)activeHost=visibleHosts()[0]?.id||'';if(host.hidden&&config.default_host_id===host.id)config.default_host_id=visibleHosts()[0]?.id||'';sendConfig();render();});actions.append(hide);}else{const remove=document.createElement('button');remove.type='button';remove.textContent='×';remove.title='删除主机';remove.addEventListener('click',()=>{if(!confirm(`删除主机“${host.name}”及其工作区？`))return;if(host.credential_id)post({action:'clear-host-password',credential_id:host.credential_id});post({action:'delete-host-profile',host_id:host.id});config.hosts.splice(config.hosts.indexOf(host),1);if(config.default_host_id===host.id)config.default_host_id=allHosts()[0]?.id||'';activeHost=allHosts()[0]?.id||'';sendConfig();render();});actions.append(remove);}row.append(actions);}
    hostList.append(row);
  });
  if (!hostList.childElementCount) {
    const hint = document.createElement('div');
    hint.className = 'muted small empty-note';
    hint.textContent = editing ? '没有已保存的主机，请添加主机。' : '请点击顶部“编辑”后添加主机';
    hostList.append(hint);
  }
  $('add-host').disabled=false;
  renderSyncStatus();
}
function quotaBattery(window, description, showPercent) {
  const battery = document.createElement('span');
  battery.className = 'quota-battery';
  const percent = Number.isFinite(window?.remaining) ? Math.max(0, Math.min(100, window.remaining)) : null;
  battery.title = description + ' ' + (percent === null ? '暂不可用' : Math.round(percent) + '%');
  battery.setAttribute('role', 'img');
  battery.setAttribute('aria-label', battery.title);
  const icon = document.createElement('span');
  icon.className = 'quota-battery-icon';
  const fill = document.createElement('span');
  fill.className = 'quota-battery-fill';
  if (percent !== null) {
    fill.style.width = percent + '%';
    fill.classList.add(percent < 5 ? 'low' : percent < 20 ? 'warning' : 'ok');
  }
  icon.append(fill);
  const number = document.createElement('span');
  number.className = 'quota-number';
  number.textContent = percent === null ? '--' : Math.round(percent) + (showPercent ? '%' : '');
  battery.append(icon, number);
  return battery;
}

function renderQuotaBatteries(root, quota, {showPercent = false, showReset = false} = {}) {
  const windows = quota?.windows ?? [];
  const hourly = windows.find(window => window.label !== '7d');
  const weekly = windows.find(window => window.label === '7d');
  const period = (hourly?.label ?? '5h').replace(/h$/, ' 小时').replace(/min$/, ' 分钟');
  root.replaceChildren(
    quotaBattery(hourly, period + '剩余额度', showPercent),
    quotaBattery(weekly, '周剩余额度', showPercent),
  );
  if (showReset) {
    const reset = document.createElement('span');
    reset.className = 'quota-number quota-reset';
    reset.textContent = weekly?.reset?.replace(/d$/, '') || '--';
    reset.title = '周额度重置天数';
    root.append(reset);
  }
}

const tokenTotalFormat = new Intl.NumberFormat('zh-CN', { notation: 'compact', maximumFractionDigits: 1 });
const tokenDetailFormat = new Intl.NumberFormat('zh-CN');

function renderOpenCodeUsage(root, quota) {
  root.classList.add('model-usage');
  const usage = quota?.modelUsage;
  if (!usage) {
    root.textContent = '用量 —';
    root.title = quota?.error || '正在获取 OpenCode 用量…';
    return;
  }
  const formatDetails = ({ input, output }) => `输入 ${tokenDetailFormat.format(input)}，输出 ${tokenDetailFormat.format(output)} tokens`;
  root.textContent = `${usage.days} 天 ${tokenTotalFormat.format(usage.input + usage.output)} tokens`;
  const details = [...usage.models]
    .sort((left, right) => (right.input + right.output) - (left.input + left.output))
    .map(model => {
      const name = model.provider ? `${model.provider}/${model.id}` : model.id;
      return `${name}${model.variant ? ` (${model.variant})` : ''} · ${formatDetails(model)}`;
    });
  root.title = [`OpenCode 近 ${usage.days} 天用量 · ${formatDetails(usage)}`, ...details].join('\n');
}

function agentIcon(value) {
  if (!value || value === '✳') return null;
  const key = value.startsWith('brand:') ? value.slice(6) : '';
  if (Object.hasOwn(AGENT_ICONS, key)) {
    const img = document.createElement('img');
    img.className = 'agent-icon';
    img.src = `agent-icons/${key}.png`;
    img.alt = '';
    return img;
  }
  if (key || [...value].length > 8) return null;
  const symbol = document.createElement('span');
  symbol.className = 'agent-icon';
  symbol.textContent = value;
  symbol.setAttribute('aria-hidden', 'true');
  return symbol;
}
function sessionAgentIcon(session) {
  const host = allHosts().find(host => host.id === session.host.id) ?? session.host;
  const agents = agentsForHost(host);
  const preset = agents.find(agent => agent.id && agent.id === session.agent.id) ??
    agents.find(agent => agent.command === session.agent.command && agent.name === session.agent.name);
  return agentIcon(preset?.icon ?? session.agent.icon);
}
function configuredDeveloperIndex(session) {
  const host = allHosts().find(item => item.id === session?.host?.id) ?? session?.host;
  if (!host) return -1;
  const agents = agentsForHost(host);
  if (session.agent?.id) {
    const byId = agents.findIndex(agent => agent.id && agent.id === session.agent.id);
    if (byId >= 0) return byId;
  }
  const exact = agents.findIndex(agent => agent.command === session.agent?.command && agent.name === session.agent?.name);
  if (exact >= 0) return exact;
  return agents.findIndex(agent => agent.command === session.agent?.command);
}
function configuredWorkspaceIndex(session) {
  const host = allHosts().find(item => item.id === session?.host?.id) ?? session?.host;
  const workspaces = host?.directories || [];
  if (session.workspace?.id) {
    const byId = workspaces.findIndex(workspace => workspace.id && workspace.id === session.workspace.id);
    if (byId >= 0) return byId;
  }
  return workspaces.findIndex(workspace => workspace.path === session.workspace?.path);
}
function renderAgents() {
  const host=currentHost(), list=agentsForHost(host);
  agentList.replaceChildren();
  list.forEach((agent,index)=>{
    const row=document.createElement('div');row.className='flat-list-row';
    const button=document.createElement('button');button.type='button';button.className=`flat-list-button${index===(host?.selected_agent||0)?' selected':''}`;
    const name=document.createElement('span');name.className='flat-list-name';
    name.textContent=`${developerGroupCode(index)}. ${agent.name||agent.command}`;
    const label = document.createElement('span');
    label.className = 'agent-label';
    const icon = agentIcon(agent.icon);
    if (icon) label.append(icon);
    label.append(name);
    const quota=quotaByAgent.get(quotaKey(host?.id,agent.command));
    const detail=document.createElement('span');
    if (host && agentExecutable(agent.command) === 'opencode') {
      button.classList.add('with-indicators');
      detail.className = 'quota-batteries';
      renderOpenCodeUsage(detail, quota);
    } else if (host && supportsQuota(agent.command)) {
      button.classList.add('with-indicators');
      detail.className='quota-batteries';
      renderQuotaBatteries(detail,quota,{showReset:true});
      if (!quota?.windows?.length) detail.title=quota?.error||'正在获取额度…';
    } else {
      button.classList.add('with-command');
      detail.className='flat-list-detail';
      detail.textContent=agent.command;
    }
    button.append(label,detail);button.title=`${agent.command}${detail.title?`\n${detail.title}`:''}\n点击选择开发者`;button.addEventListener('click',()=>{if(!host)return;host.selected_agent=index;sendConfig();render();});row.append(button);
    if(editing){const actions=document.createElement('span');actions.className='flat-list-actions';const up=document.createElement('button');up.type='button';up.textContent='↑';up.title='上移开发者';up.disabled=index===0;up.addEventListener('click',()=>moveAgentAt(index,-1));const down=document.createElement('button');down.type='button';down.textContent='↓';down.title='下移开发者';down.disabled=index===list.length-1;down.addEventListener('click',()=>moveAgentAt(index,1));const edit=document.createElement('button');edit.type='button';edit.textContent='✎';edit.title='编辑开发者';edit.addEventListener('click',()=>editAgent(index));const remove=document.createElement('button');remove.type='button';remove.textContent='×';remove.title='删除开发者';remove.addEventListener('click',()=>{if(!confirm(`删除开发者“${agent.name}”？`))return;const target=mutableAgents(host);target.splice(index,1);if(host)host.selected_agent=Math.max(0,index-1);sendConfig();render();});actions.append(up,down,edit,remove);row.append(actions);}
    agentList.append(row);
  });
  if(!list.length){const hint=document.createElement('div');hint.className='muted small empty-note';hint.textContent='请先选择主机，再点击顶部“编辑”添加开发者';agentList.append(hint);}
  $('add-agent').disabled=false;
}
function renderSyncStatus() {
  const status = $('sync-status');
  if (config.offline_mode) status.textContent = '离线模式';
  else if (hasSyncSession()) {
    const label = config.auto_sync_enabled ? '跨设备同步' : '已登录';
    status.textContent = config.sync_username ? `${label} · ${config.sync_username}` : label;
  } else status.textContent = config.sync_url ? '同步账号未登录' : '跨设备同步未配置';
}
function renderWorkspaces() {
  const host=currentHost(), workspaces=host?.directories || [];
  workspaceList.replaceChildren();
  $('empty-workspaces').style.display=workspaces.length?'none':'block';
  let dragFromIndex = -1;
  workspaces.forEach((workspace,index)=>{
    const row=document.createElement('div'); row.className='workspace-row';
    if (editing) {
      row.draggable = true;
      row.addEventListener('dragstart', (event) => {
        if (event.target instanceof HTMLElement && event.target.closest('.workspace-edit button')) {
          event.preventDefault();
          return;
        }
        dragFromIndex = index;
        row.classList.add('is-dragging');
        if (event.dataTransfer) {
          event.dataTransfer.effectAllowed = 'move';
          event.dataTransfer.setData('text/plain', String(index));
        }
      });
      row.addEventListener('dragover', (event) => {
        if (dragFromIndex < 0 || dragFromIndex === index) return;
        event.preventDefault();
        if (event.dataTransfer) event.dataTransfer.dropEffect = 'move';
        row.classList.add('is-drop-target');
      });
      row.addEventListener('dragleave', () => {
        row.classList.remove('is-drop-target');
      });
      row.addEventListener('drop', (event) => {
        row.classList.remove('is-drop-target');
        const raw = event.dataTransfer?.getData('text/plain');
        const from = dragFromIndex >= 0 ? dragFromIndex : Number(raw);
        dragFromIndex = -1;
        if (!Number.isInteger(from) || from < 0 || from === index) return;
        event.preventDefault();
        reorderWorkspace(from, index);
      });
      row.addEventListener('dragend', () => {
        dragFromIndex = -1;
        row.classList.remove('is-dragging');
        for (const item of workspaceList.querySelectorAll('.is-drop-target')) item.classList.remove('is-drop-target');
      });
    }
    const open=document.createElement('button'); open.className='workspace-button';
    open.innerHTML=`<span class="workspace-icon" aria-hidden="true">📁</span><span class="workspace-name"></span>`;
    open.querySelector('.workspace-name').textContent=`${index + 1}. ${workspace.name || workspace.path}`;
    open.title=workspace.path || ''; open.addEventListener('click',()=>openSession(index)); row.append(open);
    const actions=document.createElement('span'); actions.className='workspace-edit';
    const grip=document.createElement('span'); grip.className='workspace-drag-handle'; grip.textContent='⋮⋮'; grip.title='拖动调整工作区排序'; grip.setAttribute('aria-hidden','true');
    const pin=document.createElement('button'); pin.type='button'; pin.textContent='⤒'; pin.title='置顶工作区'; pin.disabled=index===0; pin.addEventListener('click',()=>moveWorkspaceToEdge(index,true));
    const up=document.createElement('button'); up.type='button'; up.textContent='↑'; up.title='上移工作区（Shift+点击置顶）'; up.disabled=index===0; up.addEventListener('click',(event)=>event.shiftKey?moveWorkspaceToEdge(index,true):moveWorkspace(index,-1));
    const down=document.createElement('button'); down.type='button'; down.textContent='↓'; down.title='下移工作区（Shift+点击置底）'; down.disabled=index===workspaces.length-1; down.addEventListener('click',(event)=>event.shiftKey?moveWorkspaceToEdge(index,false):moveWorkspace(index,1));
    const edit=document.createElement('button'); edit.type='button'; edit.textContent='✎'; edit.title='编辑工作区'; edit.addEventListener('click',()=>editWorkspace(index));
    const remove=document.createElement('button'); remove.type='button'; remove.textContent='×'; remove.title='删除工作区'; remove.addEventListener('click',()=>deleteWorkspace(index));
    actions.append(grip,pin,up,down,edit,remove); row.append(actions); workspaceList.append(row);
  });
  $('add-workspace').disabled=!host;
}
function tileRows(docked) {
  if (docked.length === 0) return [];
  if (viewMode === 'tabs') return [[docked.find(session => session.id === activeSession) ?? docked[0]]];
  if (tileLayout === 'rows') return docked.map(session => [session]);
  if (tileLayout === 'columns' || docked.length <= 2) return [docked];
  const firstRowSize = Math.ceil(docked.length / 2);
  return [docked.slice(0, firstRowSize), docked.slice(firstRowSize)];
}

function getTileWeights(key, count) {
  const saved = tileResizeWeights.get(key);
  if (saved?.length === count) return saved.slice();
  const weights = Array(count).fill(1);
  tileResizeWeights.set(key, weights);
  return weights.slice();
}

function makeTileSplitter(axis, key, index, count) {
  const splitter = document.createElement('div');
  splitter.className = `tile-splitter tile-splitter-${axis}`;
  splitter.dataset.axis = axis;
  splitter.dataset.weightKey = key;
  splitter.dataset.weightIndex = String(index);
  splitter.dataset.weightCount = String(count);
  splitter.setAttribute('role', 'separator');
  splitter.setAttribute('aria-orientation', axis === 'x' ? 'vertical' : 'horizontal');
  splitter.setAttribute('aria-label', axis === 'x' ? '调整终端卡片宽度' : '调整终端卡片高度');
  splitter.title = axis === 'x' ? '拖动调整卡片宽度' : '拖动调整卡片高度';
  splitter.addEventListener('pointerdown', (event) => startTileResize(event, splitter));
  return splitter;
}

function fitTileNode(node) {
  const ids = node.dataset.sessionId
    ? [node.dataset.sessionId]
    : [...node.querySelectorAll('.tile-cell[data-session-id]')].map((cell) => cell.dataset.sessionId);
  for (const id of ids) {
    if (id) pendingTileFitIds.add(id);
  }
  if (tileFitFrame) return;
  tileFitFrame = requestAnimationFrame(() => {
    tileFitFrame = 0;
    for (const id of pendingTileFitIds) {
      try { sessions.get(id)?.fit.fit(); } catch {}
    }
    pendingTileFitIds.clear();
  });
}

function resizeTileSplitter(splitter, delta) {
  const before = splitter.previousElementSibling;
  const after = splitter.nextElementSibling;
  if (!before || !after) return;
  const axis = splitter.dataset.axis;
  const key = splitter.dataset.weightKey;
  const index = Number(splitter.dataset.weightIndex);
  const count = Number(splitter.dataset.weightCount);
  const weights = getTileWeights(key, count);
  const beforeRect = before.getBoundingClientRect();
  const afterRect = after.getBoundingClientRect();
  const beforeSize = axis === 'x' ? beforeRect.width : beforeRect.height;
  const afterSize = axis === 'x' ? afterRect.width : afterRect.height;
  const pairSize = beforeSize + afterSize;
  if (!Number.isFinite(pairSize) || pairSize <= 0) return;
  const minSize = Math.min(axis === 'x' ? 128 : 96, pairSize / 2);
  const nextBeforeSize = Math.max(minSize, Math.min(pairSize - minSize, beforeSize + delta));
  const pairWeight = weights[index] + weights[index + 1];
  weights[index] = pairWeight * nextBeforeSize / pairSize;
  weights[index + 1] = pairWeight - weights[index];
  tileResizeWeights.set(key, weights);
  before.style.flex = `${weights[index]} 1 0px`;
  after.style.flex = `${weights[index + 1]} 1 0px`;
  fitTileNode(before);
  fitTileNode(after);
}

function startTileResize(event, splitter) {
  if (event.button !== 0) return;
  event.preventDefault();
  const axis = splitter.dataset.axis;
  const pointerId = event.pointerId;
  const start = axis === 'x' ? event.clientX : event.clientY;
  let previous = start;
  document.body.classList.add('resizing-tiles', axis === 'x' ? 'resizing-tiles-x' : 'resizing-tiles-y');
  const move = (moveEvent) => {
    if (moveEvent.pointerId !== pointerId) return;
    const current = axis === 'x' ? moveEvent.clientX : moveEvent.clientY;
    resizeTileSplitter(splitter, current - previous);
    previous = current;
  };
  const finish = (finishEvent) => {
    if (finishEvent?.pointerId !== undefined && finishEvent.pointerId !== pointerId) return;
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', finish);
    window.removeEventListener('pointercancel', finish);
    splitter.removeEventListener('lostpointercapture', finish);
    document.body.classList.remove('resizing-tiles', 'resizing-tiles-x', 'resizing-tiles-y');
    fitTileNode(splitter.previousElementSibling || splitter);
    fitTileNode(splitter.nextElementSibling || splitter);
    if (splitter.hasPointerCapture?.(pointerId)) splitter.releasePointerCapture(pointerId);
  };
  splitter.addEventListener('lostpointercapture', finish);
  try { splitter.setPointerCapture(pointerId); } catch {}
  window.addEventListener('pointermove', move);
  window.addEventListener('pointerup', finish);
  window.addEventListener('pointercancel', finish);
}

function updateRunningHeaders() {
  const now = performance.now();
  for (const session of sessions.values()) {
    const running = session.lastOutputAt > 0 && now - session.lastOutputAt < 2500;
    session.card?.querySelector('.terminal-head')?.classList.toggle('running', running);
    session.instanceButton?.classList.toggle('running', running);
  }
}

function renderSessionQuota(session) {
  const openCode = agentExecutable(session.agent.command) === 'opencode';
  if (!openCode && !supportsQuota(session.agent.command)) return;
  const root = session.card?.querySelector('.terminal-quota');
  if (!root) return;
  root.hidden = false;
  const quota = quotaByAgent.get(quotaKey(session.host.id, session.agent.command));
  if (openCode) renderOpenCodeUsage(root, quota);
  else renderQuotaBatteries(root, quota, {showPercent: viewMode === 'tabs' || session.floating});
}

function bringFloatingToFront(session, card = session?.card) {
  if (!session?.floating) return;
  if (session.floatZ !== floatZCounter) session.floatZ = ++floatZCounter;
  if (card) card.style.zIndex = String(session.floatZ);
}

function enableFloatingHeaderDrag(session, card, head) {
  let dragState = null;
  const finishDrag = (event) => {
    if (!dragState) return;
    if (event && event.pointerId !== undefined && dragState.pointerId !== event.pointerId) return;
    window.removeEventListener('pointermove', onPointerMove);
    window.removeEventListener('pointerup', finishDrag);
    window.removeEventListener('pointercancel', finishDrag);
    if (dragState.captured && head.hasPointerCapture?.(dragState.pointerId)) {
      try { head.releasePointerCapture(dragState.pointerId); } catch {}
    }
    card.classList.remove('floating-dragging');
    dragState = null;
    activeFloatDragCleanup = null;
  };
  const onPointerMove = (event) => {
    if (!dragState || event.pointerId !== dragState.pointerId) return;
    const dx = event.clientX - dragState.startX;
    const dy = event.clientY - dragState.startY;
    if (!dragState.active) {
      if (Math.abs(dx) < 3 && Math.abs(dy) < 3) return;
      dragState.active = true;
      card.classList.add('floating-dragging');
      if (head.setPointerCapture) {
        try {
          head.setPointerCapture(event.pointerId);
          dragState.captured = true;
        } catch {}
      }
    }
    const stageRect = stage.getBoundingClientRect();
    const next = computeDraggedFloatingRect({
      originLeft: dragState.originLeft,
      originTop: dragState.originTop,
      deltaX: dx,
      deltaY: dy,
      width: dragState.width,
      height: dragState.height,
      stageWidth: stageRect.width,
      stageHeight: stageRect.height,
      headHeight: dragState.headHeight,
    });
    session.floatRect = next;
    card.style.left = `${next.left}px`;
    card.style.top = `${next.top}px`;
  };
  head.addEventListener('pointerdown', (event) => {
    if (event.button !== 0) return;
    if (event.target.closest('button, input, select, a, .terminal-tools')) return;
    activeFloatDragCleanup?.();
    bringFloatingToFront(session, card);
    const stageRect = stage.getBoundingClientRect();
    const cardRect = card.getBoundingClientRect();
    const originLeft = session.floatRect?.left ?? Math.round(cardRect.left - stageRect.left);
    const originTop = session.floatRect?.top ?? Math.round(cardRect.top - stageRect.top);
    const width = session.floatRect?.width ?? Math.round(cardRect.width);
    const height = session.floatRect?.height ?? Math.round(cardRect.height);
    session.floatRect = { left: originLeft, top: originTop, width, height };
    dragState = {
      pointerId: event.pointerId,
      startX: event.clientX,
      startY: event.clientY,
      originLeft,
      originTop,
      width,
      height,
      headHeight: head.getBoundingClientRect().height || 29,
      active: false,
      captured: false,
    };
    activeFloatDragCleanup = () => finishDrag();
    window.addEventListener('pointermove', onPointerMove);
    window.addEventListener('pointerup', finishDrag);
    window.addEventListener('pointercancel', finishDrag);
  });
}

function renderSessions({ focus = true } = {}) {
  const host = currentHost();
  const all = [...sessions.values()].filter(s => sessionMatchesHost(s, host));
  const docked = all.filter(session => !session.minimized && !session.floating);
  const rows = tileRows(docked);
  const hasVisible = rows.length > 0 || all.some(session => session.floating);
  if (!all.some(s => s.id === activeSession)) {
    activeSession = all.length > 0 ? (docked[0]?.id || all[0].id) : null;
  }
  emptyState.classList.toggle('hidden', hasVisible);
  terminalGrid.classList.toggle('visible', hasVisible);
  $('view-mode').textContent = viewMode === 'tabs' ? '标签模式' : '平铺模式';
  document.body.classList.toggle('view-tabs', viewMode === 'tabs');
  const layoutButton = $('layout-grid');
  layoutButton.textContent = tileLayouts[tileLayout];
  layoutButton.hidden = viewMode !== 'grid';
  layoutButton.disabled = docked.length < 2;
  activeFloatDragCleanup?.();
  for (const observer of floatingObservers) observer.disconnect();
  floatingObservers.length = 0;
  terminalGrid.replaceChildren();
  const rowBySession = new Map();
  const cellBySession = new Map();
  const rowWeightsKey = `rows:${tileLayout}:${docked.map((session) => session.id).join('|')}`;
  const rowWeights = getTileWeights(rowWeightsKey, rows.length);
  rows.forEach((rowSessions, rowIndex) => {
    if (rowIndex > 0) terminalGrid.append(makeTileSplitter('y', rowWeightsKey, rowIndex - 1, rows.length));
    const row = document.createElement('div');
    row.className = 'terminal-row';
    row.style.flex = `${rowWeights[rowIndex]} 1 0px`;
    const columnWeightsKey = `columns:${tileLayout}:${rowSessions.map((session) => session.id).join('|')}`;
    const columnWeights = getTileWeights(columnWeightsKey, rowSessions.length);
    rowSessions.forEach((session, columnIndex) => {
      if (columnIndex > 0) row.append(makeTileSplitter('x', columnWeightsKey, columnIndex - 1, rowSessions.length));
      const cell = document.createElement('div');
      cell.className = 'tile-cell';
      cell.dataset.sessionId = session.id;
      cell.style.flex = `${columnWeights[columnIndex]} 1 0px`;
      row.append(cell);
      cellBySession.set(session.id, cell);
      rowBySession.set(session.id, row);
    });
    terminalGrid.append(row);
  });
  const stageRect = stage.getBoundingClientRect();
  for (const s of all) {
    const row = rowBySession.get(s.id);
    const tileCell = cellBySession.get(s.id);
    const card=document.createElement('section');
    card.className='terminal-card';
    card.classList.toggle('active', s.id === activeSession);
    card.classList.toggle('inactive', !row && !s.floating);
    card.innerHTML=`<div class="terminal-head"><svg class="terminal-running-outline" aria-hidden="true"><rect x="2.5" y="2.5" width="calc(100% - 5px)" height="calc(100% - 5px)" rx="2"></rect></svg><span class="terminal-card-title agent-label" title="双击重命名"><span class="terminal-card-name">${escapeHtml(s.title)}</span><button class="terminal-close rename-session" title="编辑实例名称">✎</button></span><span class="terminal-quota quota-batteries" hidden></span><span class="terminal-tools"><button type="button" class="terminal-close reconnect-session" title="重新连接 SSH">重新连接</button><button type="button" class="terminal-close copy-session" title="复制选中文字；按住 Shift 拖动可选择">⧉</button><button type="button" class="terminal-close image-session" title="上传图片或文件" aria-label="上传图片或文件"><svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10 13V3m0 0L6 7m4-4 4 4M3 12v5h14v-5"/></svg></button><button type="button" class="terminal-close minimize-session" title="最小化">−</button><button type="button" class="terminal-close float-session" title="${s.floating ? '还原到工作区' : '浮动窗口'}">□</button><button type="button" class="terminal-close close-session" title="关闭终端">×</button></span></div><div class="terminal-body"></div>`;
    const head = card.querySelector('.terminal-head');
    const title = card.querySelector('.terminal-card-title');
    const icon = sessionAgentIcon(s);
    if (icon) title.prepend(icon);
    const reconnect = card.querySelector('.reconnect-session');
    reconnect.hidden = s.connected;
    reconnect.disabled = s.connecting;
    reconnect.textContent = s.connecting ? '连接中…' : '重新连接';
    reconnect.addEventListener('click', () => connectSession(s));
    const copyButton = card.querySelector('.terminal-close.copy-session');
    copyButton.addEventListener('pointerdown', event => {
      event.stopPropagation();
      if (event.button === 0) event.preventDefault();
      const selectedText = currentTerminalSelection(s);
      if (selectedText) s.selectedText = rememberTerminalSelection(s.selectedText, selectedText);
    });
    copyButton.addEventListener('click', () => copyTerminalSelection(s));
    card.querySelector('.terminal-close.close-session').addEventListener('click',()=>closeSession(s.id));
    card.querySelector('.terminal-close.rename-session').addEventListener('click',event=>{event.stopPropagation();renameSession(s);});
    card.querySelector('.terminal-close.rename-session').addEventListener('dblclick',event=>event.stopPropagation());
    title.addEventListener('dblclick',()=>renameSession(s));
  card.querySelector('.terminal-close.image-session').hidden=Boolean(s.host.is_local);
  card.querySelector('.terminal-close.image-session').addEventListener('click',()=>chooseImage(s));
    card.querySelector('.terminal-close.minimize-session').hidden = viewMode === 'tabs';
    card.querySelector('.terminal-close.float-session').hidden = viewMode === 'tabs';
    card.querySelector('.terminal-close.minimize-session').addEventListener('click',()=>minimizeSession(s));
    card.querySelector('.terminal-close.float-session').addEventListener('click',()=>toggleFloat(s));
    // Keep native drag-and-drop on the title bar only. Making the whole card
    // draggable steals terminal body drags from xterm's text selection, most
    // noticeably when a TUI has enabled mouse tracking.
    head.draggable = !s.floating;
    if (!s.floating) {
      card.addEventListener('dragstart',event=>{event.dataTransfer.setData('text/plain',s.id);event.dataTransfer.effectAllowed='move';card.classList.add('dragging');});
      card.addEventListener('dragend',()=>card.classList.remove('dragging'));
      card.addEventListener('dragover',event=>{event.preventDefault();card.classList.add('drop-target');});
      card.addEventListener('dragleave',()=>card.classList.remove('drop-target'));
      card.addEventListener('drop',event=>{event.preventDefault();card.classList.remove('drop-target');moveSession(event.dataTransfer.getData('text/plain'),s.id);});
    }
    card.addEventListener('pointerdown',()=>{
      if (s.floating) bringFloatingToFront(s, card);
      if (activeSession === s.id) return;
      sessions.get(activeSession)?.card?.classList.remove('active');
      activeSession = s.id;
      card.classList.add('active');
      renderInstances();
    });
    if(s.minimized) card.classList.add('terminal-minimized');
    if(s.floating) {
      card.classList.add('terminal-floating');
      if (s.floatZ) card.style.zIndex = String(s.floatZ);
      if (s.floatRect) {
        if (stageRect.width > 0 && stageRect.height > 0) {
          s.floatRect = clampFloatingRect(s.floatRect, stageRect.width, stageRect.height);
        }
        card.style.left = `${s.floatRect.left}px`;
        card.style.top = `${s.floatRect.top}px`;
        card.style.width = `${s.floatRect.width}px`;
        card.style.height = `${s.floatRect.height}px`;
      }
      enableFloatingHeaderDrag(s, card, head);
    }
    const body=card.querySelector('.terminal-body');
    (tileCell ?? terminalGrid).append(card);
    s.card=card;
    renderSessionQuota(s);
    if (!s.opened) { s.term.open(body); s.opened=true; }
    else if (s.term.element && s.term.element.parentElement!==body) body.append(s.term.element);
    if (!s.selectionPointerAttached && s.term.element) {
      s.shiftSelection = attachTerminalShiftSelection(s.term);
      s.term.element.addEventListener('pointerdown', event => {
        if (event.button === 0) s.selectedText = '';
        s.term.focus();
      });
      s.selectionPointerAttached = true;
    }
    if (!s.focusEventsAttached && s.term.textarea) {
      s.term.textarea.addEventListener('focus', () => {
        s.terminalFocused = true;
        if (remoteMode(s) === 'remote') void s.remoteInputQueue.setFocused(true);
      });
      s.term.textarea.addEventListener('blur', () => {
        s.terminalFocused = false;
        void s.remoteInputQueue.setFocused(false);
      });
      s.focusEventsAttached = true;
    }
    s.term.element.style.height='100%';
  }
  // Populate every row before measuring so all terminals see their final widths.
  for (const s of all) {
    if (rowBySession.has(s.id) || s.floating) s.fit.fit();
    if (s.floating && s.card && typeof ResizeObserver !== 'undefined') {
      let lastWidth = s.card.offsetWidth;
      let lastHeight = s.card.offsetHeight;
      const observer = new ResizeObserver(() => {
        if (!s.card?.isConnected || s.card.classList.contains('floating-dragging')) return;
        const width = s.card.offsetWidth;
        const height = s.card.offsetHeight;
        if (width <= 0 || height <= 0 || (width === lastWidth && height === lastHeight)) return;
        lastWidth = width;
        lastHeight = height;
        s.floatRect = {
          left: s.floatRect?.left ?? s.card.offsetLeft,
          top: s.floatRect?.top ?? s.card.offsetTop,
          width,
          height,
        };
        try { s.fit.fit(); } catch {}
      });
      observer.observe(s.card);
      floatingObservers.push(observer);
    }
  }
  if (focus && !jarvis?.isOpen() && !document.querySelector('dialog[open]')) sessions.get(activeSession)?.term.focus();
  $('session-count').textContent=`${all.length} / ${MAX_SESSIONS}`;
  updateRunningHeaders();
  renderInstances();
  renderMinimized();
}
function render() { renderSessions(); updateEditing(); }

function renderInstances() {
  const section = $('instances-section'), root = $('instances-list');
  root.replaceChildren();
  for (const session of sessions.values()) session.instanceButton = null;
  const host = currentHost();
  const items = [...sessions.values()].filter(session => sessionMatchesHost(session, host) && (viewMode === 'grid'
    ? session.minimized
    : !session.floating));
  section.hidden = !items.length;
  if (section.hidden) return;
  const renderInstanceRow = (session, container, grouped = false, groupIndex = 0, groupCode = '') => {
    const row = document.createElement('div');
    row.className = `flat-list-row instance-row${grouped ? ' instance-developer-row' : ''}`;
    const button = document.createElement('button');
    button.type = 'button';
    button.className = `flat-list-button instance-session-button${session.id === activeSession ? ' selected' : ''}`;
    button.title = session.minimized ? '点击恢复已最小化终端' : '切换到终端';
    const outline = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    outline.classList.add('terminal-running-outline');
    outline.setAttribute('aria-hidden', 'true');
    const outlineRect = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
    outlineRect.setAttribute('x', '2.5');
    outlineRect.setAttribute('y', '2.5');
    outlineRect.setAttribute('width', 'calc(100% - 5px)');
    outlineRect.setAttribute('height', 'calc(100% - 5px)');
    outlineRect.setAttribute('rx', '2');
    outline.append(outlineRect);
    const label = document.createElement('span');
    label.className = 'agent-label';
    if (!grouped) {
      const icon = sessionAgentIcon(session);
      if (icon) label.append(icon);
    }
    const name = document.createElement('span');
    name.className = 'flat-list-name';
    const metadata = annotations.get(session.id) || {};
    name.textContent = metadata.instanceLabel || (grouped
      ? formatGroupedInstanceLabel(session, groupIndex, groupCode)
      : formatSingleInstanceLabel(session, groupCode));
    label.append(name);
    button.append(outline, label);
    session.instanceButton = button;
    button.classList.toggle('running', session.lastOutputAt > 0 && performance.now() - session.lastOutputAt < 2500);
    button.addEventListener('click', () => {
      if (session.minimized) {
        restoreSession(session.id);
        return;
      }
      activeSession = session.id;
      renderSessions();
      session.term.focus();
    });
    const actions = document.createElement('span');
    actions.className = 'flat-list-actions instance-actions';
    const actionItems = [];
    if (viewMode === 'grid') actionItems.push(['✎', '编辑实例名称', () => renameSession(session)]);
    actionItems.push(['×', '关闭终端', () => closeSession(session.id)]);
    row.classList.add(actionItems.length === 1 ? 'actions-one' : 'actions-two');
    for (const [symbol, tooltip, action] of actionItems) {
      const control = document.createElement('button');
      control.type = 'button';
      control.textContent = symbol;
      control.title = tooltip;
      control.addEventListener('click', action);
      actions.append(control);
    }
    row.append(button, actions);
    container.append(row);
  };
  const annotations = computeSessionAnnotations();
  const groups = groupSessionsByDeveloper(items).map((group, index) => ({ group, index,
    developerIndex: configuredDeveloperIndex(group.sessions[0])
  })).sort((left, right) => {
    if (left.developerIndex >= 0 && right.developerIndex >= 0) return left.developerIndex - right.developerIndex;
    if (left.developerIndex >= 0) return -1;
    if (right.developerIndex >= 0) return 1;
    return left.index - right.index;
  });
  for (const { group, index: fallbackOrder } of groups) {
    const firstSession = group.sessions[0];
    const metadata = annotations.get(firstSession.id) || {};
    const groupCode = metadata.groupCode || developerGroupCode(configuredDeveloperIndex(firstSession) >= 0
      ? configuredDeveloperIndex(firstSession)
      : fallbackOrder);
    if (group.sessions.length < 2) {
      renderInstanceRow(firstSession, root, false, 1, groupCode);
      continue;
    }
    const groupRoot = document.createElement('div');
    groupRoot.className = 'instance-developer-group';
    const heading = document.createElement('div');
    heading.className = 'agent-label instance-developer-heading';
    const icon = sessionAgentIcon(group.sessions[0]);
    if (icon) heading.append(icon);
    else {
      const fallback = document.createElement('span');
      fallback.className = 'agent-icon';
      fallback.textContent = '✳';
      fallback.setAttribute('aria-hidden', 'true');
      heading.append(fallback);
    }
    const developerName = document.createElement('span');
    developerName.className = 'flat-list-name';
    developerName.textContent = formatDeveloperGroupHeading(group.sessions[0].agent?.name || group.sessions[0].agent?.command || '开发者', groupCode);
    heading.append(developerName);
    const children = document.createElement('div');
    children.className = 'instance-developer-children';
    group.sessions.forEach((session, idx) => renderInstanceRow(session, children, true, idx + 1, groupCode));
    groupRoot.append(heading, children);
    root.append(groupRoot);
  }
}

function setSessionTitle(session, rawTitle, titleSource = 'manual') {
  const nextTitle = String(rawTitle || '').replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, 512);
  if (!nextTitle) return false;
  session.title = nextTitle;
  session.titleSource = titleSource;
  const syncId = session.remoteId || session.id;
  if (!session.host.is_local) post({
    action: 'session-sync',
    method: 'PUT',
    host: session.host,
    id: syncId,
    item: buildSessionSyncItem({ id: syncId, workspace: session.workspace, agent: session.agent, title: session.title, titleSource: session.titleSource }),
  });
  updateOperationLogTitles(session, session.title, titleSource);
  if (session.host?.is_local) sendConfig();
  renderSessions();
  return true;
}

function renameSession(session){
  const name=prompt('终端会话名称',session.title);
  if(name?.trim()) setSessionTitle(session, name, 'manual');
}

function applyAgentSessionTitle(session, rawTitle) {
  const title=String(rawTitle||'').replace(/[\u0000-\u001f\u007f]/g,' ').trim().slice(0,512);
  if(!title||session.titleSource==='manual'||(title===session.title&&session.titleSource==='agent'))return;
  session.title=title;
  session.titleSource='agent';
  const nameEl=session.card?.querySelector('.terminal-card-name');
  if(nameEl)nameEl.textContent=title;
  if(!session.host.is_local)post({action:'session-sync',method:'PUT',host:session.host,id:session.remoteId||session.id,item:buildSessionSyncItem(session)});
  updateOperationLogTitles(session,title,'agent');
  if(session.host?.is_local)sendConfig();
  renderInstances();
  renderMinimized();
}

function updateOperationLogTitles(session, title, titleSource) {
  const ids=new Set([session.id,session.remoteId].filter(Boolean).map(normalizeSessionId));
  const changed=[];
  config.operation_logs=(Array.isArray(config.operation_logs)?config.operation_logs:[]).map(entry=>{
    if(!ids.has(normalizeSessionId(entry.session_id||'')))return entry;
    const updated={...entry,session_name:title,title_source:titleSource,updated_at:Date.now()};
    changed.push(updated);
    return updated;
  });
  for(const entry of changed)if(!session.host.is_local)post({action:'record-operation-log',entry});
  if($('operation-logs-dialog')?.open)renderOperationLogs();
}
function moveSession(sourceId,targetId){if(!sourceId||sourceId===targetId)return;const items=[...sessions.entries()];const from=items.findIndex(([,s])=>s.id===sourceId),to=items.findIndex(([,s])=>s.id===targetId);if(from<0||to<0)return;const [item]=items.splice(from,1);items.splice(to,0,item);sessions.clear();for(const [id,s] of items)sessions.set(id,s);renderSessions();}
function toggleFloat(session){
  session.floating = !session.floating;
  activeSession = session.id;
  if (session.floating) {
    session.floatZ = ++floatZCounter;
    if (!session.floatRect) {
      const stageRect = stage.getBoundingClientRect();
      if (stageRect.width > 0 && stageRect.height > 0) {
        const floatingIndex = [...sessions.values()].filter((item) => item.floating && item !== session).length;
        session.floatRect = defaultFloatingRect(stageRect.width, stageRect.height, floatingIndex);
      }
    }
  }
  renderSessions();
}
function minimizeSession(session){session.minimized=true;session.floating=false;renderSessions();}
function restoreSession(id){const session=sessions.get(id);if(!session)return;if(session.host?.id&&session.host.id!==activeHost){activeHost=session.host.id;}session.minimized=false;activeSession=id;renderSessions();session.term.focus();}
function activateRestoredSession(session){
  if(session.host?.id&&session.host.id!==activeHost)activeHost=session.host.id;
  if(session.minimized)restoreSession(session.id);
  else{activeSession=session.id;renderSessions();session.term.focus();}
  connectSession(session);
}
function renderMinimized(){const bar=$('minimized-sessions');if(!bar)return;bar.replaceChildren();bar.style.display=viewMode==='grid'?'none':'flex';if(viewMode==='grid')return;const host=currentHost();for(const s of sessions.values()){if(!s.minimized||!sessionMatchesHost(s,host))continue;const b=document.createElement('button');b.className='button quiet';b.textContent=`● ${s.title}`;b.title='恢复终端';b.addEventListener('click',()=>restoreSession(s.id));bar.append(b);}}
function chooseImage(session){openImageDialog(session);}

function showForm(title, fields, initial, onSave, onDelete=null, hostId='') {
  formHostId = hostId;
  $('form-title').textContent=title; $('form-error').textContent='';
  const container=$('form-fields'); container.replaceChildren();
  const inputs={};
  for (const field of fields) {
    const label=document.createElement('label');
    const input=document.createElement('input');
    input.type=field.type||'text';
    input.autocomplete='off';
    input.dataset.key=field.key;
    if (field.title) label.title=field.title;
    if (input.type==='checkbox') {
      label.className='check-row';
      input.checked=Boolean(initial?.[field.key]??field.value);
      label.append(input,field.label);
    } else if (input.type==='password') {
      input.className='input';
      input.dataset.sensitive='true';
      input.placeholder=field.placeholder||'';
      input.value=initial?.[field.key]??field.value??'';
      const wrap=document.createElement('div');
      wrap.className='password-input-row';
      const toggle=document.createElement('button');
      toggle.type='button';
      toggle.className='button quiet password-toggle';
      toggle.textContent='显示';
      toggle.setAttribute('aria-label', `显示或隐藏${field.label}`);
      toggle.addEventListener('click',()=>{
        const hidden=input.type==='password';
        input.type=hidden?'text':'password';
        toggle.textContent=hidden?'隐藏':'显示';
      });
      wrap.append(input,toggle);
      label.append(field.label,wrap);
    } else {
      input.className='input';
      input.placeholder=field.placeholder||'';
      input.value=initial?.[field.key]??field.value??'';
      label.append(field.label,input);
    }
    container.append(label);
    inputs[field.key]=input;
  }
  const actions=formDialog.querySelector('.dialog-actions');
  actions.querySelector('.delete-form')?.remove();
  $('form-browse').hidden=true;
  if (onDelete) { const del=document.createElement('button'); del.type='button'; del.className='button danger-button delete-form'; del.textContent='删除'; del.addEventListener('click',()=>{formDialog.close('delete');onDelete();}); actions.prepend(del); }
  form.onsubmit=(event)=>{
    event.preventDefault();
    const values=Object.fromEntries(Object.entries(inputs).map(([k,v])=>[k,v.type==='checkbox'?v.checked:k==='path'||v.dataset.sensitive==='true'?v.value:v.value.trim()]));
    const error=onSave(values);
    if (error) { $('form-error').textContent=error; return; }
    formDialog.close('save');
  };
  formDialog.showModal();
  Object.values(inputs)[0]?.focus();
  return inputs;
}
const missingEditHost = '同步后找不到此主机，请重新打开编辑。';
function getFormHost() { return findHostForEdit(allHosts(), formHostId); }
function findEditedItemIndex(items, original, legacyKey) {
  const index = items.indexOf(original);
  if (index >= 0) return index;
  return items.findIndex(item => original.id && item.id ? item.id === original.id : item[legacyKey] === original[legacyKey]);
}
function editHost(host=null) {
  const { lan, external } = hostSshEndpoints(host || {});
  const controls=showForm(host?'编辑主机':'添加主机',[
    {key:'name',label:'名称',placeholder:'开发服务器'},
    {key:'username',label:'SSH 用户名',placeholder:'ubuntu'},
    {key:'lan_address',label:'内网地址（可选）',placeholder:'192.168.1.20'},
    {key:'lan_port',label:'内网端口（填写内网地址时必填）',placeholder:'22'},
    {key:'external_address',label:'外网地址（可选）',placeholder:'dev.example.com'},
    {key:'external_port',label:'外网端口（填写外网地址时必填）',placeholder:'22'},
    {key:'sync_id',label:'多端同步标识（可选）',placeholder:'同一主机在各设备使用相同标识'},
    {key:'password',label:'SSH 密码',type:'password',placeholder:browserClient
      ? (host?.credential_saved ? '已保存，可修改或留空保留' : '使用密钥时可留空')
      : (host?.credential_saved ? '已保存，可修改或留空保留' : '可留空，使用密钥或连接时输入')},
    {key:'save_password',label:'保存 SSH 密码',type:'checkbox',value:true,
      title:browserClient?'密码加密保存在当前同步账号下。取消勾选并保存会清除已保存的密码。':'密码加密保存在本机。取消勾选并保存会清除已保存的密码。'}
  ],{...host,password:host?.password||'',lan_address:lan.address,lan_port:lan.port||'',external_address:external.address,external_port:external.port||''},(v)=>{
    if (!v.name || !v.username) return '请填写名称和 SSH 用户名。';
    let endpoints;
    try { endpoints = hostEndpointFields(v); }
    catch (error) { return error.message; }
    const item = host ? getFormHost() : { id:makeId(), directories:[], selected_agent:0 };
    if (!item) return missingEditHost;
    const {password,save_password:savePassword,...profile}=v;
    const previousPassword=host?.password||'';
    item.legacy_address ??= item.address || '';
    Object.assign(item, profile, endpoints);
    if(!host) config.hosts.push(item);
    activeHost=item.id;
    let change=null;
    if (!savePassword && host) {
      change={host_id:item.id,password:''};
      item.password='';
      item.credential_saved=false;
    } else if (savePassword && password && (!host || password !== previousPassword)) {
      change={host_id:item.id,password};
      item.password=password;
      item.credential_saved=true;
    }
    sendConfig(change);
    if (change?.password) triggerImmediateReconnectForHost(item.id);
    render();
    return '';
  },host?()=>{
    const item = getFormHost();
    if (!item) return showError(missingEditHost);
    if (!confirm(`删除主机“${item.name}”及其工作区？`)) return;
    if (item.credential_id) post({action:'clear-host-password',credential_id:item.credential_id});
    post({action:'delete-host-profile',host_id:item.id});
    config.hosts = config.hosts.filter(host => host.id !== item.id);
    if (config.default_host_id === item.id) config.default_host_id = allHosts()[0]?.id || '';
    activeHost = allHosts()[0]?.id || '';
    sendConfig();
    render();
  }:null,host?.id);
  controls.save_password.addEventListener('change',()=>{
    controls.password.disabled=!controls.save_password.checked;
  });
}
function editLocalHost(host) {
  const name=prompt('本机名称',host.name||'本机');
  if(!name?.trim())return;
  host.name=name.trim();
  config.local_host=host;
  sendConfig();
  render();
}
function editAgent(index=-1) {
  const host=currentHost();
  const snapshot=agentsForHost(host); const old=index>=0?snapshot[index]:null;
  let selectedIcon = old?.icon || '✳';
  showForm(old?'编辑开发者':'添加开发者',[{key:'name',label:'名称',placeholder:'Codex'},{key:'command',label:'启动命令',placeholder:'codex'}],old,(v)=>{
    if(!v.name||!v.command) return '请填写名称和启动命令。';
    const target = getFormHost();
    if (host && !target) return missingEditHost;
    const list = mutableAgents(target);
    const targetIndex = old ? findEditedItemIndex(list, old, 'command') : list.length;
    if (targetIndex < 0) return '同步后找不到此开发者，请重新打开编辑。';
    list[targetIndex] = {...list[targetIndex], ...v, icon: selectedIcon};
    if (target) target.selected_agent = targetIndex;
    sendConfig();render();return '';
  },old?()=>{
    const target = getFormHost();
    if (host && !target) return showError(missingEditHost);
    const list = mutableAgents(target);
    const targetIndex = findEditedItemIndex(list, old, 'command');
    if (targetIndex < 0 || !confirm(`删除开发者“${list[targetIndex].name}”？`)) return;
    list.splice(targetIndex, 1);
    if (target) target.selected_agent = Math.max(0, targetIndex - 1);
    sendConfig();
    render();
  }:null,host?.id);
  const options = [['✳', '默认'], ...Object.entries(AGENT_ICONS).map(([key, name]) => [`brand:${key}`, name])];
  if (!options.some(([value]) => value === selectedIcon)) options.unshift([selectedIcon, '当前图标']);
  const picker = document.createElement('fieldset');
  picker.className = 'agent-icon-picker';
  const legend = document.createElement('legend');
  legend.textContent = '图标';
  picker.append(legend);
  for (const [value, name] of options) {
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'button agent-icon-option';
    button.setAttribute('aria-pressed', String(selectedIcon === value));
    const icon = agentIcon(value);
    if (icon) button.append(icon);
    button.append(name);
    button.addEventListener('click', () => {
      picker.querySelector('[aria-pressed="true"]')?.setAttribute('aria-pressed', 'false');
      selectedIcon = value;
      button.setAttribute('aria-pressed', 'true');
    });
    picker.append(button);
  }
  $('form-fields').append(picker);
}
function editWorkspace(index=-1) {
  const host=currentHost(); if(!host)return;
  const old=index>=0?host.directories[index]:null;
  const controls=showForm(old?'编辑工作区':'添加工作区',[{key:'name',label:'名称',placeholder:'项目名称'},{key:'path',label:host.is_local?'本机绝对路径':'远端绝对路径',placeholder:host.is_local?'C:\\Users\\user\\project':'/home/user/project'}],old,(v)=>{
    const validPath=host.is_local?/^[a-z]:[\\/]/i.test(v.path):v.path.startsWith('/');
    if(!v.name||!validPath) return host.is_local?'请填写有效的 Windows 绝对路径。':'请填写名称和以 / 开头的远端绝对路径。';
    const target = getFormHost();
    if (!target) return missingEditHost;
    const targetIndex = old ? findEditedItemIndex(target.directories, old, 'path') : target.directories.length;
    if (targetIndex < 0) return '同步后找不到此工作区，请重新打开编辑。';
    target.directories[targetIndex] = {...target.directories[targetIndex], ...v};
    sendConfig();render();return '';
  },old?()=>{
    const target = getFormHost();
    if (!target) return showError(missingEditHost);
    deleteWorkspace(findEditedItemIndex(target.directories, old, 'path'), target);
  }:null,host.id);
  $('form-browse').hidden=Boolean(host.is_local);
  if(!host.is_local)$('form-browse').onclick=()=>{
    const target = getFormHost();
    if (target) openDirectoryBrowser(target, controls.path);
    else showError(missingEditHost);
  };
}
function deleteWorkspace(index,host=currentHost()){const item=host?.directories[index];if(!item||!confirm(`删除工作区“${item.name}”？`))return;host.directories.splice(index,1);sendConfig();render();}
function markWorkspaceOrderChanged(host){if(!host)return;config.dirty_workspace_orders ||= [];if(!config.dirty_workspace_orders.includes(host.id))config.dirty_workspace_orders.push(host.id);}
function reorderWorkspace(fromIndex,toIndex){const host=currentHost(),items=host?.directories;if(!items||fromIndex<0||fromIndex>=items.length||toIndex<0||toIndex>=items.length||fromIndex===toIndex)return;const[item]=items.splice(fromIndex,1);items.splice(toIndex,0,item);markWorkspaceOrderChanged(host);sendConfig();render();}
function moveWorkspace(index,offset){const host=currentHost(),items=host?.directories;if(!items||index<0||index>=items.length)return;const target=Math.max(0,Math.min(items.length-1,index+offset));reorderWorkspace(index,target);}
function moveWorkspaceToEdge(index,toTop){const host=currentHost(),items=host?.directories;if(!items||index<0||index>=items.length)return;reorderWorkspace(index,toTop?0:items.length-1);}
function moveAgentAt(index,offset){const host=currentHost(),items=mutableAgents(host),target=index+offset;if(index<0||target<0||target>=items.length)return;[items[index],items[target]]=[items[target],items[index]];if(host)host.selected_agent=target;sendConfig();render();}

function createTerminalSession({ id, remoteId = id, title, titleSource = 'default', host, workspace, agent, restoreOnly = false, activate = true }) {
  const normalizedId = normalizeSessionId(id);
  const term = new Terminal({cursorBlink:true,fontFamily:'Cascadia Code,Consolas,monospace',fontSize:terminalFontSize(),scrollback:5000,convertEol:false,allowProposedApi:true,theme:terminalTheme()});
  const fit = new FitAddon();
  term.loadAddon(fit);
  const session = {
    id: normalizedId,
    remoteId: normalizeSessionId(remoteId) || normalizedId,
    title,
    term,
    fit,
    host: { ...host },
    workspace: { ...workspace },
    agent: { ...agent },
    titleSource,
    restoreOnly: Boolean(restoreOnly),
    startedAt: Date.now(),
    lastOutputAt: 0,
    connected: false,
    connecting: false,
    canResume: false,
    attempt: 0,
    retryCount: 0,
    retryTimer: null,
    tmuxPrompted: false,
    tmuxInstalling: false,
    outputProbe: '',
    selectedText: '',
    browserSelectionChange: null,
    selectionPointerAttached: false,
    focusEventsAttached: false,
    opened: false,
    terminalFocused: false,
  };
  session.autoState = createAutoConfirmState();
  const paneId = remoteMonitorPaneName(session.remoteId || normalizedId);
  session.remoteAutoConfirm = createRemoteAutoConfirmState({ sessionId: paneId, hostId: session.host.id });
  session.remoteOwner = makeId();
  session.remoteInputQueue = createRemoteInputQueue({
    acquire: () => requestRemoteAutoConfirm(session, 'input-lease', { lease_action: 'acquire', owner: session.remoteOwner, ttl_seconds: 8 }),
    renew: () => requestRemoteAutoConfirm(session, 'input-lease', { lease_action: 'renew', owner: session.remoteOwner, ttl_seconds: 8 }),
    release: () => requestRemoteAutoConfirm(session, 'input-lease', { lease_action: 'release', owner: session.remoteOwner }),
    send: data => post({ action: 'input', id: normalizedId, data }),
    onError: error => remoteInputError(session, error),
  });
  term.onSelectionChange(() => {
    session.selectedText = rememberTerminalSelection(session.selectedText, term.getSelection());
  });
  session.browserSelectionChange = () => {
    const selectedText = browserTerminalSelection(session);
    if (selectedText) session.selectedText = rememberTerminalSelection(session.selectedText, selectedText);
  };
  document.addEventListener('selectionchange', session.browserSelectionChange);
  session.term.onTitleChange((terminalTitle) => {
    const marker = 'RDT_TITLE:';
    if (!String(terminalTitle || '').startsWith(marker)) return;
    try {
      const raw = atob(String(terminalTitle).slice(marker.length));
      const title = new TextDecoder().decode(Uint8Array.from(raw, char => char.charCodeAt(0)));
      applyAgentSessionTitle(session, title);
    } catch {}
    session.term.write('\x1b]0;\x07');
  });
  term.attachCustomKeyEventHandler((event) => {
    if (event.type !== 'keydown') return true;
    const ctrl = event.ctrlKey && !event.altKey && !event.metaKey;
    const key = event.key.toLowerCase();
    const isC = key === 'c' || event.code === 'KeyC';
    const isV = key === 'v' || event.code === 'KeyV';
    if (ctrl && event.shiftKey && isC) {
      event.preventDefault();
      event.stopPropagation();
      copyTerminalSelection(session);
      return false;
    }
    if (ctrl && event.shiftKey && isV) {
      event.preventDefault();
      event.stopPropagation();
      void pasteClipboardToTerminal(session);
      return false;
    }
    if (ctrl && !event.shiftKey && isV && session.agent?.command === 'agy') {
      event.preventDefault();
      event.stopPropagation();
      void pasteClipboardToTerminal(session);
      return false;
    }
    return true;
  });
  term.onData((data) => { resetAutoConfirm(session.autoState); sendTerminalInput(session, data); });
  term.onResize(({ cols, rows }) => post({ action: 'resize', id: normalizedId, cols, rows }));
  session.autoTimer = setInterval(() => watchAutoEnter(session), 250);
  sessions.set(normalizedId, session);
  if (activate || !activeSession || !sessions.has(activeSession)) activeSession = normalizedId;
  return session;
}

function openSession(workspaceIndex) {
  const host=currentHost(), agent=currentAgent(), workspace=host?.directories?.[workspaceIndex];
  if(!host||!agent||!workspace){showError('请先配置主机、开发者和工作区。');return '';}
  if (browserClient) {
    const existing = findExistingSession(sessions.values(), {hostId: host.id, directoryPath: workspace.path, agentCommand: agent.command});
    if (existing) {
      restoreSession(existing.id);
      return existing.id;
    }
  }
  if(sessions.size>=MAX_SESSIONS){showError(`最多同时打开 ${MAX_SESSIONS} 个终端。`);return '';}
  return startSession(host, workspace, agent, true);
}

function startSession(host, workspace, agent, activate) {
  const id=makeId(), title=formatSessionTitle({workspace,agent});
  const session=createTerminalSession({id,title,host,workspace,agent,restoreOnly:false,activate});
  recordOperationLog({ sessionId: id, sessionName: title, host, workspace, agent, action: 'open' });
  renderSessions({ focus: activate });
  if(host.is_local)sendConfig();
  if(!host.is_local)post({action:'session-sync',method:'PUT',host:session.host,id,item:buildSessionSyncItem(session)});
  connectSession(session);
  return id;
}

function openSyncedSession(host, item) {
  if (!host || !isValidSessionId(item?.id) || sessions.size >= MAX_SESSIONS) return null;
  const id = normalizeSessionId(item.id);
  const existing = findExistingSyncedSession(sessions.values(), { id, hostId: host.id });
  if (existing) return null;
  if (browserClient && findExistingSession(sessions.values(), {
    hostId: host.id,
    directoryPath: item.directory_path,
    agentCommand: item.agent_command,
  })) return null;
  const workspace = (host.directories || []).find((dir) => dir.path === item.directory_path) || {
    name: item.directory_name || item.directory_path,
    path: item.directory_path,
  };
  const hostAgents = agentsForHost(host);
  const agent =
    hostAgents.find((preset) => preset.command === item.agent_command && preset.name === item.agent_name) ||
    hostAgents.find((preset) => preset.command === item.agent_command) ||
    { name: item.agent_name || item.agent_command, command: item.agent_command };
  const title = formatSessionTitle({workspace,agent,title:item.display_name});
  const session = createTerminalSession({
    id,
    remoteId: id,
    title,
    titleSource: ['default', 'agent', 'manual'].includes(item.title_source) ? item.title_source : 'default',
    host,
    workspace,
    agent,
    restoreOnly: true,
    activate: !activeSession || !sessions.has(activeSession),
  });
  return session;
}

function restoreLocalSessions() {
  const host = config.local_host;
  if (!host?.is_local || sessions.size >= MAX_SESSIONS) return;
  let changed = false;
  for (const item of config.local_sessions) {
    const id = normalizeSessionId(item?.id);
    if (!isValidSessionId(id) || sessions.has(id) || sessions.size >= MAX_SESSIONS) continue;
    if (!item.directory_path || !item.agent_command) continue;
    const workspace = (host.directories || []).find(entry => entry.path === item.directory_path) || {
      name: item.directory_name || item.directory_path,
      path: item.directory_path,
    };
    const agent = agentsForHost(host).find(entry => entry.command === item.agent_command) || {
      name: item.agent_name || item.agent_command,
      command: item.agent_command,
    };
    createTerminalSession({
      id,
      title: item.display_name || formatSessionTitle({workspace, agent}),
      titleSource: ['default', 'agent', 'manual'].includes(item.title_source) ? item.title_source : 'default',
      host,
      workspace,
      agent,
      restoreOnly: false,
      activate: !activeSession || !sessions.has(activeSession),
    });
    changed = true;
  }
  if (changed) {
    renderSessions();
    for (const session of sessions.values()) {
      if (session.host?.is_local && !session.connected && !session.connecting) connectSession(session);
    }
  }
}

function updateConnectionControls(session) {
  const reconnect = session.card?.querySelector('.reconnect-session');
  if (reconnect) {
    reconnect.hidden = session.connected;
    reconnect.disabled = session.connecting;
    reconnect.textContent = session.connecting ? '连接中…' : '重新连接';
  }
  setBusy([...sessions.values()].some((item) => item.connecting));
}

function connectSession(session, automatic = false) {
  if (sessions.get(session.id) !== session || session.connected || session.connecting) return false;
  clearTimeout(session.retryTimer);
  session.retryTimer = null;
  if (!automatic) { session.retryCount = 0; session.tmuxPrompted = false; session.outputProbe = ''; }
  session.connecting = true;
  session.attempt += 1;
  resetAutoConfirm(session.autoState);
  updateConnectionControls(session);
  const restoring = session.restoreOnly || session.canResume;
  session.term.writeln(`\r\n\x1b[90m${session.host.is_local ? '正在启动本机 PowerShell…' : restoring ? '正在重新连接 SSH…' : '正在连接 SSH…'}\x1b[0m`);
  post({
    action:'connect',
    id:session.id,
    attempt:session.attempt,
    host:session.host,
    workspace:session.workspace,
    agent:session.agent,
    cols:session.term.cols,
    rows:session.term.rows,
    restore_only:restoring,
    force_reprobe: session.attempt > 1,
  });
  return true;
}

function onConnectionClosed(session, { code, remote_session_missing }) {
  if (session.tmuxInstalling) {
    session.tmuxInstalling = false;
    session.term.writeln('\r\n\x1b[90m[tmux 安装完成，正在启动终端会话…]\x1b[0m');
    connectSession(session, true);
    return;
  }
  session.connecting = false;
  session.connected = false;
  resetAutoConfirm(session.autoState);
  updateConnectionControls(session);
  if (remote_session_missing) {
    session.term.writeln('\r\n\x1b[90m[远端 tmux 会话已不存在。如需新建会话，请关闭此终端后重新打开工作区。]\x1b[0m');
    return;
  }
  const exitCode = (Number(code) >>> 0).toString(16).toUpperCase().padStart(8, '0');
  session.term.writeln(`\r\n\x1b[90m[${session.host.is_local?'本机 PowerShell 已退出':'SSH 已断开'}，退出码 0x${exitCode}。点击终端上的「重新连接」可重试。]\x1b[0m`);
  const retryDelays = [2000, 5000, 10000];
  if (code !== 255 || !session.canResume || session.retryCount >= retryDelays.length) return;
  const delay = retryDelays[session.retryCount++];
  session.term.writeln(`\x1b[90m[${delay / 1000} 秒后自动尝试恢复远端会话]\x1b[0m`);
  session.retryTimer = setTimeout(() => connectSession(session, true), delay);
}

function triggerImmediateReconnectForWaitingSessions() {
  for (const session of sessions.values()) {
    if (session.retryTimer !== null) connectSession(session, true);
  }
}

function triggerImmediateReconnectForHost(hostId) {
  if (!hostId) return;
  for (const session of sessions.values()) {
    if (session.host?.id === hostId && !session.host?.is_local && !session.connected && !session.connecting) {
      connectSession(session, false);
    }
  }
}

function closeSession(id, { syncDeletion = true, terminateRemote = true, skipRender = false } = {}) {
  const session=sessions.get(id);if(!session)return;
  if (syncDeletion && !session.host?.is_local) {
    post({action:'session-sync',method:'DELETE',host:session.host,id:session.remoteId||session.id});
  }
  post({action:'close',id,terminate_remote:Boolean(terminateRemote)});
  clearTimeout(session.retryTimer);
  clearInterval(session.autoTimer);
  clearInterval(session.remoteEventsTimer);
  void session.remoteInputQueue?.close();
  if (session.browserSelectionChange) document.removeEventListener('selectionchange', session.browserSelectionChange);
  session.shiftSelection?.dispose();
  session.term.dispose();
  sessions.delete(id);
  if(session.host?.is_local)sendConfig();
  if(activeSession===id)activeSession=sessions.keys().next().value||'';
  setBusy([...sessions.values()].some(s=>s.connecting));
  if (!skipRender) renderSessions({ focus: !document.querySelector('dialog[open]') });
}

function syncSessionHostAndIconVisuals() {
  const hostsById = new Map(allHosts().map((host) => [host.id, host]));
  let updatedIcons = false;
  for (const session of sessions.values()) {
    const latestHost = hostsById.get(session.host?.id);
    if (latestHost) session.host = { ...latestHost };
    const titleEl = session.card?.querySelector('.terminal-card-title');
    if (titleEl) {
      const nameEl = titleEl.querySelector('.terminal-card-name');
      const nextIcon = sessionAgentIcon(session);
      titleEl.replaceChildren();
      if (nextIcon) titleEl.append(nextIcon);
      if (nameEl) titleEl.append(nameEl);
      updatedIcons = true;
    }
  }
  if (updatedIcons) renderInstances();
}

function reconcileSyncedSessions(syncedHosts, remappedHosts = {}) {
  if (config.offline_mode) return;
  const current = [...sessions.values()].filter(session=>!session.host?.is_local).map((session) => ({
    id: session.id,
    remoteId: session.remoteId || session.id,
    host: session.host,
    workspace: session.workspace,
    agent: session.agent,
    title: session.title,
    titleSource: session.titleSource,
    startedAt: session.startedAt || 0,
  }));
  const { hostUpdates, renames, toClose, toOpen } = planSyncedSessionChanges({
    currentSessions: current,
    hosts: config.hosts,
    syncedHosts,
    remappedHosts,
    dedupeByWorkspace: browserClient,
    now: Date.now(),
    maxSessions: Math.max(0, MAX_SESSIONS - [...sessions.values()].filter((session) => session.host?.is_local).length),
  });
  for (const update of hostUpdates) {
    const session = sessions.get(update.sessionId);
    if (session) session.host = update.host;
  }
  let titleChanged = false;
  for (const rename of renames) {
    const session = sessions.get(rename.sessionId);
    if (!session) continue;
    session.remoteId = rename.remoteId;
    session.titleSource = rename.titleSource || session.titleSource || 'default';
    if (rename.title && rename.title !== session.title) {
      session.title = rename.title;
      const nameEl = session.card?.querySelector('.terminal-card-name');
      if (nameEl) nameEl.textContent = session.title;
      titleChanged = true;
    }
  }
  const hadActive = Boolean(activeSession && sessions.has(activeSession) && !toClose.includes(activeSession));
  for (const id of toClose) {
    closeSession(id, { syncDeletion: false, terminateRemote: false, skipRender: true });
  }
  const opened = [];
  for (const { host, item } of toOpen) {
    const session = openSyncedSession(host, item);
    if (session) opened.push(session);
  }
  if (toClose.length || opened.length) {
    renderSessions({ focus: !hadActive && !document.querySelector('dialog[open]') });
    for (const session of opened) {
      connectSession(session);
    }
  } else if (titleChanged) {
    renderInstances();
    renderMinimized();
  }
}
function handleNativeMessage(event) {
  const msg=event.data;
  if (msg.type === 'jarvis-result') { jarvis?.receive(msg); return; }
  if(msg.type==='config'){normalizeConfig(msg.config,msg.remapped_hosts);restoreLocalSessions();reconcileSyncedSessions(config.shared_sessions||{});return;}
  if(msg.type==='operation-logs'){config.operation_logs=Array.isArray(msg.logs)?msg.logs:[];if($('operation-logs-dialog')?.open)renderOperationLogs();return;}
  if(msg.type==='sync-sessions'){reconcileSyncedSessions(msg.hosts||{},msg.remapped_hosts||{});return;}
  if (msg.type === 'sync-auth-result') {
    if (msg.auth) {
      syncAuthPending = false;
      renderSyncAccount();
      showSyncAuthStatus(msg.message);
      if (!msg.success && !$('settings-dialog').open) showError(msg.message);
    } else if (msg.manual && !msg.success) showError(msg.message);
    else if (msg.success && msg.manual) $('connection-status').title = msg.message;
    else if (!msg.success) $('connection-status').title = `同步失败：${msg.message}`;
    return;
  }
  if(msg.type==='admin-users'){renderAdminUsers(msg.users||[]);return;}
  if(msg.type==='browse-result'){renderBrowse(msg);return;}
  if(msg.type==='remote-files-result'){renderRemoteFiles(msg);return;}
  if(msg.type==='remote-file-download-result'){finishRemoteDownload(msg);return;}
  if(msg.type==='clipboard-read-result'){const pending=pendingClipboardReads.get(msg.request_id);if(pending){pendingClipboardReads.delete(msg.request_id);clearTimeout(pending.timeout);pending.resolve(msg);}return;}
  if(msg.type==='host-metrics'){metricsByHost.set(msg.host_id,{memory:Number(msg.memory),cpu:Number(msg.cpu)});renderHosts();return;}
  if(msg.type==='host-endpoint'){const host=config.hosts.find(item=>item.id===msg.host_id);if(host&&sshEndpointSignature(host)===msg.signature){sshEndpoints.set(msg.host_id,{signature:msg.signature,address:msg.address,port:Number(msg.port)||22});renderHosts();}return;}
  if(msg.type==='agent-quota'){
    const hostId=msg.host_id||activeHost;
    quotaByAgent.set(quotaKey(hostId,msg.command),{windows:msg.windows||[],modelUsage:msg.model_usage,error:msg.error||''});
    if(hostId===activeHost)renderAgents();
    for(const session of sessions.values()){
      if(session.host.id===hostId && session.agent.command===msg.command)renderSessionQuota(session);
    }
    return;
  }
  if(msg.type==='admin-result'){if(!msg.success)showError(msg.message);else post({action:'admin-users'});return;}
  if(msg.type==='mcp-info'){showError(msg.message);return;}
  if(msg.type==='mcp-tool'){void executeMcpRequest(msg);return;}
  if(msg.type==='mcp-image-result'||msg.type==='mcp-public-key'){const pending=pendingMcp.get(msg.request_id);if(pending){pendingMcp.delete(msg.request_id);msg.error?pending.reject(new Error(msg.error)):pending.resolve(msg.result);}return;}
  if(msg.type==='clipboard-image'){
    if(msg.id!==imageTargetSession?.id)return;
    clipboardReadPending=false;
    setImageDialogControlsDisabled(false);
    if(!msg.success){clearSelectedImage();setImageStatus(msg.message||'剪贴板中没有可用图片。',true);return;}
    const raw=atob(msg.data),bytes=Uint8Array.from(raw,char=>char.charCodeAt(0));
    void selectImageFile(new File([bytes],'clipboard.png',{type:'image/png'}),'剪贴板图片');
    return;
  }
  if (msg.type === 'clipboard-write-result') {
    const pending = pendingTerminalCopies.get(msg.request_id);
    if (!pending) return;
    pendingTerminalCopies.delete(msg.request_id);
    clearTimeout(pending.timeout);
    if (msg.success && pending.session.selectedText === pending.text) pending.session.selectedText = '';
    showTerminalCopyFeedback(pending.session, Boolean(msg.success), msg.success ? '已复制到系统剪贴板。' : `复制失败：${msg.message || '系统剪贴板不可用。'}`, msg.request_id);
    return;
  }
  if((msg.type==='image-uploaded'||msg.type==='file-uploaded')&&msg.id===imageTargetSession?.id){
    const session=imageTargetSession;
    imageUploadBusy=false;
    imageDialog.close();
    session?.term.focus();
    return;
  }
  if(msg.type==='error'&&imageUploadBusy&&msg.id===imageTargetSession?.id){
    imageUploadBusy=false;
    setImageDialogControlsDisabled(false);
    setImageStatus(`上传失败：${msg.message}`,true);
    $('image-send').disabled=!selectedImage&&!selectedFile;
    return;
  }
  if (msg.type === 'network-resume') {
    triggerImmediateReconnectForWaitingSessions();
    return;
  }
  const session=sessions.get(msg.id);
  if (msg.type === 'remote-auto-confirm-result') {
    const pending = pendingRemoteAutoConfirm.get(msg.request_id);
    if (!pending) return;
    pendingRemoteAutoConfirm.delete(msg.request_id);
    clearTimeout(pending.timeout);
    if (msg.error) pending.reject(new Error(msg.error));
    else pending.resolve(msg.result || {});
    return;
  }
  if (msg.attempt !== undefined && msg.attempt !== session?.attempt) return;
  if(msg.type==='output'&&session){session.lastOutputAt=performance.now();session.card?.querySelector('.terminal-head')?.classList.add('running');const raw=atob(msg.data);const bytes=Uint8Array.from(raw,c=>c.charCodeAt(0));const text=new TextDecoder().decode(bytes);session.outputProbe=(session.outputProbe+text).slice(-512);session.term.write(bytes,()=>watchAutoEnter(session));if(session.outputProbe.includes('RDT_TMUX_INSTALL_FAILED')){session.outputProbe=session.outputProbe.replace('RDT_TMUX_INSTALL_FAILED','').replace('RDT_TMUX_MISSING','');session.tmuxInstalling=false;session.tmuxPrompted=false;session.term.writeln('\r\n\x1b[31m[tmux 安装失败，请检查权限、网络和包管理器输出。]\x1b[0m');}if(!session.host.is_local&&!session.tmuxPrompted&&session.outputProbe.includes('RDT_TMUX_MISSING')){session.tmuxPrompted=true;if(confirm(`远程主机「${session.host.name||session.host.username}」未安装 tmux。现在通过 SSH Bash 和系统包管理器安装吗？安装需要 sudo 权限及网络连接。`)){const script='set -e; if command -v apt-get >/dev/null 2>&1; then if [ "$(id -u)" -eq 0 ]; then apt-get update && apt-get install -y tmux; else sudo apt-get update && sudo apt-get install -y tmux; fi; elif command -v pacman >/dev/null 2>&1; then if [ "$(id -u)" -eq 0 ]; then pacman -Sy --noconfirm tmux; else sudo pacman -Sy --noconfirm tmux; fi; elif command -v dnf >/dev/null 2>&1; then if [ "$(id -u)" -eq 0 ]; then dnf install -y tmux; else sudo dnf install -y tmux; fi; elif command -v yum >/dev/null 2>&1; then if [ "$(id -u)" -eq 0 ]; then yum install -y tmux; else sudo yum install -y tmux; fi; elif command -v apk >/dev/null 2>&1; then if [ "$(id -u)" -eq 0 ]; then apk add tmux; else sudo apk add tmux; fi; elif command -v zypper >/dev/null 2>&1; then if [ "$(id -u)" -eq 0 ]; then zypper --non-interactive install tmux; else sudo zypper --non-interactive install tmux; fi; else echo "未找到受支持的包管理器" >&2; exit 1; fi; command -v tmux';const quoted="'"+script.replaceAll("'","'\"'\"'")+"'";session.tmuxInstalling=true;post({action:'input',id:session.id,data:`bash -lc ${quoted}; install_status=$?; if [ "$install_status" -eq 0 ]; then printf '\\nRDT_TMUX_INSTALLED\\n'; exit; else printf '\\nRDT_TMUX_INSTALL_FAILED\\n'; fi\n`});session.term.writeln('\r\n\x1b[90m[正在安装 tmux…]\x1b[0m');}else{session.term.writeln('\r\n\x1b[90m[已取消 tmux 安装；可在此主机安装后重新连接。]\x1b[0m');}}}
  else if(msg.type==='endpoint-selected'&&session){const address=String(msg.address||'').replace(/[\x00-\x1f\x7f]/g,'');session.term.writeln(`\r\n\x1b[90m连接目标 ${address}:${Number(msg.port)||22} …\x1b[0m`);}
  else if(msg.type==='connected'&&session){session.connecting=false;session.connected=true;session.canResume=Boolean(msg.can_resume);session.retryCount=0;updateConnectionControls(session);if(!session.host?.is_local)void syncRemoteAutoConfirm(session);}
  else if(msg.type==='closed'&&session){onConnectionClosed(session,msg);}
  else if(msg.type==='error'&&session){session.connecting=false;session.connected=false;updateConnectionControls(session);session.term.writeln(`\r\n\x1b[31m${msg.message}\x1b[0m`);}
  else if(msg.type==='saved'){ $('connection-status').title='配置已保存'; }
  else if(msg.type==='notice')showError(msg.message);
}

function renderAdminUsers(users){const root=$('admin-users-list');root.replaceChildren();for(const user of users){const row=document.createElement('div');row.className='settings-row';const label=document.createElement('span');label.textContent=`${user.username} · ${user.is_admin?'管理员':'普通用户'}`;const actions=document.createElement('span');const edit=document.createElement('button');edit.className='button';edit.type='button';edit.textContent='编辑';edit.addEventListener('click',()=>adminUserForm(user));const del=document.createElement('button');del.className='button';del.type='button';del.textContent='删除';del.addEventListener('click',()=>{if(confirm(`删除账号 ${user.username} 及其同步资料？`))post({action:'admin-user-delete',user_id:user.id});});actions.append(edit,del);row.append(label,actions);root.append(row);}$('admin-users-dialog').showModal();}
function adminUserForm(user=null){showForm(user?'编辑同步账号':'添加同步账号',[{key:'username',label:'用户名'},{key:'password',label:'密码（编辑时留空以保留）',type:'password'},{key:'is_admin',label:'管理员',type:'checkbox'}],user,(v)=>{if(!/^[a-z0-9_.-]{3,64}$/i.test(v.username))return '用户名需为 3–64 位字母、数字、点、下划线或连字符。';if(!user&&v.password.length<6)return '密码至少 6 个字符。';post({action:'admin-user-save',user_id:user?.id,username:v.username,password:v.password,is_admin:v.is_admin});return '';});}
function openDirectoryBrowser(host, target) {
  directoryBrowser = {host, target, current:null, requested:null, requestId:null};
  browseDialog.showModal();
  requestBrowse(target.value);
}

function updateBrowseControls() {
  const current = directoryBrowser?.current;
  $('browse-up').disabled = !current || current === '/';
  $('browse-select').disabled = !current || $('browse-path').value !== current;
}

function setDownloadStatus(text, error=false) {
  const node=$('download-status'); node.textContent=text; node.classList.toggle('form-error',error);
}
function requestRemoteFiles(path, query='') {
  if(!downloadBrowser || !downloadDialog.open)return;
  const requestId=makeId(); Object.assign(downloadBrowser,{requestId,requested:path||'~',query,selected:null});
  $('download-path').value=path||'~'; $('download-list').replaceChildren(); $('download-selected').disabled=true;
  setDownloadStatus(query?'正在递归搜索…':'正在读取当前主机目录…');
  post({action:query?'search-files':'browse-files',request_id:requestId,host:downloadBrowser.host,path:path||'~',query});
}
function openRemoteDownload() {
  const host=currentHost(); if(!host){showError('请先选择主机。');return;}
  downloadBrowser={host:{...host},requestId:null,current:null,selected:null,query:''};
  $('download-title').textContent='下载文件'; $('download-host').textContent=`当前主机：${host.name||host.username||host.address||'主机'}`;
  $('download-search').value=''; downloadDialog.showModal(); requestRemoteFiles('~');
}
function renderRemoteFiles(msg) {
  if(!downloadDialog.open || downloadBrowser?.requestId!==msg.request_id)return;
  downloadBrowser.requestId=null;
  if(msg.error){setDownloadStatus(msg.error,true);return;}
  downloadBrowser.current=msg.current||downloadBrowser.requested;
  if(!downloadBrowser.query)$('download-path').value=downloadBrowser.current;
  const entries=downloadBrowser.query?(msg.files||[]).map(item=>({...item,kind:'file'})):[...(msg.directories||[]).map(item=>({...item,kind:'directory'})),...(msg.files||[]).map(item=>({...item,kind:'file'}))];
  const list=$('download-list'); list.replaceChildren();
  setDownloadStatus(downloadBrowser.query?`${entries.length} 个匹配文件${entries.length>=1000?'（最多显示 1000 个）':''}`:`${msg.directories?.length||0} 个目录，${msg.files?.length||0} 个文件`);
  for(const entry of entries){const button=document.createElement('button');button.type='button';button.className='button download-entry';button.dataset.kind=entry.kind;button.dataset.path=entry.path;
    const name=document.createElement('span');name.textContent=`${entry.kind==='directory'?'📁':'📄'}  ${entry.name}`;button.append(name);
    if(entry.kind==='file'){const path=document.createElement('span');path.className='download-entry-path';path.textContent=typeof entry.size==='number'?`${entry.path} · ${formatFileSize(entry.size)}`:entry.path;button.append(path);}
    button.addEventListener('click',()=>{if(entry.kind==='directory'&&!downloadBrowser.query){$('download-search').value='';requestRemoteFiles(entry.path);return;}
      list.querySelectorAll('.selected').forEach(node=>node.classList.remove('selected'));button.classList.add('selected');downloadBrowser.selected=entry; $('download-selected').disabled=false;});
    if(entry.kind==='file'){button.addEventListener('dblclick',()=>{list.querySelectorAll('.selected').forEach(node=>node.classList.remove('selected'));button.classList.add('selected');downloadBrowser.selected=entry;$('download-selected').disabled=false;$('download-selected').click();});}
    list.append(button);}
}
function finishRemoteDownload(msg) {
  if(!downloadBrowser || msg.request_id!==downloadBrowser.downloadRequestId)return;
  downloadBrowser.downloadRequestId=null;
  if(msg.error){setDownloadStatus(msg.error,true);$('download-selected').disabled=false;return;}
  if(msg.data){const raw=atob(msg.data),bytes=Uint8Array.from(raw,c=>c.charCodeAt(0));const url=URL.createObjectURL(new Blob([bytes],{type:'application/octet-stream'}));const link=document.createElement('a');link.href=url;link.download=msg.file_name||'download';link.click();setTimeout(()=>URL.revokeObjectURL(url),60000);setDownloadStatus(`已下载 ${msg.file_name||''}`);$('download-selected').disabled=false;return;}
  setDownloadStatus('已保存文件'); downloadDialog.close();
  if(msg.file_name){showError(`已下载 ${msg.file_name}${typeof msg.size==='number'?'（'+formatFileSize(msg.size)+'）':''}`);}
}
function initializeRemoteDownload() {
  $('download-file')?.addEventListener('click',openRemoteDownload);
  $('toolbar-download-file')?.addEventListener('click',openRemoteDownload);
  $('download-up').addEventListener('click',()=>{const current=downloadBrowser?.current;if(!current)return;const clean=current.replace(/[\\/]$/,'');const up=clean.replace(/[\\/][^\\/]*$/,'')|| (current.includes('\\')?current.slice(0,3):'/');$('download-search').value='';requestRemoteFiles(up);});
  $('download-home').addEventListener('click',()=>{$('download-search').value='';requestRemoteFiles('~');});
  $('download-go').addEventListener('click',()=>requestRemoteFiles($('download-path').value.trim()||'~'));
  $('download-path').addEventListener('keydown',event=>{if(event.key==='Enter'){event.preventDefault();requestRemoteFiles($('download-path').value.trim()||'~');}});
  let timer; $('download-search').addEventListener('input',()=>{clearTimeout(timer);timer=setTimeout(()=>{const query=$('download-search').value.trim();requestRemoteFiles(downloadBrowser?.current||'~',query);},300);});
  $('download-selected').addEventListener('click',()=>{const entry=downloadBrowser?.selected;if(!entry)return;const requestId=makeId();downloadBrowser.downloadRequestId=requestId;$('download-selected').disabled=true;setDownloadStatus('正在下载…');post({action:'download-remote-file',request_id:requestId,host:downloadBrowser.host,path:entry.path});});
}
initializeRemoteDownload();

function setBrowseStatus(text, error = false) {
  const status = $('browse-status');
  status.textContent = text;
  status.classList.toggle('form-error', error);
}

function requestBrowse(path) {
  if (!directoryBrowser || !browseDialog.open) return;
  const requestId = makeId();
  const requested = path || '~';
  Object.assign(directoryBrowser,{requestId, requested, current:null});
  $('browse-path').value = requested;
  $('browse-list').replaceChildren();
  setBrowseStatus('正在读取远端目录…');
  updateBrowseControls();
  post({action:'browse-directories',request_id:requestId,host:directoryBrowser.host,path:requested});
}

function renderBrowse(msg) {
  const pending = pendingMcp.get(msg.request_id);
  if (pending) {
    pendingMcp.delete(msg.request_id);
    if (msg.error) pending.reject(new Error(msg.error));
    else pending.resolve({path:msg.current,directories:msg.directories||[]});
    return;
  }
  if (!browseDialog.open || directoryBrowser?.requestId !== msg.request_id) return;
  directoryBrowser.requestId = null;
  if (msg.error) {
    setBrowseStatus(msg.error,true);
    return;
  }
  directoryBrowser.current = msg.current;
  if ($('browse-path').value === directoryBrowser.requested) $('browse-path').value = msg.current;
  updateBrowseControls();
  const entries = msg.directories || [];
  setBrowseStatus(entries.length ? `${entries.length} 个子目录` : '当前目录没有子目录');
  const list = $('browse-list');
  for (const entry of entries) {
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'button';
    button.textContent = `📁 ${entry.name}`;
    button.title = entry.path;
    button.addEventListener('click',()=>requestBrowse(entry.path));
    list.append(button);
  }
}

async function executeMcpRequest(message){try{const result=await executeMcpTool(message.name,message.arguments||{});post({action:'mcp-result',id:message.id,result});}catch(error){post({action:'mcp-result',id:message.id,error:String(error?.message||error)});}}
function argText(a,key,fallback=''){return a[key]===undefined||a[key]===null?fallback:String(a[key]);}
function resolveMcpHost(a){const list=allHosts();let index=-1;if(a.host_id)index=list.findIndex(h=>h.id===a.host_id);else if(a.host_index!==undefined)index=Number(a.host_index);else if(a.host_name)index=list.findIndex(h=>h.name===a.host_name);else index=list.findIndex(h=>h.id===activeHost);if(index<0||index>=list.length)throw new Error('未找到指定主机');return [index,list[index]];}
function resolveMcpAgent(host,a){const list=agentsForHost(host);let index=a.agent_index!==undefined?Number(a.agent_index):a.agent_name?list.findIndex(x=>x.name===a.agent_name):Math.max(0,Number(host.selected_agent)||0);if(index<0||index>=list.length)throw new Error('未找到指定 Agent');return [index,list[index]];}
function resolveMcpWorkspace(host,a){const list=host.directories||[];let index=a.workspace_index!==undefined?Number(a.workspace_index):a.workspace_path?list.findIndex(x=>x.path===a.workspace_path):a.workspace_name?list.findIndex(x=>x.name===a.workspace_name):0;if(index<0||index>=list.length)throw new Error('未找到指定工作区');return [index,list[index]];}
function isWorkspacePathValid(host,value){return host.is_local?/^[a-z]:[\\/]/i.test(value):value.startsWith('/');}
function computeSessionAnnotations() {
  const annotations = new Map();
  const byHost = new Map();
  for (const session of sessions.values()) {
    const hostId = session.host?.id || '';
    const list = byHost.get(hostId) ?? [];
    list.push(session);
    byHost.set(hostId, list);
  }
  for (const hostSessions of byHost.values()) {
    for (const [key, value] of annotateSessionGroups(hostSessions, {
      developerIndexForSession: configuredDeveloperIndex,
      workspaceIndexForSession: configuredWorkspaceIndex,
    }).entries()) {
      annotations.set(key, value);
    }
  }
  return annotations;
}

function resolveMcpSession(a) {
  const list = [...sessions.values()];
  if (!list.length) throw new Error('当前没有已打开的终端会话，请先调用 open_terminal');
  if (a.session_id) {
    const norm = normalizeSessionId(a.session_id);
    const index = list.findIndex((s) => s.id === norm || s.remoteId === norm || s.id === a.session_id);
    if (index >= 0) return [index, list[index]];
    throw new Error('未找到指定终端会话');
  }
  if (a.session_index !== undefined && a.session_index !== null) {
    const index = Number(a.session_index);
    if (Number.isInteger(index) && index >= 0 && index < list.length) return [index, list[index]];
    throw new Error('未找到指定终端会话');
  }
  const annotations = computeSessionAnnotations();
  const targetCode = argText(a, 'instance_code').trim().toUpperCase();
  const query = argText(a, 'query', argText(a, 'instance_label', argText(a, 'title', argText(a, 'workspace_name')))).trim();
  if (targetCode || query) {
    const hostFilter = a.host_id || a.host_name ? resolveMcpHost(a)[1] : null;
    const matchesHost = (s) => !hostFilter || sessionMatchesHost(s, hostFilter);
    const codeMatch = targetCode || (/^[A-Za-z]+\d*(?:-\d+)?$/.test(query) ? query.toUpperCase() : '');
    if (codeMatch) {
      const idx = list.findIndex((s) => {
        if (!matchesHost(s)) return false;
        const meta = annotations.get(s.id);
        return meta?.instanceCode === codeMatch
          || (!meta?.grouped && meta?.groupCode && (codeMatch === meta.groupCode || codeMatch === `${meta.groupCode}1`));
      });
      if (idx >= 0) return [idx, list[idx]];
    }
    if (query) {
      const lower = query.toLowerCase();
      const exact = list.findIndex((s) => {
        if (!matchesHost(s)) return false;
        const meta = annotations.get(s.id);
        return [meta?.instanceLabel, s.title, s.workspace?.name, s.workspace?.path]
          .some((val) => String(val || '').toLowerCase() === lower);
      });
      if (exact >= 0) return [exact, list[exact]];
      const partial = list.reduce((acc, s, idx) => {
        if (!matchesHost(s)) return acc;
        const meta = annotations.get(s.id);
        const hit = [meta?.instanceLabel, s.title, s.workspace?.name]
          .some((val) => String(val || '').toLowerCase().includes(lower));
        if (hit) acc.push(idx);
        return acc;
      }, []);
      if (partial.length === 1) return [partial[0], list[partial[0]]];
    }
  }
  if (a.group_index !== undefined && a.group_index !== null) {
    const num = Number(a.group_index);
    const hostFilter = a.host_id || a.host_name ? resolveMcpHost(a)[1] : currentHost();
    const agentFilter = argText(a, 'agent_name').trim().toLowerCase();
    const candidates = list.reduce((acc, s, idx) => {
      if (hostFilter && !sessionMatchesHost(s, hostFilter)) return acc;
      const meta = annotations.get(s.id);
      const agentOk = !agentFilter || String(s.agent?.name || s.agent?.command || '').toLowerCase() === agentFilter;
      if (agentOk && (meta?.groupIndex === num || meta?.developerIndex === num)) acc.push(idx);
      return acc;
    }, []);
    if (candidates.length === 1) return [candidates[0], list[candidates[0]]];
    if (candidates.length > 1) throw new Error('匹配到多个实例，请同时指定 developer/agent_name 或 session_id');
    throw new Error('未找到指定编号的终端会话');
  }
  const activeIdx = list.findIndex((s) => s.id === activeSession);
  if (activeIdx >= 0) return [activeIdx, list[activeIdx]];
  if (list.length === 1) return [0, list[0]];
  throw new Error('未找到指定终端会话');
}

function sessionState(s, index, annotations = computeSessionAnnotations()) {
  const meta = annotations.get(s.id) || {};
  const isRunning = s.lastOutputAt > 0 && performance.now() - s.lastOutputAt < 2500;
  return {
    index,
    session_id: s.id,
    display_name: s.title,
    instance_label: meta.instanceLabel || s.title,
    instance_code: meta.instanceCode || '',
    grouped: Boolean(meta.grouped),
    developer_group: meta.developerGroup || s.agent?.name || '',
    developer_heading: meta.developerHeading || s.agent?.name || '',
    group_code: meta.groupCode || '',
    group_index: meta.groupIndex ?? null,
    developer_index: meta.developerIndex ?? null,
    developer_order_index: meta.developerOrderIndex ?? null,
    workspace_index: meta.workspaceIndex ?? null,
    host_id: s.host.id,
    host_name: s.host.name,
    directory_name: s.workspace.name,
    directory_path: s.workspace.path,
    agent_name: s.agent.name,
    agent_command: s.agent.command,
    connected: Boolean(s.connected),
    connecting: Boolean(s.connecting),
    is_focused: s.id === activeSession,
    is_running: isRunning,
    prompt_ready: Boolean(s.connected && agentAvailable(s.agent) && promptReady(s.term)),
    view_mode: viewMode,
    minimized: Boolean(s.minimized),
    floating: Boolean(s.floating),
  };
}

function buildAppStateSnapshot() {
  const annotations = computeSessionAnnotations();
  return {
    platform: browserClient ? 'web' : 'windows',
    version: '1.0.0',
    theme: config.theme || 'cyberpunk',
    themes: Object.keys(THEMES),
    tiled: viewMode === 'grid',
    tile_layout: tileLayout,
    ui_scale: config.ui_scale,
    sidebar_visible: !document.body.classList.contains('sidebar-hidden'),
    sidebar_width: document.querySelector('.sidebar').getBoundingClientRect().width,
    edit_mode: editing,
    auto_enter: Boolean(config.auto_enter),
    auto_enter_delay: Number(config.auto_enter_delay) || 1000,
    auto_sync_enabled: Boolean(config.auto_sync_enabled),
    sync_interval_seconds: Number(config.sync_interval_seconds) || 5,
    sync_url: config.sync_url || '',
    sync_username: config.sync_username || '',
    current_host_index: allHosts().findIndex(h => h.id === activeHost),
    current_host_id: activeHost,
    current_host_name: currentHost()?.name || '',
    current_agent_index: currentHost()?.selected_agent || 0,
    current_agent_name: currentAgent()?.name || '',
    default_agents: (config.agents || []).map((agent, idx) => ({ index: idx, name: agent.name, command: agent.command })),
    hosts: allHosts().map((h, index) => {
      const metrics = metricsByHost.get(h.id);
      return {
        index,
        id: h.id,
        name: h.name,
        username: h.username,
        is_local: Boolean(h.is_local),
        hidden: Boolean(h.hidden),
        lan_address: h.lan_address || '',
        lan_port: h.lan_port,
        external_address: h.external_address || '',
        external_port: h.external_port,
        port: h.port,
        sync_id: h.sync_id || '',
        has_credential: Boolean(h.credential_id),
        selected_agent: h.selected_agent || 0,
        metrics: metrics ? { cpu: metrics.cpu, memory: metrics.memory } : null,
        directories: (h.directories || []).map((w, idx) => ({ index: idx, name: w.name, path: w.path })),
        agents: agentsForHost(h).map((agent, idx) => {
          const quota = quotaByAgent.get(quotaKey(h.id, agent.command));
          return {
            index: idx,
            name: agent.name,
            command: agent.command,
            can_dispatch: agentAvailable(agent),
            quota: quota ? { windows: quota.windows || [], error: quota.error || '' } : null,
          };
        }),
      };
    }),
    sessions: [...sessions.values()].map((s, index) => sessionState(s, index, annotations)),
  };
}

async function executeMcpTool(name,a){
  if(name==='get_app_state')return buildAppStateSnapshot();
  if(name==='select_host'){const [index,host]=resolveMcpHost(a);activeHost=host.id;sendConfig();render();return {selected_host_index:index,host:{id:host.id,name:host.name,username:host.username}};}
  if(['add_host','edit_host','delete_host'].includes(name)){
    if(name==='delete_host'){const [,host]=resolveMcpHost(a);if(host.is_local)throw new Error('本机主机不能删除，只能隐藏入口');if(host.credential_id)post({action:'clear-host-password',credential_id:host.credential_id});post({action:'delete-host-profile',host_id:host.id});config.hosts.splice(config.hosts.indexOf(host),1);if(config.default_host_id===host.id)config.default_host_id=allHosts()[0]?.id||'';activeHost=allHosts()[0]?.id||'';sendConfig();render();return {deleted_host_id:host.id,deleted_host_name:host.name};}
    if(name==='edit_host'){const [,local]=resolveMcpHost(a);if(local.is_local){local.name=argText(a,'name',local.name).trim()||local.name;sendConfig();render();return {host:{id:local.id,name:local.name,is_local:true}};}}
    const old = name === 'edit_host' ? resolveMcpHost(a)[1] : null;
    const { lan, external } = hostSshEndpoints(old || {});
    const v = {
      name: argText(a, 'name', old?.name || '').trim(),
      username: argText(a, 'username', old?.username || '').trim(),
      lan_address: argText(a, 'lan_address', lan.address),
      lan_port: a.lan_port ?? (lan.address ? lan.port : ''),
      external_address: argText(a, 'external_address', external.address),
      external_port: a.external_port ?? (external.address ? external.port : ''),
      sync_id: argText(a, 'sync_id', old?.sync_id || ''),
    };
    if (!v.name || !v.username) throw new Error('请填写名称和 SSH 用户名。');
    if(a.password&&a.clear_password)throw new Error('请输入新密码或选择删除密码，不能同时操作。');
    const host=old||{id:makeId(),directories:[],selected_agent:0};
    Object.assign(host, v, hostEndpointFields(v));
    if(!old)config.hosts.push(host);
    activeHost=host.id;
    sendConfig(a.password||a.clear_password?{host_id:host.id,password:String(a.password||'')}:null);
    render();
    return {host:{id:host.id,name:host.name,username:host.username}};
  }
  if(name==='select_agent'){const [hostIndex,host]=resolveMcpHost(a);activeHost=host.id;const [index,agent]=resolveMcpAgent(host,a);host.selected_agent=index;sendConfig();render();return {host_index:hostIndex,agent_index:index,agent};}
  if(['add_agent','edit_agent','delete_agent','move_agent'].includes(name)){const [hostIndex,host]=resolveMcpHost(a),list=mutableAgents(host);let index=a.agent_index!==undefined?Number(a.agent_index):a.agent_name?list.findIndex(x=>x.name===a.agent_name):-1;if(name==='add_agent'){const agent={name:argText(a,'name').trim(),command:argText(a,'command').trim()};if(!agent.name||!agent.command)throw new Error('Agent 名称和命令不能为空');list.push(agent);host.selected_agent=list.length-1;sendConfig();render();return {host_index:hostIndex,agent_index:list.length-1,agent};}if(index<0||index>=list.length)throw new Error('未找到指定 Agent');if(name==='delete_agent'){const [deleted]=list.splice(index,1);host.selected_agent=Math.min(index,Math.max(0,list.length-1));sendConfig();render();return {host_index:hostIndex,deleted_agent:deleted};}if(name==='move_agent'){const target=Math.max(0,Math.min(list.length-1,index+Number(a.offset||0)));[list[index],list[target]]=[list[target],list[index]];host.selected_agent=target;sendConfig();render();return {host_index:hostIndex,agents:list};}const updated={...list[index],name:argText(a,'name',list[index].name).trim(),command:argText(a,'command',list[index].command).trim()};if(!updated.name||!updated.command)throw new Error('Agent 名称和命令不能为空');list[index]=updated;sendConfig();render();return {host_index:hostIndex,agent_index:index,agent:updated};}
  if(['add_workspace','edit_workspace','delete_workspace','move_workspace'].includes(name)){const [hostIndex,host]=resolveMcpHost(a);host.directories||=[];let index=a.workspace_index!==undefined?Number(a.workspace_index):a.workspace_path?host.directories.findIndex(w=>w.path===a.workspace_path):a.workspace_name?host.directories.findIndex(w=>w.name===a.workspace_name):-1;if(name==='add_workspace'){const workspace={name:argText(a,'name').trim(),path:argText(a,'path').trim()};if(!workspace.name||!isWorkspacePathValid(host,workspace.path))throw new Error('工作区需要名称和当前系统格式的绝对路径');host.directories.push(workspace);sendConfig();render();return {host_index:hostIndex,workspace_index:host.directories.length-1,workspace};}if(index<0||index>=host.directories.length)throw new Error('未找到指定工作区');if(name==='delete_workspace'){const [deleted]=host.directories.splice(index,1);sendConfig();render();return {host_index:hostIndex,deleted_workspace:deleted};}if(name==='move_workspace'){const target=Math.max(0,Math.min(host.directories.length-1,index+Number(a.offset||0)));if(index!==target){const[moved]=host.directories.splice(index,1);host.directories.splice(target,0,moved);markWorkspaceOrderChanged(host);sendConfig();render();}return {host_index:hostIndex,directories:host.directories};}const updated={...host.directories[index],name:argText(a,'name',host.directories[index].name).trim(),path:argText(a,'path',host.directories[index].path).trim()};if(!updated.name||!isWorkspacePathValid(host,updated.path))throw new Error('工作区名称和绝对路径无效');host.directories[index]=updated;sendConfig();render();return {host_index:hostIndex,workspace_index:index,workspace:updated};}
  if(name==='browse_remote_directory'){const [,host]=resolveMcpHost(a);if(host.is_local)throw new Error('本机工作区请在 Windows 文件选择器中添加');return await new Promise((resolve,reject)=>{const request_id=makeId();pendingMcp.set(request_id,{resolve,reject});post({action:'browse-directories',request_id,host,path:argText(a,'path','~')});});}
  if(name==='open_terminal'){
    const [,host]=resolveMcpHost(a);
    const [,agent]=resolveMcpAgent(host,a);
    const [,workspace]=resolveMcpWorkspace(host,a);
    const activate=a.activate!==false;
    activeHost=host.id;
    host.selected_agent=agentsForHost(host).indexOf(agent);
    sendConfig();
    render();
    let id='';
    const reuseExisting = browserClient || a.force_new !== true;
    const existing = reuseExisting ? findExistingSession(sessions.values(), {
      hostId: host.id, directoryPath: workspace.path, agentCommand: agent.command,
    }) : null;
    if(existing){
      if(activate)restoreSession(existing.id);
      id=existing.id;
    }else{
      if(sessions.size>=MAX_SESSIONS)throw new Error(`最多同时打开 ${MAX_SESSIONS} 个终端。`);
      id=startSession(host,workspace,agent,activate);
    }
    if(!id)throw new Error(`无法打开终端，可能已达到 ${MAX_SESSIONS} 个会话上限`);
    return {session:sessionState(sessions.get(id),[...sessions.keys()].indexOf(id))};
  }
  if(name==='focus_terminal'){const [index,s]=resolveMcpSession(a);if(s.host?.id&&s.host.id!==activeHost){activeHost=s.host.id;render();}activeSession=s.id;s.minimized=false;renderSessions();s.term.focus();return {session:sessionState(s,index)};}
  if(name==='rename_terminal'){const [index,s]=resolveMcpSession(a);const next=argText(a,'title').trim();if(!next)throw new Error('title 不能为空');setSessionTitle(s,next,'manual');return {session:sessionState(s,index)};}
  if(name==='set_terminal_window_state'){
    const [index,s]=resolveMcpSession(a);
    if(a.minimized!==undefined){
      if(a.minimized)minimizeSession(s);
      else restoreSession(s.id);
    }
    if(a.floating!==undefined&&Boolean(a.floating)!==Boolean(s.floating)){
      if(a.floating)s.minimized=false;
      toggleFloat(s);
    }
    return {session:sessionState(s,index)};
  }
  if(name==='close_terminal'){const [index,s]=resolveMcpSession(a);closeSession(s.id,{terminateRemote:a.terminate_remote!==false});return {closed_session_id:s.id,closed_index:index,remaining_sessions:sessions.size};}
  if(name==='reconnect_terminal'){const [index,s]=resolveMcpSession(a);return {reconnecting_session_id:s.id,session_index:index,reconnecting:connectSession(s)};}
  if(name==='send_terminal_text'){const [index,s]=resolveMcpSession(a);if(a.focus!==false){activeSession=s.id;s.minimized=false;renderSessions();s.term.focus();}const text=String(a.text??'');const paste=a.use_paste??text.includes('\n');sendTerminalInput(s,paste?`\x1b[200~${text}\x1b[201~`:text);if(a.submit!==false)sendTerminalInput(s,'\r');return {sent:true,session_id:s.id,bytes:new TextEncoder().encode(text).length,submitted:a.submit!==false,index};}
  if(name==='send_terminal_keys'){const [index,s]=resolveMcpSession(a),keys=Array.isArray(a.keys)?a.keys:[a.keys];const map={enter:'\r',return:'\r',tab:'\t','shift+tab':'\x1b[Z',escape:'\x1b',esc:'\x1b',backspace:'\x7f',delete:'\x1b[3~',space:' ',up:'\x1b[A',down:'\x1b[B',right:'\x1b[C',left:'\x1b[D',home:'\x1b[H',end:'\x1b[F',pageup:'\x1b[5~',page_up:'\x1b[5~',pagedown:'\x1b[6~',page_down:'\x1b[6~'};let payload='';for(const raw of keys){const key=String(raw).trim().toLowerCase();if(map[key])payload+=map[key];else if(/^ctrl\+[a-z]$/.test(key))payload+=String.fromCharCode(key.charCodeAt(5)-96);else throw new Error(`不支持的按键：${raw}`);}if(a.focus!==false){activeSession=s.id;s.minimized=false;renderSessions();s.term.focus();}sendTerminalInput(s,payload);return {sent:true,session_id:s.id,bytes:new TextEncoder().encode(payload).length,index};}
  if(name==='read_terminal_screen'){const [index,s]=resolveMcpSession(a),buffer=s.term.buffer.active,max=Math.max(1,Math.min(5000,Number(a.max_lines)||200)),end=buffer.length,start=a.include_scrollback?Math.max(0,end-max):Math.max(0,buffer.viewportY??buffer.baseY??0),lines=[];for(let row=start;row<Math.min(end,start+max);row++)lines.push(buffer.getLine(row)?.translateToString(true)||'');while(lines.length&&!lines[lines.length-1])lines.pop();return {text:lines.join('\n'),cursor:{x:buffer.cursorX,y:buffer.cursorY},session:sessionState(s,index)};}
  if(name==='send_image_to_terminal'){if(browserClient)throw new Error('网页端不支持直接读取本机图片路径。');const [,s]=resolveMcpSession(a);return await new Promise((resolve,reject)=>{const request_id=makeId();pendingMcp.set(request_id,{resolve,reject});post({action:'upload-image-path',request_id,id:s.id,image_path:a.image_path,prompt_prefix:argText(a,'prompt_prefix','请查看这张图片：')});});}
  if(name==='set_view_mode'){viewMode=a.tiled?'grid':'tabs';config.tiled=Boolean(a.tiled);sendConfig();renderSessions();return {tiled:Boolean(a.tiled)};}
  if(name==='set_tile_layout'){if(!Object.hasOwn(tileLayouts,a.layout))throw new Error('layout 必须为 grid、columns 或 rows');tileLayout=a.layout;sendConfig();renderSessions();return {tile_layout:tileLayout};}
  if(name==='toggle_sidebar'){if(a.visible!==undefined){config.sidebar_hidden=!a.visible;document.body.classList.toggle('sidebar-hidden',!a.visible);fitSessions();sendConfig();}if(a.width!==undefined){config.sidebar_width=Math.max(sidebarMinimumWidth(),Math.min(2000,Number(a.width)));document.querySelector('.sidebar').style.width=`${config.sidebar_width}px`;fitSessions();sendConfig();}if(a.edit_mode!==undefined){editing=Boolean(a.edit_mode);updateEditing();}return {sidebar_visible:!document.body.classList.contains('sidebar-hidden'),sidebar_width:document.querySelector('.sidebar').getBoundingClientRect().width,edit_mode:editing};}
  if(name==='set_ui_scale'){const scale=Number(a.scale);if(!Number.isInteger(scale)||scale<uiScale.min||scale>uiScale.max)throw new Error('scale 必须在 50 到 200 之间');applyUiScale(scale);sendConfig();return {ui_scale:scale};}
  if(name==='update_settings'){if(a.theme!==undefined){if(!Object.hasOwn(THEMES,a.theme))throw new Error(`未知主题：${a.theme}`);config.theme=a.theme;applyTheme();}for(const key of ['auto_enter','auto_sync_enabled'])if(a[key]!==undefined)config[key]=Boolean(a[key]);for(const key of ['auto_enter_delay','sync_interval_seconds'])if(a[key]!==undefined)config[key]=Number(a[key]);if(a.sync_url!==undefined)setSyncUrl(a.sync_url);renderSyncAccount();renderSyncStatus();sendConfig();syncRemoteAutoConfirmSettings();return {theme:config.theme,auto_enter:Boolean(config.auto_enter),auto_enter_delay:Number(config.auto_enter_delay)||1000,auto_sync_enabled:Boolean(config.auto_sync_enabled),sync_interval_seconds:Number(config.sync_interval_seconds)||5,sync_url:config.sync_url||''};}
  if(name==='trigger_sync'){post({action:'sync-now'});return {triggered:true};}
  if(name==='get_operation_logs'){const limit=Math.max(1,Math.min(100,Number(a.limit)||20));const logs=(Array.isArray(config.operation_logs)?config.operation_logs:[]).slice(0,limit);return {logs};}
  if(name==='wait'){const ms=Math.max(200,Math.min(10000,Math.round((Number(a.seconds)||1)*1000)));await new Promise(resolve=>setTimeout(resolve,ms));return {waited_seconds:ms/1000};}
  if(name==='get_ssh_public_key'){if(browserClient)throw new Error('网页端不支持读取本机 SSH 公钥。');return await new Promise((resolve,reject)=>{const request_id=makeId();pendingMcp.set(request_id,{resolve,reject});post({action:'get-ssh-public-key',request_id,generate_if_missing:Boolean(a.generate_if_missing)});});}
  throw new Error(`未知 MCP 工具：${name}`);
}

const jarvis = createJarvis({
  $, post,
  getAppState: buildAppStateSnapshot,
  executeTool: executeMcpTool,
  lookup: id => sessions.get(id),
  open: restoreSession,
  copy: text => post({ action: 'write-clipboard-text', text }),
  isBrowser: browserClient,
});

$('add-host').addEventListener('click',()=>editHost());
$('add-agent').addEventListener('click',()=>editAgent());
$('add-workspace').addEventListener('click',()=>editWorkspace()); $('empty-add-host').addEventListener('click',()=>editHost());
$('edit-mode').addEventListener('click',()=>{editing=!editing;updateEditing();});
if (browserClient) {
  const scaleInput = $('scale-value');
  scaleInput.addEventListener('change', () => {
    const value = Number(scaleInput.value.trim().replace(/%$/, ''));
    applyUiScale(value > 0 ? value : config.ui_scale);
    sendConfig();
  });
  scaleInput.addEventListener('keydown', event => {
    if (event.key === 'Enter') scaleInput.blur();
  });
}
$('sidebar-toggle').addEventListener('click',()=>{config.sidebar_hidden=!document.body.classList.contains('sidebar-hidden');document.body.classList.toggle('sidebar-hidden',config.sidebar_hidden);fitSessions();sendConfig();});
const sidebarResizer=$('sidebar-resizer');
let resizingSidebar=false;
sidebarResizer.addEventListener('pointerdown',event=>{if(document.body.classList.contains('sidebar-hidden'))return;resizingSidebar=true;sidebarResizer.setPointerCapture(event.pointerId);document.body.classList.add('resizing-sidebar');event.preventDefault();});
sidebarResizer.addEventListener('pointermove',event=>{if(!resizingSidebar)return;config.sidebar_width=Math.max(sidebarMinimumWidth(),Math.min(2000,window.innerWidth*.65,event.clientX));document.querySelector('.sidebar').style.width=`${config.sidebar_width}px`;});
sidebarResizer.addEventListener('pointerup',()=>{if(!resizingSidebar)return;resizingSidebar=false;document.body.classList.remove('resizing-sidebar');fitSessions();sendConfig();});
sidebarResizer.addEventListener('lostpointercapture',()=>{resizingSidebar=false;document.body.classList.remove('resizing-sidebar');});
$('view-mode').addEventListener('click',()=>{viewMode=viewMode==='grid'?'tabs':'grid';sendConfig();renderSessions();});
$('layout-grid').addEventListener('click',()=>{
  const layouts=Object.keys(tileLayouts);
  tileLayout=layouts[(layouts.indexOf(tileLayout)+1)%layouts.length];
  sendConfig();
  renderSessions();
});
$('scale-down').addEventListener('click',()=>{
  applyUiScale(config.ui_scale-uiScale.step);
  sendConfig();
});
$('scale-up').addEventListener('click',()=>{
  applyUiScale(config.ui_scale+uiScale.step);
  sendConfig();
});
window.addEventListener('keydown', (event) => {
  if (!event.ctrlKey || event.altKey || event.metaKey || event.shiftKey) return;
  if (event.key === '=' || event.key === '+') {
    event.preventDefault();
    applyUiScale(config.ui_scale + uiScale.step);
    sendConfig();
  } else if (event.key === '-') {
    event.preventDefault();
    applyUiScale(config.ui_scale - uiScale.step);
    sendConfig();
  } else if (event.key === '0') {
    event.preventDefault();
    applyUiScale(100);
    sendConfig();
  }
});
async function pasteClipboardToTerminal(session) {
  if (!session?.term) return;
  let text = '';
  try {
    if (navigator.clipboard?.readText) text = await navigator.clipboard.readText();
  } catch {}
  if (!text && !browserClient) {
    try {
      const requestId = makeId();
      const result = await new Promise((resolve) => {
        const timeout = setTimeout(() => { pendingClipboardReads.delete(requestId); resolve({ success: false }); }, 3000);
        pendingClipboardReads.set(requestId, { resolve, timeout });
        post({ action: 'read-clipboard-text', request_id: requestId });
      });
      if (result?.success && typeof result.text === 'string') text = result.text;
    } catch {}
  }
  if (!text) return;
  resetAutoConfirm(session.autoState);
  sendTerminalInput(session, text);
}
for(const [id,theme] of Object.entries(THEMES)) $('theme-select').add(new Option(theme.label,id));
for (const button of document.querySelectorAll('button[data-close-dialog]')) {
  button.addEventListener('click', () => button.closest('dialog').close('cancel'));
}
$('settings').addEventListener('click',openSettings);
$('operation-logs')?.addEventListener('click',openOperationLogsDialog);
$('operation-logs-refresh')?.addEventListener('click',()=>post({action:'sync-operation-logs'}));
$('theme-select').addEventListener('change',()=>applyTheme($('theme-select').value));
  $('settings-dialog').addEventListener('close',()=>{
    if($('settings-dialog').returnValue!=='save'&&settingsThemeBeforePreview){
      applyTheme(settingsThemeBeforePreview);
    }
    settingsThemeBeforePreview=null;
  });
$('settings-save').addEventListener('click',(event)=>{event.preventDefault();config.theme=$('theme-select').value;applyTheme(config.theme);config.auto_enter=$('auto-enter').checked;config.auto_enter_delay=Math.max(50,Math.min(30000,Number($('auto-enter-delay').value)||1000));config.agent_quota_interval_seconds=Math.max(15,Math.min(300,Number($('quota-interval').value)||60));config.host_metrics_interval_seconds=Math.max(5,Math.min(300,Number($('metrics-interval').value)||5));config.sync_interval_seconds=Math.max(5,Math.min(300,Number($('sync-interval').value)||5));config.auto_sync_enabled=$('auto-sync').checked;config.offline_mode=$('offline-mode').checked;setSyncUrl($('sync-url').value);renderSyncAccount();renderSyncStatus();sendConfig();syncRemoteAutoConfirmSettings();$('settings-dialog').close('save');});
$('sync-login').addEventListener('click', () => {
  if (syncAuthPending || hasSyncSession()) return;
  const url = normalizeSyncUrl(config.sync_url);
  if (!url || normalizeSyncUrl($('sync-url').value) !== url) {
    showSyncAuthStatus('同步服务地址尚未保存。请点击底部“保存”，重新打开设置后再登录。');
    return;
  }
  const username = prompt('同步账号', config.sync_username || '')?.trim();
  if (!username) return;
  const password = prompt('同步密码');
  if (password !== null) requestSyncAuth('login', { username, password });
});
$('sync-url').addEventListener('input', renderSyncSetupGuide);
$('sync-logout').addEventListener('click', () => {
  if (!syncAuthPending && hasSyncSession()) requestSyncAuth('logout');
});
$('sync-now').addEventListener('click',()=>post({action:'sync-now'}));
$('mcp-guide').addEventListener('click',()=>post({action:'mcp-info'}));
$('sync-admin-users').addEventListener('click',()=>post({action:'admin-users'}));
$('admin-user-add').addEventListener('click',()=>adminUserForm());
browseDialog.querySelector('form').addEventListener('submit',event=>{
  event.preventDefault();
  requestBrowse($('browse-path').value);
});
$('browse-path').addEventListener('input',updateBrowseControls);
$('browse-home').addEventListener('click',()=>requestBrowse('~'));
$('browse-up').addEventListener('click',()=>{
  const current = directoryBrowser?.current;
  if (current && current !== '/') requestBrowse(current.slice(0,current.lastIndexOf('/')) || '/');
});
$('browse-select').addEventListener('click',()=>{
  const current = directoryBrowser?.current;
  if (!current || $('browse-path').value !== current) return;
  directoryBrowser.target.value = current;
  browseDialog.close('select');
});
browseDialog.addEventListener('close',()=>{
  if (!browseDialog.open) directoryBrowser = null;
});
$('image-file').addEventListener('change',event=>{
  const input=event.target,file=input.files?.[0];
  input.value='';
  if(file)void selectImageFile(file,file.name||'本地图片');
});
$('file-file').addEventListener('change',event=>{
  const input=event.target,file=input.files?.[0];
  input.value='';
  if(file)void selectFile(file);
});
$('image-choose').addEventListener('click',()=>{$('image-file').value='';$('image-file').click();});
$('file-choose').addEventListener('click',()=>{$('file-file').value='';$('file-file').click();});
$('image-paste').addEventListener('click',readClipboardImage);
$('image-send').addEventListener('click',()=>{
  if(imageUploadBusy||!imageTargetSession||(!selectedImage&&!selectedFile))return;
  if(!imageTargetSession.connected){setImageStatus('终端已断开，请重新连接后再发送。',true);return;}
  imageUploadBusy=true;
  setImageDialogControlsDisabled(true);
  if(selectedFile){
    setImageStatus('正在上传文件…');
    post({action:'upload-file',id:imageTargetSession.id,file_name:selectedFile.name,data:selectedFile.data,prompt:$('image-prompt').value});
  }else{
    setImageStatus('正在上传图片…');
    post({action:'upload-image',id:imageTargetSession.id,data:selectedImage.data,prompt:$('image-prompt').value});
  }
});
imageDialog.addEventListener('keydown',event=>{
  if(event.target?.closest('#image-prompt'))return;
  if((event.ctrlKey||event.metaKey)&&event.key.toLowerCase()==='v'){
    event.preventDefault();
    event.stopPropagation();
    readClipboardImage();
  }
});
imageDialog.addEventListener('paste',event=>{if(event.target?.closest('#image-prompt'))return;event.preventDefault();readClipboardImage();});
imageDialog.addEventListener('cancel',event=>{if(imageUploadBusy)event.preventDefault();});
imageDialog.addEventListener('close',()=>{
  imageTargetSession=null;
  selectedImage=null;
  selectedFile=null;
  $('image-prompt').value='';
  $('image-file').value='';
  $('file-file').value='';
  imageUploadBusy=false;
  clipboardReadPending=false;
  clearSelectedImage();
  setImageStatus('尚未选择图片或文件');
  setImageDialogControlsDisabled(false);
});
function openImageDialog(session){
  if(!session.connected){showError('请先等待该终端连接成功。');return;}
  imageTargetSession=session;
  selectedImage=null;
  selectedFile=null;
  imageUploadBusy=false;
  clipboardReadPending=false;
  clearSelectedImage();
  setImageStatus('尚未选择图片或文件');
  setImageDialogControlsDisabled(false);
  imageDialog.showModal();
  $('image-paste').focus();
}
function clearSelectedImage(){
  selectedImage=null;
  selectedFile=null;
  $('image-preview').removeAttribute('src');
  $('image-preview').hidden=true;
  document.querySelector('.image-preview-frame').classList.remove('visible');
  $('image-send').disabled=true;
}
function setImageStatus(text,error=false){
  const status=$('image-status');
  status.textContent=text;
  status.classList.toggle('error',error);
}
function setImageDialogControlsDisabled(disabled){
  $('image-choose').disabled=disabled||clipboardReadPending;
  $('file-choose').disabled=disabled||clipboardReadPending;
  $('image-paste').disabled=disabled||clipboardReadPending;
  for(const button of imageDialog.querySelectorAll('[data-close-dialog]'))button.disabled=disabled;
  $('image-send').disabled=disabled||(!selectedImage&&!selectedFile);
  $('image-prompt').disabled=disabled;
}
function readClipboardImage(){
  if(!imageDialog.open||!imageTargetSession||imageUploadBusy||clipboardReadPending)return;
  clipboardReadPending=true;
  $('image-choose').disabled=true;
  $('file-choose').disabled=true;
  $('image-paste').disabled=true;
  setImageStatus('正在读取剪贴板图片…');
  post({action:'read-clipboard-image',id:imageTargetSession.id});
}
async function selectImageFile(file,description){
  if(!imageDialog.open||!imageTargetSession||imageUploadBusy)return;
  clearSelectedImage();
  setImageStatus('正在读取图片…');
  try{
    const prepared=await imageData(file);
    if(!imageDialog.open||!imageTargetSession)return;
    selectedImage={...prepared,description};
    $('image-preview').src='data:image/jpeg;base64,'+prepared.data;
    $('image-preview').hidden=false;
    document.querySelector('.image-preview-frame').classList.add('visible');
    setImageStatus(description+' · '+prepared.width+' × '+prepared.height);
    $('image-send').disabled=false;
  }catch(error){
    clearSelectedImage();
    setImageStatus(error instanceof Error?error.message:'无法读取图片',true);
  }
}
async function selectFile(file){
  if(!imageDialog.open||!imageTargetSession||imageUploadBusy)return;
  clearSelectedImage();
  setImageStatus('正在读取文件…');
  try{
    if(file.size===0)throw new Error('文件不能为空');
    const data=await fileBase64(file);
    if(!imageDialog.open||!imageTargetSession)return;
    selectedFile={data,name:file.name};
    setImageStatus(file.name+' · '+formatFileSize(file.size));
    $('image-send').disabled=false;
  }catch(error){
    clearSelectedImage();
    setImageStatus(error instanceof Error?error.message:'无法读取文件',true);
  }
}
function formatFileSize(bytes){
  return bytes>=1024*1024?(bytes/(1024*1024)).toFixed(1)+' MB':Math.max(1,Math.round(bytes/1024))+' KB';
}
function fileBase64(file){
  return new Promise((resolve,reject)=>{
    const reader=new FileReader();
    reader.onload=()=>{
      const result=String(reader.result||'');
      const separator=result.indexOf(',');
      if(separator<0){reject(new Error('无法读取所选文件'));return;}
      resolve(result.slice(separator+1));
    };
    reader.onerror=()=>reject(reader.error||new Error('读取文件失败'));
    reader.readAsDataURL(file);
  });
}
async function imageData(file){
  const objectUrl=URL.createObjectURL(file);
  try{
    const img=new Image();
    img.src=objectUrl;
    await img.decode();
    const sourceWidth=img.naturalWidth,sourceHeight=img.naturalHeight;
    if(sourceWidth*sourceHeight>40_000_000)throw new Error('图片尺寸过大（最多 4000 万像素）');
    const scale=Math.min(1,4096/Math.max(sourceWidth,sourceHeight));
    const width=Math.max(1,Math.round(sourceWidth*scale)),height=Math.max(1,Math.round(sourceHeight*scale));
    const canvas=document.createElement('canvas');
    canvas.width=width;canvas.height=height;
    const context=canvas.getContext('2d');
    if(!context)throw new Error('无法读取图片内容');
    context.drawImage(img,0,0,width,height);
    const blob=await new Promise(resolve=>canvas.toBlob(resolve,'image/jpeg',.92));
    if(!blob)throw new Error('无法转换此图片格式');
    const data=await new Promise((resolve,reject)=>{
      const reader=new FileReader();
      reader.onload=()=>resolve(String(reader.result).split(',')[1]);
      reader.onerror=()=>reject(reader.error);
      reader.readAsDataURL(blob);
    });
    return {data,width:sourceWidth,height:sourceHeight};
  }finally{URL.revokeObjectURL(objectUrl);}
}
function recordOperationLog({ sessionId, sessionName, titleSource = 'default', host, workspace, agent, action = 'open' }) {
  if(host?.is_local)return;
  const account = String(config.sync_username || '').trim().toLowerCase();
  const entry = {
    id: makeId(),
    created_at: Date.now(),
    updated_at: Date.now(),
    account,
    host_id: String(host?.id || ''),
    host_name: String(host?.name || ''),
    ssh_username: String(host?.username || ''),
    directory_id: String(workspace?.id || ''),
    directory_name: String(workspace?.name || ''),
    directory_path: String(workspace?.path || ''),
    agent_id: String(agent?.id || ''),
    agent_name: String(agent?.name || ''),
    agent_command: String(agent?.command || ''),
    agent_icon: String(agent?.icon || ''),
    session_id: String(sessionId || ''),
    session_name: String(sessionName || ''),
    title_source: titleSource,
    client: 'windows',
    action,
  };
  const existing = Array.isArray(config.operation_logs) ? config.operation_logs : [];
  config.operation_logs = [entry, ...existing].slice(0, 200);
  if(!host?.is_local)post({ action: 'record-operation-log', entry });
}

function operationLogAgentIcon(entry) {
  if (entry?.agent_icon) return agentIcon(entry.agent_icon);
  const hosts = allHosts();
  const host = hosts.find((h) => h.id === entry?.host_id) || hosts.find((h) => h.name === entry?.host_name);
  const presets = host ? agentsForHost(host) : (Array.isArray(config.agents) ? config.agents : []);
  const preset = presets.find((a) => entry?.agent_id && a.id === entry.agent_id)
    || presets.find((a) => a.command === entry?.agent_command && a.name === entry?.agent_name)
    || presets.find((a) => a.command === entry?.agent_command);
  return agentIcon(preset?.icon || '');
}

function renderOperationLogs() {
  const container = $('operation-logs-list');
  if (!container) return;
  container.innerHTML = '';
  const host = currentHost();
  const hostId = String(host?.id || '').trim();
  const hostName = String(host?.name || '').trim();
  const account = String(config.sync_username || '').trim().toLowerCase();
  const logs = (Array.isArray(config.operation_logs) ? config.operation_logs : [])
    .filter((item) => {
      if (account && String(item?.account || '').trim().toLowerCase() !== account) return false;
      if (host) {
        const itemHostId = String(item?.host_id || '').trim();
        const itemHostName = String(item?.host_name || '').trim();
        if (hostId && itemHostId) {
          if (itemHostId !== hostId) return false;
        } else if (hostName && itemHostName) {
          if (itemHostName !== hostName) return false;
        }
      }
      return true;
    })
    .sort((a, b) => (Number(b?.created_at) || 0) - (Number(a?.created_at) || 0));
  if (!logs.length) {
    const empty = document.createElement('div');
    empty.className = 'muted small';
    empty.textContent = host?.name
      ? `当前主机「${host.name}」暂无操作记录，打开任意工作区会话后会自动记录并同步。`
      : '暂无操作记录，打开任意工作区会话后会自动记录并同步。';
    container.appendChild(empty);
    return;
  }
  const openIds = new Set([...sessions.values()].flatMap((s) => [s.id, s.remoteId].filter(Boolean)));
  logs.forEach((entry, idx) => {
    if (idx > 0) {
      const divider = document.createElement('div');
      divider.style.cssText = 'width:80%;height:1px;background:var(--edge);margin:6px auto;';
      container.appendChild(divider);
    }
    const sid = normalizeSessionId(entry.session_id || '');
    const isOpen = Boolean(sid && openIds.has(sid));
    const row = document.createElement('div');
    row.style.cssText = isOpen
      ? 'display:flex;align-items:center;justify-content:space-between;gap:12px;padding:10px;border:1px solid var(--accent,#38bdf8);border-radius:8px;background:color-mix(in srgb,var(--accent,#38bdf8) 14%,transparent);'
      : 'display:flex;align-items:center;justify-content:space-between;gap:12px;padding:10px;border:1px solid transparent;border-radius:8px;';
    const iconEl = operationLogAgentIcon(entry);
    if (iconEl) row.appendChild(iconEl);
    const info = document.createElement('div');
    info.style.cssText = 'min-width:0;flex:1;';
    const ts = new Date(Number(entry.created_at) || Date.now()).toLocaleString();
    const client = String(entry.client || 'LOCAL').toUpperCase();
    const actionLabel = entry.action === 'resume' ? '回到现场' : '打开会话';
    const meta = document.createElement('div');
    meta.className = 'muted small';
    meta.textContent = `[${ts}] [${client}] ${actionLabel}`;
    if (isOpen) {
      const badge = document.createElement('span');
      badge.textContent = '● 已打开';
      badge.style.cssText = 'margin-left:8px;color:var(--mint,#34d399);font-weight:600;';
      meta.appendChild(badge);
    }
    const title = document.createElement('div');
    title.style.cssText = 'font-weight:600;margin:2px 0;word-break:break-word;white-space:normal;';
    const activeSession = [...sessions.values()].find((s) => normalizeSessionId(s.id) === sid || normalizeSessionId(s.remoteId || '') === sid);
    const liveTitle = activeSession?.title && !(activeSession.titleSource === 'agent' && entry.title_source === 'manual') && (entry.title_source !== 'manual' && (activeSession.titleSource === 'agent' || activeSession.titleSource === 'manual' || !entry.session_name)) ? activeSession.title : '';
    title.textContent = liveTitle || entry.session_name || `${entry.agent_name || entry.agent_command} · ${entry.directory_name || entry.directory_path}`;
    const detail = document.createElement('div');
    detail.className = 'muted small';
    detail.style.cssText = 'overflow:hidden;text-overflow:ellipsis;white-space:nowrap;';
    detail.textContent = `主机: ${entry.host_name || ''} · ${entry.agent_name || entry.agent_command || ''} · 目录: ${entry.directory_path || ''}`;
    info.append(meta, title, detail);
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'button primary';
    btn.style.cssText = 'min-height:0;padding:3px 10px;font-size:12px;line-height:1.2;margin-right:8px;';
    btn.textContent = isOpen ? '切到会话' : '回到现场';
    btn.onclick = () => {
      $('operation-logs-dialog')?.close();
      restoreFromOperationLog(entry);
    };
    row.append(info, btn);
    container.appendChild(row);
  });
}

function openOperationLogsDialog() {
  renderOperationLogs();
  post({ action: 'sync-operation-logs' });
  $('operation-logs-dialog')?.showModal();
}

function restoreFromOperationLog(entry) {
  const sid = normalizeSessionId(entry.session_id || '');
  const existing = [...sessions.values()].find((s) => s.id === sid || s.remoteId === sid);
  if (existing) {
    activateRestoredSession(existing);
    return;
  }
  const hosts = allHosts();
  const host = hosts.find((h) => h.id === entry.host_id) || hosts.find((h) => h.name === entry.host_name);
  if (!host) {
    showError(`未找到主机 ${entry.host_name || ''}，请先添加主机。`);
    return;
  }
  if (host.id !== activeHost) {
    activeHost = host.id;
  }
  if (browserClient || !sid) {
    const existingWorkspace = findExistingSession(sessions.values(), {
      hostId: host.id,
      directoryPath: entry.directory_path,
      agentCommand: entry.agent_command,
    });
    if (existingWorkspace) {
      activateRestoredSession(existingWorkspace);
      return;
    }
  }
  if (sessions.size >= MAX_SESSIONS) {
    showError(`最多同时打开 ${MAX_SESSIONS} 个终端。`);
    return;
  }
  const workspace = (host.directories || []).find((d) => d.path === entry.directory_path || d.id === entry.directory_id) || {
    id: entry.directory_id || makeId(),
    name: entry.directory_name || entry.directory_path,
    path: entry.directory_path,
  };
  const agent = agentsForHost(host).find((a) => a.command === entry.agent_command || a.id === entry.agent_id) || {
    id: entry.agent_id || makeId(),
    name: entry.agent_name || entry.agent_command,
    command: entry.agent_command,
  };
  const id = sid || makeId();
  const title = entry.session_name || formatSessionTitle({ workspace, agent });
  const session = createTerminalSession({ id, remoteId: id, title, titleSource: entry.title_source || 'default', host, workspace, agent, restoreOnly: false, activate: true });
  recordOperationLog({ sessionId: id, sessionName: title, titleSource: session.titleSource, host, workspace, agent, action: 'resume' });
  if(!host.is_local)post({ action: 'session-sync', method: 'PUT', host: session.host, id, item: buildSessionSyncItem(session) });
  renderSessions();
  connectSession(session);
  session.term.focus();
}

window.chrome?.webview?.addEventListener('message',handleNativeMessage);
window.addEventListener('online', triggerImmediateReconnectForWaitingSessions);
window.addEventListener('resize',()=>{
  const stageRect = stage.getBoundingClientRect();
  for(const s of sessions.values()){
    if (s.floating && s.floatRect && s.card && stageRect.width > 0 && stageRect.height > 0) {
      const headHeight = s.card.querySelector('.terminal-head')?.getBoundingClientRect().height || 29;
      const clamped = clampFloatingRect(s.floatRect, stageRect.width, stageRect.height, headHeight);
      s.floatRect = clamped;
      s.card.style.left = `${clamped.left}px`;
      s.card.style.top = `${clamped.top}px`;
    }
    try{s.fit.fit();}catch{}
  }
});
setInterval(updateRunningHeaders, 100);
if(window.chrome?.webview)post({action:'load-config'});
else $('empty-state').querySelector('p').textContent='请从 Remote Dev Terminal Windows 程序启动此界面。';
