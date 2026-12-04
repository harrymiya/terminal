(() => {
  'use strict';

  const authKey = 'rdt-web-token';
  const bridge = new EventTarget();
  const connections = new Map();
  const aliases = new Map();
  const revisions = new Map();
  const dirtyLists = {agents: new Set(), workspaces: new Set()};
  const passwordHosts = new Set();
  const probes = new Map();
  const defaults = [
    {name: 'Codex', command: 'codex', icon: 'brand:codex'},
    {name: 'OpenCode', command: 'opencode', icon: 'brand:opencode'},
    {name: 'Antigravity', command: 'agy', icon: 'brand:antigravity'},
    {name: 'Shell', command: 'bash -l', icon: 'brand:shell'},
  ];
  const preferenceKeys = [
    'theme', 'current_host_id', 'default_host_id', 'tiled', 'tile_layout', 'ui_scale',
    'sidebar_hidden', 'sidebar_width', 'auto_enter', 'auto_enter_delay', 'auto_sync_enabled',
    'sync_interval_seconds', 'host_metrics_interval_seconds', 'agent_quota_interval_seconds',
  ];
  const $ = id => document.getElementById(id);
  const emit = (type, fields = {}) => bridge.dispatchEvent(new MessageEvent('message', {data: {type, ...fields}}));
  const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
  const canonical = id => aliases.get(id) || id;
  const hostPath = id => '/hosts/' + encodeURIComponent(canonical(id));
  const sessionPath = host => hostPath(host.id) + '/users/' + encodeURIComponent(host.username) + '/sessions';
  const changed = (before, after) => JSON.stringify(before) !== JSON.stringify(after);
  let token = sessionStorage.getItem(authKey) || '';
  let account = null;
  let config = null;
  let preferences = {};
  let queue = Promise.resolve();
  let version = 0;
  let lastSync = 0;
  let scheduledSync = false;
  let polling = false;
  let jarvisKey = '';

  if (!crypto.randomUUID) {
    crypto.randomUUID = () => {
      const bytes = crypto.getRandomValues(new Uint8Array(16));
      bytes[6] = (bytes[6] & 15) | 64;
      bytes[8] = (bytes[8] & 63) | 128;
      const hex = Array.from(bytes, value => value.toString(16).padStart(2, '0')).join('');
      return hex.replace(/^(........)(....)(....)(....)(............)$/, '$1-$2-$3-$4-$5');
    };
  }

  async function request(path, method = 'GET', body) {
    const headers = {'Accept': 'application/json'};
    if (token) headers.Authorization = 'Bearer ' + token;
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const response = await fetch('/v1' + path, {method, headers, cache: 'no-store', body: JSON.stringify(body)});
    const payload = await response.json();
    if (!response.ok) {
      const error = new Error(payload.error || ('请求失败（' + response.status + '）'));
      error.status = response.status;
      if (Number.isInteger(payload.revision)) error.revision = payload.revision;
      if (response.status === 401 && account) {
        try { sessionStorage.removeItem('rdt-web-jarvis-key:' + account.username); } catch {}
        token = '';
        account = null;
        sessionStorage.removeItem(authKey);
        location.reload();
      }
      throw error;
    }
    return payload;
  }

  const web = (action, fields) => request('/web/' + action, 'POST', fields);
  const status = message => { $('connection-status').title = message; };

  function serialize(work) {
    const next = queue.then(work);
    queue = next.catch(() => {});
    return next;
  }

  function showLogin(error = '') {
    const label = $('web-login-error');
    label.textContent = error;
    label.hidden = !error;
    if (!$('web-login').open) $('web-login').showModal();
  }

  function accountConfig(hosts) {
    return {
      auto_sync_enabled: true, sync_interval_seconds: 5, host_metrics_interval_seconds: 10,
      agent_quota_interval_seconds: 60, auto_enter: false, tiled: false, ...preferences,
      theme: account.theme || preferences.theme || 'cyberpunk',
      hosts, agents: defaults.map(agent => ({...agent})), local_host: {name: '本机', hidden: true},
      sync_url: location.origin, sync_token: 'active', sync_username: account.username,
      sync_is_admin: account.is_admin, offline_mode: false,
    };
  }

  async function start(profile) {
    account = profile;
    try { jarvisKey = sessionStorage.getItem('rdt-web-jarvis-key:' + profile.username) || ''; }
    catch { jarvisKey = ''; }
    passwordHosts.clear();
    try { preferences = JSON.parse(localStorage.getItem('rdt-web-prefs:' + profile.username) || '{}') || {}; }
    catch { preferences = {}; }
    config = accountConfig([]);
    emit('config', {config: structuredClone(config)});
    $('web-login').close();
    await synchronize({force: true});
  }

  async function load() {
    if (!token) return showLogin();
    let profile;
    try {
      profile = await request('/auth/me');
    } catch (error) {
      if (error.status === 401) {
        token = '';
        sessionStorage.removeItem(authKey);
      }
      return showLogin(error.status === 401 ? '登录已过期，请重新登录。' : error.message);
    }
    await start(profile);
  }

  async function synchronize({force = false, expected = version} = {}) {
    if (!account) return;
    const [{hosts: profiles}, {theme}, {passwords = {}}] = await Promise.all([
      request('/hosts'),
      request('/preferences'),
      request('/hosts/ssh-passwords').catch(() => ({passwords: {}})),
    ]);
    const syncedSessions = {};
    const hosts = await Promise.all(profiles.filter(host => !host.deleted).map(async profile => {
      const id = encodeURIComponent(profile.id);
      const localHost = config?.hosts?.find(item => canonical(item.id) === profile.id);
      for (const [kind, key] of [['agents', 'agents'], ['workspaces', 'directories']]) {
        if (!dirtyLists[kind].has(profile.id) || !localHost) continue;
        try {
          await putList(profile.id, kind, localHost[key] || []);
          dirtyLists[kind].delete(profile.id);
        } catch {}
      }
      const [agents, workspaces, sessions] = await Promise.all([
        request('/agents/' + id), request('/workspaces/' + id), request(sessionPath(profile)),
      ]);
      revisions.set(profile.id, {agents: agents.revision, workspaces: workspaces.revision});
      syncedSessions[profile.id] = sessions.sessions;
      const list = dirtyLists.agents.has(profile.id) && localHost?.agents
        ? localHost.agents
        : (agents.configured ? agents.agents : defaults.map(agent => ({...agent})));
      const directories = dirtyLists.workspaces.has(profile.id) && localHost?.directories
        ? localHost.directories
        : workspaces.workspaces;
      const savedPassword = typeof passwords[profile.id] === 'string' ? passwords[profile.id] : '';
      if (savedPassword) passwordHosts.add(profile.id);
      else passwordHosts.delete(profile.id);
      return {
        ...profile, directories, agents: list,
        selected_agent: Math.max(0, list.findIndex(agent => agent.command === profile.selected_agent_command)),
        credential_saved: Boolean(profile.credential_saved || savedPassword),
        password: savedPassword,
      };
    }));
    lastSync = Date.now();
    if (expected !== version) return;
    account.theme = theme;
    config = accountConfig(hosts);
    for (const key of ['default_host_id', 'current_host_id']) config[key] = canonical(config[key]);
    emit('config', {config: structuredClone(config)});
    if (force || config.auto_sync_enabled) {
      emit('sync-sessions', {hosts: syncedSessions, remapped_hosts: Object.fromEntries(aliases)});
    }
  }

  function hostFields(host) {
    const port = Number(host.lan_port || host.external_port || host.port) || 22;
    return {
      id: canonical(host.id), name: host.name, username: host.username, icon: host.icon || '',
      lan_address: host.lan_address || '', external_address: host.external_address || '',
      port, lan_port: Number(host.lan_port) || port, external_port: Number(host.external_port) || port,
      selected_agent_command: host.agents?.[host.selected_agent]?.command || '',
      legacy_keys: [...new Set([...(host.legacy_keys || []), host.sync_id].filter(Boolean))].slice(0, 16),
    };
  }

  function listFields(list, kind) {
    const fallbackIcon = kind === 'agents' ? '✳' : '📁';
    return (list || []).map(item => ({
      id: item.id || crypto.randomUUID().replaceAll('-', ''), name: item.name, icon: item.icon || fallbackIcon,
      ...(kind === 'agents' ? {command: item.command} : {path: item.path}),
    }));
  }

  async function putList(id, kind, items) {
    const path = '/' + kind + '/' + encodeURIComponent(id);
    let base = revisions.get(id)?.[kind];
    if (!Number.isInteger(base)) {
      const remote = await request(path);
      if (!remote.configured) {
        base = 0;
      } else {
        const keyProp = kind === 'workspaces' ? 'path' : 'id';
        const remoteKeys = new Set((remote[kind] || []).map(item => item[keyProp]).filter(Boolean));
        const localKeys = new Set((items || []).map(item => item[keyProp]).filter(Boolean));
        base = [...remoteKeys].every(itemKey => localKeys.has(itemKey)) ? remote.revision : 0;
      }
    }
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
        const result = await request(path, 'PUT', {base_revision: base, [kind]: listFields(items, kind)});
        revisions.set(id, {...revisions.get(id), [kind]: result.revision});
        return result;
      } catch (error) {
        if (error.status !== 409 || !Number.isInteger(error.revision) || attempt === 2) throw error;
        base = error.revision;
      }
    }
  }

  function save(message) {
    if (!account) return;
    const expected = ++version;
    const previous = config;
    const next = structuredClone(message.config);
    config = next;
    for (const key of preferenceKeys) preferences[key] = next[key];
    localStorage.setItem('rdt-web-prefs:' + account.username, JSON.stringify(preferences));
    return serialize(async () => {
      let remoteChanged = false;
      for (const host of next.hosts) {
        const old = previous?.hosts.find(item => canonical(item.id) === canonical(host.id));
        const fields = hostFields(host);
        if (!old || changed(hostFields(old), fields)) {
          const {host: saved} = await request(hostPath(host.id), 'PUT', fields);
          if (saved.id !== host.id) aliases.set(host.id, saved.id);
          remoteChanged = true;
        }
        const id = canonical(host.id);
        for (const [kind, key] of [['agents', 'agents'], ['workspaces', 'directories']]) {
          if (!changed(old?.[key] || [], host[key] || [])) continue;
          dirtyLists[kind].add(id);
          await putList(id, kind, host[key]);
          dirtyLists[kind].delete(id);
          remoteChanged = true;
        }
      }
      const password = message.ssh_password_change;
      if (password) {
        const id = canonical(password.host_id);
        await web('password', {...password, host_id: id});
        if (password.password) passwordHosts.add(id);
        else passwordHosts.delete(id);
        for (const key of probes.keys()) if (key.startsWith(id + ':')) probes.delete(key);
        remoteChanged = true;
      }
      if (next.theme && next.theme !== account.theme) {
        const {theme} = await request('/preferences', 'PUT', {theme: next.theme});
        account.theme = theme;
      }
      if (remoteChanged) await synchronize({expected});
      emit('saved');
    });
  }

  async function connect(message) {
    const item = {id: message.id, attempt: message.attempt, host: message.host, agent: message.agent,
      offset: 0, pending: '', ending: false};
    resize(item, message);
    const previous = connections.get(item.id);
    connections.set(item.id, item);
    try {
      await queue;
      if (previous?.channel) await web('close', {channel: previous.channel});
      const response = await web('connect', {host_id: canonical(item.host.id), session_id: item.id,
        cols: item.cols, rows: item.rows, restore_only: message.restore_only});
      item.channel = response.channel;
      if (connections.get(item.id) !== item) {
        await web('close', {channel: item.channel, terminate_remote: item.terminate});
        return;
      }
      emit('endpoint-selected', {...response, id: item.id, attempt: item.attempt});
      resize(item, item);
      void poll();
    } catch (error) {
      if (connections.get(item.id) === item) {
        emit('error', {id: item.id, attempt: item.attempt, message: error.message});
      }
    }
  }

  async function poll() {
    if (polling) return;
    polling = true;
    try {
      while (account) {
        const active = [...connections.values()].filter(item => item.channel && !item.ending);
        if (!active.length) return;
        const query = new URLSearchParams(active.map(item => ['channel', item.channel + ':' + item.offset]));
        try {
          const {channels} = await request('/web/output?' + query);
          for (const item of active) {
            if (connections.get(item.id) !== item) continue;
            const state = channels[item.channel];
            if (!state) continue;
            const destination = {id: item.id, attempt: item.attempt};
            if (state.ready && !item.ready) {
              item.ready = true;
              emit('connected', {...destination, can_resume: true});
            }
            if (state.data) emit('output', {...destination, data: state.data});
            if (state.offset !== undefined) item.offset = state.offset;
            if (state.expired || state.code != null) {
              item.ending = true;
              emit('closed', {...destination, code: state.expired ? 255 : state.code, remote_session_missing: state.code === 42});
            }
          }
        } catch (error) {
          status('终端连接：' + error.message);
          await delay(1000);
        }
      }
    } finally {
      polling = false;
    }
  }

  async function sendInput(item) {
    if (item.sending) return;
    item.sending = true;
    try {
      while (item.pending && connections.get(item.id) === item && item.ready && !item.ending) {
        let size = Math.min(16000, item.pending.length);
        if (/[\uD800-\uDBFF]/.test(item.pending[size - 1]) && size < item.pending.length) size -= 1;
        const data = item.pending.slice(0, size);
        item.pending = item.pending.slice(size);
        await web('input', {channel: item.channel, data});
      }
    } catch (error) {
      item.pending = '';
      status(error.message);
    } finally {
      item.sending = false;
    }
  }

  function resize(item, {cols, rows}) {
    item.cols = Math.min(500, Math.max(2, cols));
    item.rows = Math.min(200, Math.max(1, rows));
    clearTimeout(item.resizeTimer);
    if (!item.channel || item.ending) return;
    item.resizeTimer = setTimeout(() => {
      if (connections.get(item.id) === item && !item.ending) {
        void web('resize', {channel: item.channel, cols: item.cols, rows: item.rows}).catch(error => status(error.message));
      }
    }, 40);
  }

  async function close(message) {
    const item = connections.get(message.id);
    if (!item) return;
    connections.delete(message.id);
    item.terminate = message.terminate_remote;
    clearTimeout(item.resizeTimer);
    if (item.channel) await web('close', {channel: item.channel, terminate_remote: item.terminate});
  }

  function base64(bytes) {
    let result = '';
    for (let i = 0; i < bytes.length; i += 8192) result += String.fromCharCode(...bytes.subarray(i, i + 8192));
    return btoa(result);
  }

  function probe(key, interval, work) {
    if (Date.now() - (probes.get(key) || 0) < interval) return;
    probes.set(key, Date.now());
    void work().catch(() => {});
  }

  function collectIndicators() {
    const host = config.hosts.find(item => item.id === canonical(config.current_host_id)) || config.hosts[0];
    if (!host) return;
    const id = host.id;
    probe(id + ':metrics', 1000 * (config.host_metrics_interval_seconds || 10), async () => {
      const metrics = await web('metrics', {host_id: id});
      if (metrics.memory != null) emit('host-metrics', {host_id: id, ...metrics});
    });
    const agents = new Map();
    const selected = host.agents?.[host.selected_agent];
    if (selected) agents.set(id + ':' + selected.command, [id, selected.command]);
    for (const item of connections.values()) {
      const hostId = canonical(item.host.id);
      agents.set(hostId + ':' + item.agent.command, [hostId, item.agent.command]);
      const kind = String(item.agent.command).match(/^(?:\S*\/)?(codex|agy|antigravity)(?:\s|$)/)?.[1];
      if (!kind || !item.ready || item.ending) continue;
      probe(hostId + ':title:' + item.id, 15000, async () => {
        const {title} = await web('title', {host_id: hostId, session_id: item.id, kind: kind === 'codex' ? 'codex' : 'agy'});
        if (title && title !== item.title && connections.get(item.id) === item) {
          item.title = title;
          const osc = '\x1b]0;RDT_TITLE:' + base64(new TextEncoder().encode(title)) + '\x07';
          emit('output', {id: item.id, attempt: item.attempt, data: base64(new TextEncoder().encode(osc))});
        }
      });
    }
    for (const [key, [hostId, command]] of agents) {
      if (!/^(?:\S*\/)?(?:codex|codex2|codx|agy|agy2)(?:\s|$)/.test(command)) continue;
      probe(key, 1000 * (config.agent_quota_interval_seconds || 60), async () => {
        const {windows} = await web('quota', {host_id: hostId, command});
        emit('agent-quota', {host_id: hostId, command, windows});
      });
    }
  }

  async function sendFile(message) {
    const item = connections.get(message.id);
    const image = message.action === 'upload-image';
    try {
      if (!item?.ready || item.ending) throw new Error('请先连接终端');
      await web('upload', {channel: item.channel, image, file_name: message.file_name || '', data: message.data});
      emit(image ? 'image-uploaded' : 'file-uploaded', {id: message.id});
    } catch (error) {
      emit('error', {id: message.id, message: error.message});
    }
  }

  async function readClipboard(id) {
    try {
      const items = await navigator.clipboard.read();
      for (const item of items) {
        const type = item.types.find(value => value.startsWith('image/'));
        if (!type) continue;
        const file = await item.getType(type);
        if (file.size <= 20 * 1024 * 1024) {
          const data = base64(new Uint8Array(await file.arrayBuffer()));
          return emit('clipboard-image', {id, success: true, data});
        }
      }
    } catch {}
    emit('clipboard-image', {id, success: false, message: '请直接粘贴图片，或选择本地图片。'});
  }

  async function copyText(text) {
    if (!text) return;
    if (navigator.clipboard?.writeText) {
      try {
        await navigator.clipboard.writeText(text);
        return;
      } catch {}
    }
    const active = document.activeElement;
    const input = document.createElement('textarea');
    input.value = text;
    input.style.cssText = 'position:fixed;opacity:0;pointer-events:none';
    document.body.append(input);
    try {
      input.select();
      if (!document.execCommand('copy')) status('浏览器未允许写入剪贴板');
    } finally {
      input.remove();
      active?.focus();
    }
  }

  async function updateUser(message) {
    try {
      const path = '/admin/users' + (message.user_id ? '/' + encodeURIComponent(message.user_id) : '');
      const deleting = message.action === 'admin-user-delete';
      await request(path, deleting ? 'DELETE' : message.user_id ? 'PUT' : 'POST', deleting ? undefined : {
        username: message.username, password: message.password, is_admin: message.is_admin,
      });
      emit('admin-result', {success: true});
    } catch (error) {
      emit('admin-result', {success: false, message: error.message});
    }
  }

  function jarvisEndpoint(value) {
    let endpoint;
    try { endpoint = new URL(String(value || '').trim()); } catch { throw new Error('请填写 Chat Completions API 地址。'); }
    const local = ['localhost', '127.0.0.1', '[::1]'].includes(endpoint.hostname);
    if (endpoint.username || endpoint.password || endpoint.hash ||
        (endpoint.protocol !== 'https:' && !(endpoint.protocol === 'http:' && local))) {
      throw new Error('请填写 HTTPS Chat Completions 地址。本机 API 可使用 HTTP。');
    }
    const cleanPath = endpoint.pathname.replace(/\/+$/, '');
    if (/\/chat\/completions$/i.test(cleanPath)) {
      endpoint.pathname = cleanPath;
    } else if (!cleanPath) {
      endpoint.pathname = endpoint.hostname.toLowerCase() === 'api.deepseek.com'
        ? '/chat/completions'
        : '/v1/chat/completions';
    } else {
      endpoint.pathname = `${cleanPath}/chat/completions`;
    }
    return endpoint.href;
  }

  function jarvisEndpointsEquivalent(first, second) {
    if (!first || !second) return false;
    try {
      const a = new URL(jarvisEndpoint(first));
      const b = new URL(jarvisEndpoint(second));
      if (a.href === b.href) return true;
      if (a.hostname.toLowerCase() === 'api.deepseek.com'
          && a.protocol === b.protocol && a.port === b.port && a.search === b.search) {
        const ap = a.pathname.replace(/\/+$/, '');
        const bp = b.pathname.replace(/\/+$/, '');
        return (ap === '/chat/completions' || ap === '/v1/chat/completions')
          && (bp === '/chat/completions' || bp === '/v1/chat/completions');
      }
    } catch {}
    return false;
  }

  function buildJarvisApiPayload(endpointUrl, model, messages, includeCompat = true) {
    const payload = {model, messages, stream: false};
    if (includeCompat) {
      payload.response_format = {type: 'json_object'};
      let host = '';
      try { host = new URL(endpointUrl).hostname.toLowerCase(); } catch {}
      if (host === 'api.deepseek.com') {
        payload.thinking = {type: 'disabled'};
      } else if (host.includes('siliconflow')) {
        payload.enable_thinking = false;
      }
    }
    return payload;
  }

  function shouldRetryJarvisWithoutCompat(status, detail) {
    if (status !== 400 && status !== 422) return false;
    const lowered = String(detail || '').toLowerCase();
    return ['response_format', 'json_object', 'thinking', 'enable_thinking',
      'unsupported', 'not support', 'unrecognized', 'unknown', 'extra', 'additional']
      .some(token => lowered.includes(token));
  }

  function extractJarvisApiContent(data) {
    const message = data?.choices?.[0]?.message;
    if (!message || typeof message !== 'object') throw new Error('模型 API 响应格式无效。');
    let content = message.content;
    if (Array.isArray(content)) {
      content = content.filter(part => part && typeof part.text === 'string').map(part => part.text).join('');
    }
    if (typeof content === 'string' && content.trim()) return content;
    if (Array.isArray(message.tool_calls) && message.tool_calls.length) {
      return JSON.stringify({tool_calls: message.tool_calls});
    }
    throw new Error('模型 API 回复为空。');
  }

  async function jarvis(message) {
    try {
      if (!account) throw new Error('请先登录。');
      const storageKey = 'rdt-web-jarvis:' + account.username;
      const keyStorage = 'rdt-web-jarvis-key:' + account.username;
      let settings = JSON.parse(localStorage.getItem(storageKey) || '{"mode":"cli"}');
      let result = {...settings, has_key: Boolean(jarvisKey)};
      if (message.action === 'jarvis-save-settings') {
        const {mode, endpoint, model, key} = message.settings;
        if (!['cli', 'api'].includes(mode)) throw new Error('请选择 CLI 或 API 驱动。');
        const next = {mode, endpoint: String(endpoint || '').trim(), model: String(model || '').trim()};
        if (mode === 'api') {
          jarvisEndpoint(next.endpoint);
          if (!next.model) throw new Error('请填写 API 模型名称。');
        }
        const trimmedKey = String(key || '').trim();
        jarvisKey = trimmedKey || (jarvisEndpointsEquivalent(next.endpoint, settings.endpoint) ? jarvisKey : '');
        localStorage.setItem(storageKey, JSON.stringify(next));
        try {
          if (jarvisKey) sessionStorage.setItem(keyStorage, jarvisKey);
          else sessionStorage.removeItem(keyStorage);
        } catch {}
        result = {...next, has_key: Boolean(jarvisKey)};
      }
      if (message.action === 'jarvis-complete') {
        if (settings.mode === 'cli') {
          ({result} = await web('jarvis-complete', {messages: message.messages}));
        } else {
          const endpoint = jarvisEndpoint(settings.endpoint);
          const headers = {'Content-Type': 'application/json'};
          if (jarvisKey) headers.Authorization = 'Bearer ' + jarvisKey;
          let completed = null;
          let corsBlocked = false;
          for (const includeCompat of [true, false]) {
            let response;
            try {
              response = await fetch(endpoint, {method: 'POST', headers, credentials: 'omit', redirect: 'error',
                cache: 'no-store', signal: AbortSignal.timeout(90000),
                body: JSON.stringify(buildJarvisApiPayload(endpoint, settings.model, message.messages, includeCompat))});
            } catch {
              corsBlocked = true;
              break;
            }
            if (!response.ok) {
              let detail = '';
              try {
                const errMsg = (await response.json())?.error?.message;
                if (typeof errMsg === 'string' && errMsg.trim()) detail = '：' + errMsg.trim().slice(0, 160);
              } catch {}
              if (includeCompat && shouldRetryJarvisWithoutCompat(response.status, detail)) continue;
              const keyHint = response.status === 401 && !jarvisKey ? '（当前网页会话未设置 API Key，请在 Jarvis 模型设置中填写）' : '';
              throw new Error(`模型 API 返回 HTTP ${response.status}${detail}。${keyHint}`);
            }
            let jsonBody;
            try { jsonBody = await response.json(); }
            catch { throw new Error('模型 API 响应格式无效。'); }
            completed = extractJarvisApiContent(jsonBody);
            break;
          }
          if (corsBlocked) {
            if (endpoint.startsWith('https://')) {
              ({result} = await web('jarvis-api-complete', {
                endpoint, model: settings.model, key: jarvisKey, messages: message.messages,
              }));
            } else {
              throw new Error('模型 API 连接失败。请确认服务可访问，且允许本站 Origin 的 CORS 请求。');
            }
          } else {
            result = completed;
          }
        }
      }
      emit('jarvis-result', {id: message.id, result});
    } catch (error) {
      emit('jarvis-result', {id: message.id, error: error.message});
    }
  }

  async function dispatchJarvis(message) {
    const item = connections.get(message.session_id);
    try {
      if (!item?.ready || item.ending) throw new Error('终端连接已断开。');
      if (item.sending) throw new Error('终端正在处理输入，请稍后重试。');
      item.sending = true;
      try { await web('input', {channel: item.channel, data: message.data}); }
      finally {
        item.sending = false;
        if (item.pending) void sendInput(item);
      }
      emit('jarvis-result', {id: message.id, result: true});
    } catch (error) {
      emit('jarvis-result', {id: message.id, error: error.message});
    }
  }

  async function handle(message) {
    switch (message.action) {
      case 'load-config': return load();
      case 'jarvis-load-settings':
      case 'jarvis-save-settings':
      case 'jarvis-complete':
        return jarvis(message);
      case 'jarvis-dispatch': return dispatchJarvis(message);
      case 'sync-auth':
        if (message.mode === 'logout') {
          try {
            await web('logout', {});
            try { sessionStorage.removeItem('rdt-web-jarvis-key:' + account.username); } catch {}
            sessionStorage.removeItem(authKey);
            location.reload();
          } catch (error) {
            emit('sync-auth-result', {auth: true, success: false, message: error.message});
          }
        }
        return;
      case 'save-config': return save(message);
      case 'sync-now': return serialize(() => synchronize({force: true}));
      case 'connect': return connect(message);
      case 'close': return close(message);
      case 'input': {
        const item = connections.get(message.id);
        if (!item?.ready || item.ending) return;
        item.pending += message.data;
        return sendInput(item);
      }
      case 'resize': {
        const item = connections.get(message.id);
        if (item) resize(item, message);
        return;
      }
      case 'delete-host-profile':
        return serialize(() => request(hostPath(message.host_id), 'DELETE'));
      case 'session-sync':
        return serialize(() => request(sessionPath(message.host) + '/' + encodeURIComponent(message.id), message.method, message.item));
      case 'record-operation-log':
        return serialize(() => request('/operation-logs', 'POST', {...message.entry,
          host_id: canonical(message.entry.host_id), client: 'web'}));
      case 'sync-operation-logs': {
        const {logs} = await request('/operation-logs');
        return emit('operation-logs', {logs});
      }
      case 'browse-directories':
        try {
          await queue;
          const result = await web('browse', {host_id: canonical(message.host.id), path: message.path});
          return emit('browse-result', {...result, request_id: message.request_id});
        } catch (error) {
          return emit('browse-result', {error: error.message, request_id: message.request_id});
        }
      case 'upload-file':
      case 'upload-image':
        return sendFile(message);
      case 'read-clipboard-image':
        return readClipboard(message.id);
      case 'write-clipboard-text':
        return copyText(message.text);
      case 'admin-users':
        return emit('admin-users', await request('/admin/users'));
      case 'admin-user-save':
      case 'admin-user-delete':
        return updateUser(message);
    }
  }

  bridge.postMessage = message => {
    void handle(message).catch(error => emit('notice', {message: error.message}));
  };
  bridge.browser = true;
  (window.chrome ||= {}).webview = bridge;

  $('download-file').addEventListener('click', async () => {
    const host = config?.hosts?.find(item => item.id === canonical(config.current_host_id)) || config?.hosts?.[0];
    if (!host) return status('请先选择主机');
    const path = window.prompt('远端文件绝对路径（最大 20 MB）');
    if (!path) return;
    const button = $('download-file');
    button.disabled = true;
    try {
      status('正在下载远端文件…');
      const result = await web('download', {host_id: canonical(host.id), path: path.trim()});
      const raw = atob(result.data);
      const bytes = new Uint8Array(raw.length);
      for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
      const url = URL.createObjectURL(new Blob([bytes], {type: 'application/octet-stream'}));
      const link = document.createElement('a');
      link.href = url;
      link.download = result.file_name || 'download';
      link.click();
      setTimeout(() => URL.revokeObjectURL(url), 60_000);
      status(`已下载 ${result.file_name}（${result.size} 字节）`);
    } catch (error) {
      status('下载失败：' + error.message);
    } finally {
      button.disabled = false;
    }
  });

  $('web-login').addEventListener('cancel', event => event.preventDefault());
  $('web-login-form').addEventListener('submit', async event => {
    event.preventDefault();
    const form = event.currentTarget;
    const submit = form.querySelector('button');
    submit.disabled = true;
    const credentials = Object.fromEntries(new FormData(form));
    try {
      const profile = await request('/auth/login', 'POST', credentials);
      token = profile.access_token;
      sessionStorage.setItem(authKey, token);
      form.reset();
      await start(profile);
    } catch (error) {
      if (account) status(error.message);
      else showLogin(error.message);
    } finally {
      submit.disabled = false;
    }
  });

  if (location.pathname === '/web') history.replaceState(null, '', '/web/' + location.search + location.hash);
  window.addEventListener('online', () => emit('network-resume'));
  window.addEventListener('pagehide', event => {
    if (event.persisted || !token) return;
    const channels = [...connections.values()].map(item => item.channel).filter(Boolean);
    if (!channels.length) return;
    void fetch('/v1/web/detach', {method: 'POST', keepalive: true,
      headers: {'Authorization': 'Bearer ' + token, 'Content-Type': 'application/json'},
      body: JSON.stringify({channels}),
    }).catch(() => {});
  });
  setInterval(() => {
    if (!account || !config || document.hidden) return;
    if (config.auto_sync_enabled && !scheduledSync && Date.now() - lastSync >= 1000 * (config.sync_interval_seconds || 5)) {
      scheduledSync = true;
      void serialize(() => synchronize()).catch(error => status(error.message)).finally(() => {
        lastSync = Date.now();
        scheduledSync = false;
      });
    }
    collectIndicators();
  }, 1000);
})();
