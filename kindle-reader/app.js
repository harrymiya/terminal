(function () {
  "use strict";

  var tokenKey = "rdt-kindle-reader-token";
  var usernameKey = "rdt-kindle-reader-user";
  var stateKey = "rdt-kindle-reader-state";
  var refreshRateKey = "rdt-kindle-reader-refresh-rate";
  var inputVisibleKey = "rdt-kindle-reader-input-visible";
  var historyLimitKey = "rdt-kindle-reader-history-limit";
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
  var refreshIntervalMs = 5000;
  var historyLimit = 200;
  var historyLimits = [50, 100, 200, 300, 400, 500, 600];
  var showTerminalInput = true;
  var settingsReturnToResume = false;

  var loginHead = document.getElementById("login-head");
  var loginPanel = document.getElementById("login-panel");
  var settingsPanel = document.getElementById("reader-settings-panel");
  var resumePanel = document.getElementById("resume-panel");
  var readerPanel = document.getElementById("reader-panel");
  var loginForm = document.getElementById("login-form");
  var loginMessage = document.getElementById("login-message");
  var readerMessage = document.getElementById("reader-message");
  var refreshRateSelect = document.getElementById("refresh-rate-select");
  var historyLimitSelect = document.getElementById("history-limit-select");
  var inputVisibleSwitch = document.getElementById("input-visible-switch");
  var terminalOutput = document.getElementById("terminal-output");
  var terminalScrollbar = document.getElementById("terminal-scrollbar");
  var terminalScrollThumb = document.getElementById("terminal-scroll-thumb");
  var terminalInputForm = document.getElementById("terminal-input-form");
  var terminalInput = document.getElementById("terminal-input");
  var draggingTerminalScrollbar = false;
  var terminalScrollbarDragOffset = 0;

  function updateReaderViewportHeight() {
    var viewportHeight = window.visualViewport ? window.visualViewport.height : window.innerHeight;
    if (viewportHeight > 0) {
      document.documentElement.style.setProperty("--reader-viewport-height", Math.round(viewportHeight) + "px");
    }
  }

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
    document.body.classList.remove("reader-active");
    loginHead.hidden = false;
    loginPanel.hidden = false;
    settingsPanel.hidden = true;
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
    document.body.classList.remove("reader-active");
    loginHead.hidden = false;
    loginPanel.hidden = false;
    settingsPanel.hidden = true;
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
    settingsPanel.hidden = true;
    document.body.classList.add("reader-active");
    readerPanel.hidden = false;
  }

  function openSettings() {
    settingsReturnToResume = !resumePanel.hidden;
    document.body.classList.remove("reader-active");
    loginHead.hidden = true;
    loginPanel.hidden = true;
    readerPanel.hidden = true;
    settingsPanel.hidden = false;
  }

  function closeSettings() {
    settingsPanel.hidden = true;
    loginHead.hidden = false;
    loginPanel.hidden = false;
    readerPanel.hidden = true;
    document.body.classList.remove("reader-active");
    resumePanel.hidden = !settingsReturnToResume;
    loginForm.hidden = settingsReturnToResume;
  }

  function restoreReaderSettings() {
    var savedRate = "";
    var savedInputVisibility = "";
    try {
      savedRate = localStorage.getItem(refreshRateKey) || "";
      savedInputVisibility = localStorage.getItem(inputVisibleKey) || "";
      var savedLimit = Number(localStorage.getItem(historyLimitKey));
      if (historyLimits.indexOf(savedLimit) >= 0) historyLimit = savedLimit;
    } catch (ignore) {}
    var allowedRates = [1000, 2000, 5000, 10000, 20000, 30000, 60000, 120000, 300000, 600000];
    var parsedRate = Number(savedRate);
    refreshIntervalMs = allowedRates.indexOf(parsedRate) >= 0 ? parsedRate : 5000;
    refreshRateSelect.value = String(refreshIntervalMs);
    historyLimitSelect.value = String(historyLimit);
    showTerminalInput = savedInputVisibility !== "false";
    inputVisibleSwitch.checked = showTerminalInput;
    terminalInputForm.hidden = !showTerminalInput;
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

  function sessionTitle(item) {
    return item.display_name || [item.directory_name, item.agent_name].filter(Boolean).join(" · ") || "未命名会话";
  }

  function createReaderPicker(id, emptyTitle, itemTitle, selectItem) {
    var picker = document.getElementById(id);
    var button = picker.querySelector(".reader-picker-button");
    var buttonLabel = picker.querySelector(".reader-picker-label");
    var menu = picker.querySelector(".reader-picker-options");
    var name = menu.getAttribute("aria-label");

    function close(restoreFocus) {
      menu.hidden = true;
      button.setAttribute("aria-expanded", "false");
      if (restoreFocus) button.focus();
    }

    function position() {
      if (menu.hidden) return;
      var anchor = picker.getBoundingClientRect();
      var viewportWidth = Math.max(0, window.innerWidth - 32);
      var viewportHeight = Math.max(0, window.innerHeight - 16);
      var maxHeight = Math.min(viewportHeight, Math.max(160, window.innerHeight * 0.65));
      menu.style.left = "-10000px";
      menu.style.top = "0px";
      menu.style.maxWidth = viewportWidth + "px";
      menu.style.maxHeight = maxHeight + "px";
      menu.style.width = "max-content";
      var menuWidth = Math.min(Math.max(anchor.width, menu.scrollWidth), viewportWidth);
      menu.style.width = menuWidth + "px";
      var left = Math.min(Math.max(16, anchor.right - menuWidth), window.innerWidth - menuWidth - 16);
      var menuHeight = Math.min(menu.scrollHeight, maxHeight);
      var top = anchor.bottom + 4;
      if (top + menuHeight > window.innerHeight - 8) top = Math.max(8, anchor.top - menuHeight - 4);
      menu.style.left = left + "px";
      menu.style.top = top + "px";
    }

    function open() {
      if (button.disabled) return;
      menu.hidden = false;
      button.setAttribute("aria-expanded", "true");
      position();
    }

    function render(items, selected) {
      close(false);
      menu.innerHTML = "";
      button.disabled = !items.length;
      var title = selected ? itemTitle(selected) : emptyTitle;
      buttonLabel.textContent = title;
      button.title = title;
      button.setAttribute("aria-label", selected ? name + "：" + title : "选择" + name);
      items.forEach(function (item) {
        var option = document.createElement("button");
        var label = document.createElement("span");
        option.type = "button";
        option.className = "reader-picker-option";
        option.setAttribute("role", "option");
        option.setAttribute("aria-selected", item === selected ? "true" : "false");
        label.className = "reader-picker-option-label";
        label.textContent = itemTitle(item);
        option.title = label.textContent;
        option.appendChild(label);
        option.addEventListener("click", function () {
          close(true);
          if (item !== selected) selectItem(item);
        });
        option.addEventListener("keydown", function (event) {
          var options = menu.querySelectorAll("[role='option']");
          var optionIndex = Array.prototype.indexOf.call(options, option);
          if (event.key === "ArrowDown" || event.key === "ArrowUp") {
            event.preventDefault();
            var nextIndex = event.key === "ArrowDown" ? Math.min(options.length - 1, optionIndex + 1) : Math.max(0, optionIndex - 1);
            options[nextIndex].focus();
          } else if (event.key === "Escape") {
            event.preventDefault();
            close(true);
          }
        });
        menu.appendChild(option);
      });
    }

    button.addEventListener("click", function () {
      if (menu.hidden) open();
      else close(false);
    });
    button.addEventListener("keydown", function (event) {
      if (event.key === "ArrowDown" && menu.hidden) {
        event.preventDefault();
        open();
        var firstOption = menu.querySelector("[role='option']");
        if (firstOption) firstOption.focus();
      } else if (event.key === "Escape" && !menu.hidden) {
        event.preventDefault();
        close(true);
      }
    });
    document.addEventListener("click", function (event) {
      if (!picker.contains(event.target)) close(false);
    });

    return { render: render, position: position };
  }

  function renderSessionOptions() {
    sessionPicker.render(sessions, currentSession());
  }

  function currentHost() {
    return hosts.filter(function (host) { return host.id === activeHostId; })[0];
  }

  function renderCurrentSession() {
    renderSessionOptions();
    terminalOutput.textContent = "正在连接会话…";
    setMessage(readerMessage, "");
    connectSession();
  }

  function loadSessions() {
    var host = currentHost();
    if (!host) return Promise.resolve();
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
      renderSessionOptions();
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
      activeSessionId = "";
      renderSessionOptions();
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
      if (!hosts.length) {
        hostPicker.render(hosts);
        stopConnection();
        activeHostId = "";
        activeSessionId = "";
        sessions = [];
        renderSessionOptions();
        terminalOutput.textContent = "账号下没有可用主机。";
        return;
      }
      var state = savedState();
      var preferredHostId = activeHostId || (state.username === username ? state.host_id : "");
      var host = hosts.filter(function (item) { return item.id === preferredHostId; })[0] || hosts[0];
      activeHostId = host.id;
      hostPicker.render(hosts, host);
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

  function outputLines(text) {
    var lines = String(text || "").replace(/\r/g, "").split("\n");
    while (lines.length && /^[\t ]*$/.test(lines[lines.length - 1])) lines.pop();
    return lines;
  }

  function showScreen(data) {
    var lines = outputLines(data.screen).slice(-historyLimit);
    var historyRoom = historyLimit - lines.length - (lines.length ? 1 : 0);
    if (data.history && historyRoom > 0) {
      var history = outputLines(data.history).slice(-historyRoom);
      if (history.length) {
        if (lines.length) history.push("── 实时终端 ──");
        lines = history.concat(lines);
      }
    }
    var value = lines.join("\n");
    if (value !== lastScreen) {
      var distanceFromBottom = terminalOutput.scrollHeight - terminalOutput.scrollTop - terminalOutput.clientHeight;
      var wasAtBottom = distanceFromBottom <= 16;
      var previousScrollTop = terminalOutput.scrollTop;
      terminalOutput.textContent = value || " ";
      if (wasAtBottom) terminalOutput.scrollTop = terminalOutput.scrollHeight;
      else terminalOutput.scrollTop = Math.min(previousScrollTop, terminalOutput.scrollHeight - terminalOutput.clientHeight);
      lastScreen = value;
      updateTerminalScrollbar();
    }
    setMessage(readerMessage, "");
  }

  function updateTerminalScrollbar() {
    var trackHeight = terminalScrollbar.clientHeight;
    var viewportHeight = terminalOutput.clientHeight;
    if (!trackHeight || !viewportHeight) return;
    var contentHeight = Math.max(terminalOutput.scrollHeight, viewportHeight);
    var maxScrollTop = Math.max(0, contentHeight - viewportHeight);
    var thumbHeight = maxScrollTop ? Math.max(38, trackHeight * viewportHeight / contentHeight) : trackHeight;
    thumbHeight = Math.min(trackHeight, thumbHeight);
    var thumbTravel = Math.max(0, trackHeight - thumbHeight);
    var thumbTop = maxScrollTop ? thumbTravel * terminalOutput.scrollTop / maxScrollTop : 0;
    terminalScrollThumb.style.height = thumbHeight + "px";
    terminalScrollThumb.style.top = thumbTop + "px";
    terminalScrollbar.setAttribute("aria-valuenow", String(maxScrollTop ? Math.round(100 * terminalOutput.scrollTop / maxScrollTop) : 100));
  }

  function setTerminalScrollFromPointer(clientY, dragOffset) {
    var trackRect = terminalScrollbar.getBoundingClientRect();
    var trackHeight = terminalScrollbar.clientHeight;
    var thumbHeight = terminalScrollThumb.offsetHeight;
    var maxScrollTop = Math.max(0, terminalOutput.scrollHeight - terminalOutput.clientHeight);
    var thumbTravel = Math.max(0, trackHeight - thumbHeight);
    if (!maxScrollTop || !thumbTravel) return;
    var thumbTop = Math.min(thumbTravel, Math.max(0, clientY - trackRect.top - dragOffset));
    terminalOutput.scrollTop = maxScrollTop * thumbTop / thumbTravel;
    updateTerminalScrollbar();
  }

  function eventClientY(event) {
    if (event.touches && event.touches.length) return event.touches[0].clientY;
    if (event.changedTouches && event.changedTouches.length) return event.changedTouches[0].clientY;
    return event.clientY;
  }

  function beginTerminalScrollbarDrag(event) {
    var clientY = eventClientY(event);
    if (typeof clientY !== "number") return;
    event.preventDefault();
    var thumbRect = terminalScrollThumb.getBoundingClientRect();
    terminalScrollbarDragOffset = terminalScrollThumb.contains(event.target) ? clientY - thumbRect.top : thumbRect.height / 2;
    draggingTerminalScrollbar = true;
    setTerminalScrollFromPointer(clientY, terminalScrollbarDragOffset);
    if (event.pointerId !== undefined && terminalScrollbar.setPointerCapture) {
      try { terminalScrollbar.setPointerCapture(event.pointerId); } catch (ignore) {}
    }
  }

  function moveTerminalScrollbarDrag(event) {
    if (!draggingTerminalScrollbar) return;
    var clientY = eventClientY(event);
    if (typeof clientY === "number") {
      if (event.cancelable) event.preventDefault();
      setTerminalScrollFromPointer(clientY, terminalScrollbarDragOffset);
    }
  }

  function endTerminalScrollbarDrag() {
    draggingTerminalScrollbar = false;
  }

  function pollScreen() {
    if (!connectionId) {
      connectSession();
      return;
    }
    request("/v1/reader/screen?id=" + encodeURIComponent(connectionId)).then(function (data) {
      showScreen(data);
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
    if (!pollTimer) pollTimer = window.setInterval(pollScreen, refreshIntervalMs);
  }

  function connectSession() {
    if (connecting || connectionId) return;
    var host = currentHost();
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
      showScreen(data);
    }).catch(function (error) {
      setMessage(readerMessage, error.message || "连接失败");
    }).then(function () {
      connecting = false;
      if (connectionId) startScreenPolling();
    });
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

  document.getElementById("open-settings-button").addEventListener("click", openSettings);
  document.getElementById("settings-back-button").addEventListener("click", closeSettings);

  refreshRateSelect.addEventListener("change", function () {
    var selectedRate = Number(refreshRateSelect.value);
    if (!selectedRate) return;
    refreshIntervalMs = selectedRate;
    try { localStorage.setItem(refreshRateKey, String(refreshIntervalMs)); } catch (ignore) {}
    if (pollTimer) {
      window.clearInterval(pollTimer);
      pollTimer = null;
      startScreenPolling();
    }
  });

  historyLimitSelect.addEventListener("change", function () {
    var selectedLimit = Number(historyLimitSelect.value);
    if (historyLimits.indexOf(selectedLimit) < 0) return;
    historyLimit = selectedLimit;
    try { localStorage.setItem(historyLimitKey, String(historyLimit)); } catch (ignore) {}
  });

  inputVisibleSwitch.addEventListener("change", function () {
    showTerminalInput = inputVisibleSwitch.checked;
    terminalInputForm.hidden = !showTerminalInput;
    try { localStorage.setItem(inputVisibleKey, showTerminalInput ? "true" : "false"); } catch (ignore) {}
  });

  var hostPicker = createReaderPicker("host-picker", "没有可用主机", function (host) {
    return host.name || host.id;
  }, function (host) {
    stopConnection();
    activeHostId = host.id;
    activeSessionId = "";
    hostPicker.render(hosts, host);
    saveState();
    loadSessions();
  });

  var sessionPicker = createReaderPicker("session-picker", "此主机没有共享会话", sessionTitle, function (session) {
    stopConnection();
    activeSessionId = session.id;
    saveState();
    renderCurrentSession();
  });

  document.getElementById("refresh-button").addEventListener("click", function () {
    // loadHosts refreshes the host selector, then reloads sessions for the active host.
    loadHosts();
  });

  function handleReaderViewportChange() {
    updateReaderViewportHeight();
    hostPicker.position();
    sessionPicker.position();
    updateTerminalScrollbar();
  }
  window.addEventListener("resize", handleReaderViewportChange);
  if (window.visualViewport) window.visualViewport.addEventListener("resize", handleReaderViewportChange);
  terminalOutput.addEventListener("scroll", updateTerminalScrollbar);
  terminalScrollbar.addEventListener("keydown", function (event) {
    var step = event.shiftKey ? terminalOutput.clientHeight : 40;
    if (event.key === "ArrowDown") terminalOutput.scrollTop += step;
    else if (event.key === "ArrowUp") terminalOutput.scrollTop -= step;
    else if (event.key === "PageDown") terminalOutput.scrollTop += terminalOutput.clientHeight;
    else if (event.key === "PageUp") terminalOutput.scrollTop -= terminalOutput.clientHeight;
    else if (event.key === "Home") terminalOutput.scrollTop = 0;
    else if (event.key === "End") terminalOutput.scrollTop = terminalOutput.scrollHeight;
    else return;
    event.preventDefault();
    updateTerminalScrollbar();
  });

  if (window.PointerEvent) {
    terminalScrollbar.addEventListener("pointerdown", beginTerminalScrollbarDrag);
    window.addEventListener("pointermove", moveTerminalScrollbarDrag);
    window.addEventListener("pointerup", endTerminalScrollbarDrag);
    window.addEventListener("pointercancel", endTerminalScrollbarDrag);
  } else {
    terminalScrollbar.addEventListener("mousedown", beginTerminalScrollbarDrag);
    window.addEventListener("mousemove", moveTerminalScrollbarDrag);
    window.addEventListener("mouseup", endTerminalScrollbarDrag);
    terminalScrollbar.addEventListener("touchstart", beginTerminalScrollbarDrag, { passive: false });
    window.addEventListener("touchmove", moveTerminalScrollbarDrag, { passive: false });
    window.addEventListener("touchend", endTerminalScrollbarDrag);
    window.addEventListener("touchcancel", endTerminalScrollbarDrag);
  }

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

  updateReaderViewportHeight();
  restoreReaderSettings();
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
