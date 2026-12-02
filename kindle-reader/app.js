(function () {
  "use strict";

  var tokenKey = "rdt-kindle-reader-token";
  var usernameKey = "rdt-kindle-reader-user";
  var token = "";
  var username = "";
  var hosts = [];
  var sessions = [];
  var activeSessionId = "";
  var connectionId = "";
  var pollTimer = null;
  var lastScreen = null;

  var loginPanel = document.getElementById("login-panel");
  var readerPanel = document.getElementById("reader-panel");
  var loginForm = document.getElementById("login-form");
  var loginMessage = document.getElementById("login-message");
  var readerMessage = document.getElementById("reader-message");
  var accountLabel = document.getElementById("account-label");
  var logoutButton = document.getElementById("logout-button");
  var hostSelect = document.getElementById("host-select");
  var tabs = document.getElementById("session-tabs");
  var sessionView = document.getElementById("session-view");
  var connectPanel = document.getElementById("connect-panel");
  var connectedPanel = document.getElementById("connected-panel");
  var terminalOutput = document.getElementById("terminal-output");
  var connectionStatus = document.getElementById("connection-status");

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
    loginPanel.hidden = false;
    readerPanel.hidden = true;
    logoutButton.hidden = true;
    accountLabel.textContent = "登录账号后选择主机";
    loginMessage.textContent = message || "";
  }

  function showReader() {
    loginPanel.hidden = true;
    readerPanel.hidden = false;
    logoutButton.hidden = false;
    accountLabel.textContent = username ? "账号：" + username : "已登录";
  }

  function setMessage(target, text) {
    target.textContent = text || "";
  }

  function clearSessionView() {
    tabs.innerHTML = "";
    sessionView.hidden = true;
  }

  function stopConnection() {
    if (pollTimer) window.clearInterval(pollTimer);
    pollTimer = null;
    lastScreen = null;
    if (connectionId) {
      request("/v1/reader/disconnect", "POST", { id: connectionId }).catch(function () {});
      connectionId = "";
    }
    connectPanel.hidden = false;
    connectedPanel.hidden = true;
    terminalOutput.textContent = "";
  }

  function sessionTitle(item) {
    return item.display_name || [item.directory_name, item.agent_name].filter(Boolean).join(" · ") || "未命名会话";
  }

  function renderSession(item) {
    if (!item) {
      sessionView.hidden = true;
      return;
    }
    document.getElementById("session-title").textContent = sessionTitle(item);
    document.getElementById("session-directory").textContent = item.directory_path || "—";
    document.getElementById("session-agent").textContent = item.agent_name || item.agent_command || "—";
    document.getElementById("session-id").textContent = item.id || "—";
    sessionView.hidden = false;
    connectPanel.hidden = Boolean(connectionId);
    connectedPanel.hidden = !connectionId;
  }

  function renderTabs() {
    clearSessionView();
    if (!sessions.length) {
      setMessage(readerMessage, "此主机没有共享会话实例。");
      return;
    }
    setMessage(readerMessage, "共 " + sessions.length + " 个共享实例");
    for (var i = 0; i < sessions.length; i += 1) {
      (function (item) {
        var button = document.createElement("button");
        button.type = "button";
        button.className = "session-tab";
        button.setAttribute("role", "tab");
        button.textContent = sessionTitle(item);
        button.setAttribute("aria-selected", item.id === activeSessionId ? "true" : "false");
        button.addEventListener("click", function () {
          if (activeSessionId !== item.id) stopConnection();
          activeSessionId = item.id;
          renderTabs();
        });
        tabs.appendChild(button);
      }(sessions[i]));
    }
    var selected = null;
    for (var j = 0; j < sessions.length; j += 1) {
      if (sessions[j].id === activeSessionId) selected = sessions[j];
    }
    if (!selected) {
      selected = sessions[0];
      activeSessionId = selected.id;
      renderTabs();
      return;
    }
    renderSession(selected);
  }

  function loadSessions() {
    stopConnection();
    var host = hosts[hostSelect.selectedIndex];
    clearSessionView();
    if (!host) {
      sessions = [];
      setMessage(readerMessage, "账号下没有可用主机。");
      return Promise.resolve();
    }
    setMessage(readerMessage, "正在读取共享实例…");
    var path = "/v1/hosts/" + encodeURIComponent(host.id) + "/users/" + encodeURIComponent(host.username || "") + "/sessions";
    return request(path).then(function (data) {
      sessions = Array.isArray(data.sessions) ? data.sessions : [];
      activeSessionId = sessions.length ? sessions[0].id : "";
      renderTabs();
    }).catch(function (error) {
      sessions = [];
      clearSessionView();
      setMessage(readerMessage, error.message || "读取共享实例失败");
    });
  }

  function loadHosts() {
    setMessage(readerMessage, "正在读取主机…");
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
        clearSessionView();
        setMessage(readerMessage, "账号下没有可用主机。");
        return;
      }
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

  loginForm.addEventListener("submit", function (event) {
    event.preventDefault();
    var userField = document.getElementById("username");
    var passwordField = document.getElementById("password");
    setMessage(loginMessage, "正在登录…");
    request("/v1/auth/login", "POST", {
      username: userField.value,
      password: passwordField.value
    }).then(function (data) {
      token = data.access_token;
      username = data.username || userField.value;
      try {
        localStorage.setItem(tokenKey, token);
        localStorage.setItem(usernameKey, username);
      } catch (ignore) {}
      passwordField.value = "";
      showReader();
      return loadHosts();
    }).catch(function (error) {
      setMessage(loginMessage, error.message || "登录失败");
    });
  });

  hostSelect.addEventListener("change", loadSessions);
  document.getElementById("refresh-button").addEventListener("click", function () {
    loadHosts();
  });

  logoutButton.addEventListener("click", function () {
    stopConnection();
    request("/v1/auth/logout", "POST", {}).catch(function () {}).then(function () {
      forgetToken();
      sessions = [];
      hosts = [];
      showLogin("");
    });
  });

  function currentSession() {
    for (var i = 0; i < sessions.length; i += 1) {
      if (sessions[i].id === activeSessionId) return sessions[i];
    }
    return null;
  }

  function showScreen(screen) {
    var value = String(screen || "");
    if (value !== lastScreen) {
      terminalOutput.textContent = value || "（终端当前没有输出）";
      terminalOutput.scrollTop = terminalOutput.scrollHeight;
      lastScreen = value;
    }
    connectionStatus.textContent = "已连接 · 自动刷新 10 秒";
  }

  function pollScreen() {
    if (!connectionId) return;
    request("/v1/reader/screen?id=" + encodeURIComponent(connectionId)).then(function (data) {
      showScreen(data.screen);
    }).catch(function (error) {
      connectionStatus.textContent = error.message || "读取失败";
      if (error.status === 410) {
        stopConnection();
        readerMessage.textContent = "连接过期，请重新连接会话。";
      }
    });
  }

  document.getElementById("connect-form").addEventListener("submit", function (event) {
    event.preventDefault();
    var host = hosts[hostSelect.selectedIndex];
    var session = currentSession();
    if (!host || !session) return;
    var button = document.getElementById("connect-button");
    var passwordField = document.getElementById("ssh-password");
    button.disabled = true;
    setMessage(readerMessage, "正在连接 SSH 并读取 tmux 画面…");
    request("/v1/reader/connect", "POST", {
      host_id: host.id,
      session_id: session.id,
      ssh_password: passwordField.value
    }).then(function (data) {
      connectionId = data.id;
      passwordField.value = "";
      connectPanel.hidden = true;
      connectedPanel.hidden = false;
      showScreen(data.screen);
      setMessage(readerMessage, "已连接：" + sessionTitle(session));
      pollTimer = window.setInterval(pollScreen, 10000);
    }).catch(function (error) {
      setMessage(readerMessage, error.message || "连接失败");
    }).then(function () {
      button.disabled = false;
    });
  });

  document.getElementById("screen-refresh-button").addEventListener("click", pollScreen);

  document.getElementById("terminal-input-form").addEventListener("submit", function (event) {
    event.preventDefault();
    var field = document.getElementById("terminal-input");
    if (!connectionId || !field.value) return;
    var sentText = field.value;
    request("/v1/reader/input", "POST", { id: connectionId, text: sentText, enter: true }).then(function () {
      field.value = "";
      connectionStatus.textContent = "已发送";
      window.setTimeout(pollScreen, 500);
    }).catch(function (error) {
      connectionStatus.textContent = error.message || "发送失败";
    });
  });

  var keyButtons = document.querySelectorAll("[data-key]");
  for (var keyIndex = 0; keyIndex < keyButtons.length; keyIndex += 1) {
    keyButtons[keyIndex].addEventListener("click", function () {
      if (!connectionId) return;
      request("/v1/reader/input", "POST", { id: connectionId, key: this.getAttribute("data-key") }).then(function () {
        window.setTimeout(pollScreen, 500);
      }).catch(function (error) {
        connectionStatus.textContent = error.message || "发送按键失败";
      });
    });
  }

  try {
    token = localStorage.getItem(tokenKey) || "";
    username = localStorage.getItem(usernameKey) || "";
  } catch (ignore) {}
  if (token) {
    showReader();
    request("/v1/auth/me").then(function (data) {
      username = data.username || username;
      accountLabel.textContent = "账号：" + username;
      return loadHosts();
    }).catch(function () {
      forgetToken();
      showLogin("");
    });
  } else {
    showLogin("");
  }
}());
