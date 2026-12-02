(function () {
  "use strict";

  var tokenKey = "rdt-kindle-reader-token";
  var usernameKey = "rdt-kindle-reader-user";
  var token = "";
  var username = "";
  var hosts = [];
  var sessions = [];
  var activeSessionId = "";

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

  function request(path, method, data) {
    var options = { method: method || "GET", headers: { "Accept": "application/json" } };
    if (token) options.headers.Authorization = "Bearer " + token;
    if (data !== undefined) {
      options.headers["Content-Type"] = "application/json";
      options.body = JSON.stringify(data);
    }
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
    activeSessionId = "";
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
    request("/v1/auth/logout", "POST", {}).catch(function () {}).then(function () {
      forgetToken();
      sessions = [];
      hosts = [];
      showLogin("");
    });
  });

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
