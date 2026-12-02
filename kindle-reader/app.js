(function () {
  "use strict";

  var tokenKey = "rdt-kindle-reader-token";
  var usernameKey = "rdt-kindle-reader-user";
  var stateKey = "rdt-kindle-reader-state";
  var token = "";
  var username = "";
  var hosts = [];
  var sessions = [];
  var activeSessionId = "";
  var activeHostId = "";
  var connectionId = "";
  var pollTimer = null;
  var lastScreen = null;
  var connecting = false;

  var loginHead = document.getElementById("login-head");
  var loginPanel = document.getElementById("login-panel");
  var resumePanel = document.getElementById("resume-panel");
  var readerPanel = document.getElementById("reader-panel");
  var loginForm = document.getElementById("login-form");
  var loginMessage = document.getElementById("login-message");
  var readerMessage = document.getElementById("reader-message");
  var hostSelect = document.getElementById("host-select");
  var tabs = document.getElementById("session-tabs");
  var tabLeft = document.getElementById("tab-left");
  var tabRight = document.getElementById("tab-right");
  var terminalOutput = document.getElementById("terminal-output");
  var terminalInput = document.getElementById("terminal-input");

  function request(path, method, data) {
    var options = { method: method || "GET", headers: { "Accept": "application/json" } };
    if (token) options.headers.Authorization = "Bearer " + token;
    if (data !== undefined) {
      options.headers["Content-Type"] = "application/json";
      options.body = JSON.stringify(data);
    }
    options.cache = "no-store";
    return fetch(path, options).then(function (response) {
      return response.text().then(function (body) {
        var result = {};
        try { result = body ? JSON.parse(body) : {}; } catch (ignore) {}
        if (!response.ok) {
          var error = new Error(result.error || ("请求失败（" + response.status + "）"));
          error.status = response.status;
          throw error;
        }
        return result;
      });
    });
  }

  function showLogin(message) {
    loginHead.hidden = false;
    loginPanel.hidden = false;
    readerPanel.hidden = true;
    resumePanel.hidden = true;
    loginForm.hidden = false;
    var savedUsername = username;
    try { if (!savedUsername) savedUsername = localStorage.getItem(usernameKey) || ""; } catch (ignore) {}
    document.getElementById("username").value = savedUsername;
    document.getElementById("ssh-password").value = cachedSshPassword(savedUsername);
    loginMessage.textContent = message || "";
    loginMessage.hidden = !message;
  }

  function showResume(message) {
    loginHead.hidden = false;
    loginPanel.hidden = false;
    readerPanel.hidden = true;
    resumePanel.hidden = false;
    loginForm.hidden = true;
    document.getElementById("remembered-account").textContent = username;
    document.getElementById("resume-ssh-password").value = cachedSshPassword(username);
    loginMessage.textContent = message || "";
    loginMessage.hidden = !message;
  }

  function showReader() {
    loginHead.hidden = true;
    loginPanel.hidden = true;
    readerPanel.hidden = false;
  }

  function setMessage(target, text) {
    target.textContent = text || "";
    target.hidden = !text;
  }

  function savedState() {
    try { return JSON.parse(localStorage.getItem(stateKey) || "{}"); }
    catch (ignore) { return {}; }
  }

  function sshPasswordStorageKey(accountName) {
    return "rdt-kindle-ssh-password-" + String(accountName || "").toLowerCase();
  }

  function cachedSshPassword(accountName) {
    try { return sessionStorage.getItem(sshPasswordStorageKey(accountName)) || ""; }
    catch (ignore) { return ""; }
  }

  function rememberSshPassword(accountName, password) {
    if (!accountName || !password) return;
    try { sessionStorage.setItem(sshPasswordStorageKey(accountName), password); }
    catch (ignore) {}
  }

  function saveState() {
    try {
      localStorage.setItem(stateKey, JSON.stringify({
        username: username,
        host_id: activeHostId,
        session_id: activeSessionId,
        connection_id: connectionId
      }));
    } catch (ignore) {}
  }

  function stopConnection() {
    if (pollTimer) window.clearInterval(pollTimer);
    pollTimer = null;
    lastScreen = null;
    if (connectionId) {
      request("/v1/reader/disconnect", "POST", { id: connectionId }).catch(function () {});
      connectionId = "";
    }
    terminalOutput.textContent = "";
    saveState();
  }

  function updateTabArrows() {
    var overflow = tabs.scrollWidth > tabs.clientWidth + 2;
    tabLeft.hidden = !overflow || tabs.scrollLeft <= 1;
    tabRight.hidden = !overflow || tabs.scrollLeft + tabs.clientWidth >= tabs.scrollWidth - 2;
  }

  function moveTabRow(direction) {
    tabs.scrollLeft += direction * Math.max(70, Math.floor(tabs.clientWidth * 0.72));
    updateTabArrows();
  }

  function sessionTitle(item) {
    return item.display_name || [item.directory_name, item.agent_name].filter(Boolean).join(" · ") || "未命名会话";
  }

  function renderTabs() {
    tabs.innerHTML = "";
    if (!sessions.length) {
      terminalOutput.textContent = "此主机没有共享会话。";
      setMessage(readerMessage, "");
      updateTabArrows();
      return;
    }
    for (var i = 0; i < sessions.length; i += 1) {
      (function (item) {
        var button = document.createElement("button");
        button.type = "button";
        button.className = "session-tab";
        button.setAttribute("role", "tab");
        button.textContent = sessionTitle(item);
        button.setAttribute("aria-selected", item.id === activeSessionId ? "true" : "false");
        button.addEventListener("click", function () {
          if (activeSessionId === item.id) return;
          stopConnection();
          activeSessionId = item.id;
          saveState();
          renderCurrentSession();
          updateTabArrows();
        });
        tabs.appendChild(button);
      }(sessions[i]));
    }
    var selectedTab = null;
    for (var j = 0; j < tabs.children.length; j += 1) {
      if (tabs.children[j].getAttribute("aria-selected") === "true") selectedTab = tabs.children[j];
    }
    if (selectedTab) {
      var tabStart = selectedTab.offsetLeft;
      var tabEnd = tabStart + selectedTab.offsetWidth;
      if (tabStart < tabs.scrollLeft) tabs.scrollLeft = tabStart;
      else if (tabEnd > tabs.scrollLeft + tabs.clientWidth) tabs.scrollLeft = tabEnd - tabs.clientWidth;
    }
    updateTabArrows();
  }

  function renderCurrentSession() {
    renderTabs();
    terminalOutput.textContent = "正在连接会话…";
    setMessage(readerMessage, "");
    connectSession();
  }

  function loadSessions() {
    var host = hosts[hostSelect.selectedIndex];
    if (!host) {
      stopConnection();
      sessions = [];
      tabs.innerHTML = "";
      terminalOutput.textContent = "账号下没有可用主机。";
      return Promise.resolve();
    }
    if (activeHostId && activeHostId !== host.id) stopConnection();
    activeHostId = host.id;
    var previousSessionId = activeSessionId;
    setMessage(readerMessage, "");
    var path = "/v1/hosts/" + encodeURIComponent(host.id) + "/users/" + encodeURIComponent(host.username || "") + "/sessions";
    return request(path).then(function (data) {
      sessions = Array.isArray(data.sessions) ? data.sessions : [];
      var state = savedState();
      var selected = sessions.filter(function (item) { return item.id === previousSessionId; })[0];
      if (!selected && state.username === username && state.host_id === host.id) {
        selected = sessions.filter(function (item) { return item.id === state.session_id; })[0];
      }
      if (!selected) selected = sessions[0];
      activeSessionId = selected ? selected.id : "";
      if (previousSessionId && previousSessionId !== activeSessionId && connectionId) stopConnection();
      if (!connectionId && state.username === username && state.host_id === host.id && state.session_id === activeSessionId) {
        connectionId = state.connection_id || "";
      }
      saveState();
      renderTabs();
      if (selected) {
        if (connectionId) {
          pollScreen();
          startScreenPolling();
        }
        else renderCurrentSession();
      } else {
        terminalOutput.textContent = "此主机没有共享会话。";
      }
    }).catch(function (error) {
      sessions = [];
      setMessage(readerMessage, error.message || "读取共享实例失败");
    });
  }

  function loadHosts() {
    setMessage(readerMessage, "");
    return request("/v1/hosts").then(function (data) {
      hosts = (Array.isArray(data.hosts) ? data.hosts : []).filter(function (host) {
        return host && !host.deleted;
      });
      hosts.sort(function (a, b) {
        return String(a.name || "").localeCompare(String(b.name || ""));
      });
      hostSelect.innerHTML = "";
      for (var i = 0; i < hosts.length; i += 1) {
        var option = document.createElement("option");
        option.value = hosts[i].id;
        option.textContent = (hosts[i].name || hosts[i].id) + (hosts[i].username ? " · " + hosts[i].username : "");
        hostSelect.appendChild(option);
      }
      if (!hosts.length) {
        stopConnection();
        activeHostId = "";
        activeSessionId = "";
        tabs.innerHTML = "";
        terminalOutput.textContent = "账号下没有可用主机。";
        return;
      }
      var state = savedState();
      var preferredHostId = activeHostId || (state.username === username ? state.host_id : "");
      var preferredIndex = hosts.map(function (host) { return host.id; }).indexOf(preferredHostId);
      hostSelect.selectedIndex = preferredIndex >= 0 ? preferredIndex : 0;
      activeHostId = hosts[hostSelect.selectedIndex].id;
      return loadSessions();
    }).catch(function (error) {
      if (error.status === 401) {
        forgetToken();
        showLogin("登录已过期，请重新登录。");
        return;
      }
      setMessage(readerMessage, error.message || "读取主机列表失败");
    });
  }

  function forgetToken() {
    stopConnection();
    token = "";
    username = "";
    try {
      localStorage.removeItem(tokenKey);
      localStorage.removeItem(usernameKey);
    } catch (ignore) {}
  }

  function currentSession() {
    for (var i = 0; i < sessions.length; i += 1) {
      if (sessions[i].id === activeSessionId) return sessions[i];
    }
    return null;
  }

  function showScreen(screen) {
    var value = String(screen || "");
    if (value !== lastScreen) {
      terminalOutput.textContent = value || " ";
      terminalOutput.scrollTop = terminalOutput.scrollHeight;
      lastScreen = value;
    }
    setMessage(readerMessage, "");
  }

  function pollScreen() {
    if (!connectionId) {
      connectSession();
      return;
    }
    request("/v1/reader/screen?id=" + encodeURIComponent(connectionId)).then(function (data) {
      showScreen(data.screen);
    }).catch(function (error) {
      if (error.status === 410 || (error.status === 400 && error.message.indexOf("终端连接") >= 0)) {
        connectionId = "";
        saveState();
        connectSession();
      } else {
        setMessage(readerMessage, error.message || "读取终端画面失败");
      }
    });
  }

  function startScreenPolling() {
    if (!pollTimer) pollTimer = window.setInterval(pollScreen, 3000);
  }

  function connectSession() {
    if (connecting || connectionId) return;
    var host = hosts[hostSelect.selectedIndex];
    var session = currentSession();
    if (!host || !session) return;
    connecting = true;
    setMessage(readerMessage, "正在连接会话…");
    request("/v1/reader/connect", "POST", {
      host_id: host.id,
      session_id: session.id
    }).then(function (data) {
      connectionId = data.id;
      saveState();
      showScreen(data.screen);
    }).catch(function (error) {
      setMessage(readerMessage, error.message || "连接失败");
    }).then(function () {
      connecting = false;
      if (connectionId) startScreenPolling();
    });
  }

  function toggleFullscreen() {
    var nativeFullscreen = document.fullscreenElement === readerPanel || document.webkitFullscreenElement === readerPanel;
    var isFullscreen = nativeFullscreen || readerPanel.classList.contains("reader-fullscreen");
    if (isFullscreen) {
      if (document.fullscreenElement && document.exitFullscreen) {
        var exitResult = document.exitFullscreen();
        if (exitResult && exitResult.catch) exitResult.catch(function () {});
      } else if (document.webkitFullscreenElement && document.webkitExitFullscreen) {
        document.webkitExitFullscreen();
      }
      readerPanel.classList.remove("reader-fullscreen");
      document.getElementById("fullscreen-button").textContent = "全屏";
      return;
    }
    readerPanel.classList.add("reader-fullscreen");
    var requestFullscreen = readerPanel.requestFullscreen || readerPanel.webkitRequestFullscreen;
    if (requestFullscreen) {
      try {
        var result = requestFullscreen.call(readerPanel);
        if (result && result.catch) result.catch(function () {});
      } catch (ignore) {}
    }
    document.getElementById("fullscreen-button").textContent = "退出全屏";
  }

  loginForm.addEventListener("submit", function (event) {
    event.preventDefault();
    var userField = document.getElementById("username");
    var passwordField = document.getElementById("password");
    var sshPasswordField = document.getElementById("ssh-password");
    var sshPassword = sshPasswordField.value;
    setMessage(loginMessage, "正在登录…");
    request("/v1/auth/login", "POST", {
      username: userField.value,
      password: passwordField.value
    }).then(function (data) {
      token = data.access_token;
      username = data.username || userField.value;
      rememberSshPassword(username, sshPassword);
      try {
        localStorage.setItem(tokenKey, token);
        localStorage.setItem(usernameKey, username);
      } catch (ignore) {}
      passwordField.value = "";
      sshPasswordField.value = "";
      var credentialSaved = sshPassword ? request("/v1/reader/ssh-password", "POST", { password: sshPassword }).catch(function (error) {
        setMessage(loginMessage, error.message || "SSH 密码暂存失败");
      }) : Promise.resolve();
      return credentialSaved.then(function () {
        showReader();
        return loadHosts();
      });
    }).catch(function (error) {
      setMessage(loginMessage, error.message || "登录失败");
    });
  });

  document.getElementById("resume-button").addEventListener("click", function () {
    setMessage(loginMessage, "正在验证账号…");
    var resumeField = document.getElementById("resume-ssh-password");
    var resumePassword = resumeField.value || cachedSshPassword(username);
    rememberSshPassword(username, resumePassword);
    var saveCredential = resumePassword ? request("/v1/reader/ssh-password", "POST", { password: resumePassword }) : Promise.resolve();
    resumeField.value = "";
    saveCredential.then(function () { return request("/v1/auth/me"); }).then(function (data) {
      username = data.username || username;
      showReader();
      return loadHosts();
    }).catch(function (error) {
      if (error.status === 401) {
        token = "";
        try { localStorage.removeItem(tokenKey); } catch (ignore) {}
        showLogin("登录状态已过期，请重新登录。");
      } else {
        setMessage(loginMessage, error.message || "进入失败");
      }
    });
  });

  document.getElementById("change-login-button").addEventListener("click", function () {
    resumePanel.hidden = true;
    loginForm.hidden = false;
    document.getElementById("username").value = username;
    document.getElementById("ssh-password").value = cachedSshPassword(username);
    setMessage(loginMessage, "");
  });

  document.getElementById("username").addEventListener("change", function () {
    document.getElementById("ssh-password").value = cachedSshPassword(this.value);
  });

  hostSelect.addEventListener("change", function () {
    stopConnection();
    activeHostId = hosts[hostSelect.selectedIndex] ? hosts[hostSelect.selectedIndex].id : "";
    activeSessionId = "";
    saveState();
    loadSessions();
  });

  document.getElementById("refresh-button").addEventListener("click", function () {
    loadHosts();
  });

  tabLeft.addEventListener("click", function () { moveTabRow(-1); });
  tabRight.addEventListener("click", function () { moveTabRow(1); });
  tabs.addEventListener("scroll", updateTabArrows);
  window.addEventListener("resize", updateTabArrows);

  document.getElementById("fullscreen-button").addEventListener("click", toggleFullscreen);

  document.addEventListener("fullscreenchange", function () {
    var active = document.fullscreenElement === readerPanel || document.webkitFullscreenElement === readerPanel;
    document.getElementById("fullscreen-button").textContent = active ? "退出全屏" : "全屏";
  });

  document.addEventListener("webkitfullscreenchange", function () {
    var active = document.webkitFullscreenElement === readerPanel;
    document.getElementById("fullscreen-button").textContent = active ? "退出全屏" : "全屏";
  });

  document.getElementById("terminal-input-form").addEventListener("submit", function (event) {
    event.preventDefault();
    if (!terminalInput.value) return;
    if (!connectionId) {
      connectSession();
      return;
    }
    var text = terminalInput.value;
    request("/v1/reader/input", "POST", { id: connectionId, text: text, enter: true }).then(function () {
      terminalInput.value = "";
      window.setTimeout(pollScreen, 400);
    }).catch(function (error) {
      setMessage(readerMessage, error.message || "发送输入失败");
    });
  });

  terminalInput.addEventListener("keydown", function (event) {
    if (event.key === "Enter") {
      event.preventDefault();
      if (terminalInput.form.requestSubmit) terminalInput.form.requestSubmit();
      else terminalInput.form.dispatchEvent(new Event("submit", { cancelable: true, bubbles: true }));
    }
  });

  try {
    token = localStorage.getItem(tokenKey) || "";
    username = localStorage.getItem(usernameKey) || "";
  } catch (ignore) {}
  if (token) {
    var initialState = savedState();
    if (initialState.username === username) {
      activeHostId = initialState.host_id || "";
      activeSessionId = initialState.session_id || "";
    }
    showResume("");
  } else {
    showLogin("");
  }
}());
