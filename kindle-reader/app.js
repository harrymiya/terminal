(function () {
  "use strict";

  var tokenKey = "rdt-kindle-reader-token";
  var usernameKey = "rdt-kindle-reader-user";
  var stateKey = "rdt-kindle-reader-state";
  var refreshRateKey = "rdt-kindle-reader-refresh-rate";
  var inputVisibleKey = "rdt-kindle-reader-input-visible";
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
  var inputVisibleSwitch = document.getElementById("input-visible-switch");
  var hostSelect = document.getElementById("host-select");
  var sessionPicker = document.getElementById("session-picker");
  var sessionSelectButton = document.getElementById("session-select-button");
  var sessionSelectLabel = document.getElementById("session-select-label");
  var sessionOptions = document.getElementById("session-options");
  var terminalOutput = document.getElementById("terminal-output");
  var terminalScrollbar = document.getElementById("terminal-scrollbar");
  var terminalScrollThumb = document.getElementById("terminal-scroll-thumb");
  var terminalInputForm = document.getElementById("terminal-input-form");
  var terminalInput = document.getElementById("terminal-input");
  var draggingTerminalScrollbar = false;
  var terminalScrollbarDragOffset = 0;
  var pagingTerminalScreen = false;
  var terminalTouchStartY = null;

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
    } catch (ignore) {}
    var allowedRates = [1000, 2000, 5000, 10000, 20000, 30000, 60000, 120000, 300000, 600000];
    var parsedRate = Number(savedRate);
    refreshIntervalMs = allowedRates.indexOf(parsedRate) >= 0 ? parsedRate : 5000;
    refreshRateSelect.value = String(refreshIntervalMs);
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

  function closeSessionOptions(restoreFocus) {
    sessionOptions.hidden = true;
    sessionSelectButton.setAttribute("aria-expanded", "false");
    sessionPicker.classList.remove("is-open");
    if (restoreFocus) sessionSelectButton.focus();
  }

  function positionSessionOptions() {
    if (sessionOptions.hidden) return;
    var anchor = sessionPicker.getBoundingClientRect();
    var viewportWidth = Math.max(0, window.innerWidth - 32);
    var viewportHeight = Math.max(0, window.innerHeight - 16);
    sessionOptions.style.left = "-10000px";
    sessionOptions.style.top = "0px";
    sessionOptions.style.maxWidth = viewportWidth + "px";
    sessionOptions.style.maxHeight = Math.min(viewportHeight, Math.max(160, window.innerHeight * 0.65)) + "px";
    sessionOptions.style.width = "max-content";
    var menuWidth = Math.min(Math.max(anchor.width, sessionOptions.scrollWidth), viewportWidth);
    sessionOptions.style.width = menuWidth + "px";
    var left = Math.min(Math.max(16, anchor.right - menuWidth), window.innerWidth - menuWidth - 16);
    var maxHeight = Math.min(viewportHeight, Math.max(160, window.innerHeight * 0.65));
    var menuHeight = Math.min(sessionOptions.scrollHeight, maxHeight);
    var top = anchor.bottom + 4;
    if (top + menuHeight > window.innerHeight - 8) top = Math.max(8, anchor.top - menuHeight - 4);
    sessionOptions.style.left = left + "px";
    sessionOptions.style.top = top + "px";
  }

  function openSessionOptions() {
    if (sessionSelectButton.disabled) return;
    sessionOptions.hidden = false;
    sessionSelectButton.setAttribute("aria-expanded", "true");
    sessionPicker.classList.add("is-open");
    positionSessionOptions();
  }

  function renderSessionOptions() {
    var selected = currentSession();
    sessionOptions.innerHTML = "";
    sessionOptions.hidden = true;
    sessionSelectButton.disabled = !sessions.length;
    sessionSelectLabel.textContent = selected ? sessionTitle(selected) : "此主机没有共享会话";
    sessionSelectButton.title = selected ? sessionTitle(selected) : "此主机没有共享会话";
    sessionSelectButton.setAttribute("aria-label", selected ? "会话：" + sessionTitle(selected) : "选择会话");
    sessionSelectButton.setAttribute("aria-expanded", "false");
    sessionPicker.classList.remove("is-open");
    for (var i = 0; i < sessions.length; i += 1) {
      (function (item) {
        var option = document.createElement("button");
        var label = document.createElement("span");
        option.type = "button";
        option.className = "session-option";
        option.setAttribute("role", "option");
        option.setAttribute("aria-selected", item.id === activeSessionId ? "true" : "false");
        label.className = "session-option-label";
        label.textContent = sessionTitle(item);
        option.title = sessionTitle(item);
        option.appendChild(label);
        option.addEventListener("click", function () {
          closeSessionOptions(false);
          if (activeSessionId === item.id) return;
          stopConnection();
          activeSessionId = item.id;
          saveState();
          renderCurrentSession();
        });
        option.addEventListener("keydown", function (event) {
          var options = sessionOptions.querySelectorAll("[role='option']");
          var optionIndex = Array.prototype.indexOf.call(options, option);
          if (event.key === "ArrowDown" || event.key === "ArrowUp") {
            event.preventDefault();
            var nextIndex = event.key === "ArrowDown" ? Math.min(options.length - 1, optionIndex + 1) : Math.max(0, optionIndex - 1);
            options[nextIndex].focus();
          } else if (event.key === "Escape") {
            event.preventDefault();
            closeSessionOptions(true);
          }
        });
        sessionOptions.appendChild(option);
      }(sessions[i]));
    }
  }

  function renderCurrentSession() {
    renderSessionOptions();
    terminalOutput.textContent = "正在连接会话…";
    setMessage(readerMessage, "");
    connectSession();
  }

  function loadSessions() {
    var host = hosts[hostSelect.selectedIndex];
    if (!host) {
      stopConnection();
      sessions = [];
      renderSessionOptions();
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
        sessions = [];
        renderSessionOptions();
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
    var lines = String(screen || "").replace(/\r/g, "").split("\n");
    while (lines.length > 1 && /^[\t ]*$/.test(lines[lines.length - 1])) lines.pop();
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
      var trackRect = terminalScrollbar.getBoundingClientRect();
      var maxScrollTop = Math.max(0, terminalOutput.scrollHeight - terminalOutput.clientHeight);
      if (clientY <= trackRect.top + 2 && terminalOutput.scrollTop <= 0) pageTerminalScreen("page_up");
      else if (clientY >= trackRect.bottom - 2 && terminalOutput.scrollTop >= maxScrollTop) pageTerminalScreen("page_down");
    }
  }

  function endTerminalScrollbarDrag() {
    draggingTerminalScrollbar = false;
  }

  function pageTerminalScreen(direction) {
    if (!connectionId || pagingTerminalScreen) return;
    pagingTerminalScreen = true;
    request("/v1/reader/input", "POST", { id: connectionId, key: direction }).then(function () {
      window.setTimeout(pollScreen, 300);
    }).catch(function (error) {
      setMessage(readerMessage, error.message || "翻页失败");
    }).then(function () {
      window.setTimeout(function () { pagingTerminalScreen = false; }, 450);
    });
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
    if (!pollTimer) pollTimer = window.setInterval(pollScreen, refreshIntervalMs);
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

  inputVisibleSwitch.addEventListener("change", function () {
    showTerminalInput = inputVisibleSwitch.checked;
    terminalInputForm.hidden = !showTerminalInput;
    try { localStorage.setItem(inputVisibleKey, showTerminalInput ? "true" : "false"); } catch (ignore) {}
  });

  hostSelect.addEventListener("change", function () {
    stopConnection();
    activeHostId = hosts[hostSelect.selectedIndex] ? hosts[hostSelect.selectedIndex].id : "";
    activeSessionId = "";
    saveState();
    loadSessions();
  });

  document.getElementById("refresh-button").addEventListener("click", function () {
    // loadHosts refreshes the host selector, then reloads sessions for the active host.
    loadHosts();
  });

  sessionSelectButton.addEventListener("click", function () {
    if (sessionOptions.hidden) openSessionOptions();
    else closeSessionOptions(false);
  });
  sessionSelectButton.addEventListener("keydown", function (event) {
    if (event.key === "ArrowDown" && sessionOptions.hidden) {
      event.preventDefault();
      openSessionOptions();
      var firstOption = sessionOptions.querySelector("[role='option']");
      if (firstOption) firstOption.focus();
    }
  });
  document.addEventListener("click", function (event) {
    if (!sessionPicker.contains(event.target)) closeSessionOptions(false);
  });
  function handleReaderViewportChange() {
    updateReaderViewportHeight();
    positionSessionOptions();
    updateTerminalScrollbar();
  }
  window.addEventListener("resize", handleReaderViewportChange);
  if (window.visualViewport) window.visualViewport.addEventListener("resize", handleReaderViewportChange);
  terminalOutput.addEventListener("scroll", updateTerminalScrollbar);
  terminalOutput.addEventListener("wheel", function (event) {
    var maxScrollTop = Math.max(0, terminalOutput.scrollHeight - terminalOutput.clientHeight);
    if (event.deltaY < 0 && terminalOutput.scrollTop <= 0) {
      event.preventDefault();
      pageTerminalScreen("page_up");
    } else if (event.deltaY > 0 && terminalOutput.scrollTop >= maxScrollTop) {
      event.preventDefault();
      pageTerminalScreen("page_down");
    }
  }, { passive: false });
  terminalOutput.addEventListener("touchstart", function (event) {
    terminalTouchStartY = event.touches && event.touches.length ? event.touches[0].clientY : null;
  }, { passive: true });
  terminalOutput.addEventListener("touchend", function (event) {
    if (terminalTouchStartY === null || !event.changedTouches || !event.changedTouches.length) return;
    var movement = event.changedTouches[0].clientY - terminalTouchStartY;
    terminalTouchStartY = null;
    var maxScrollTop = Math.max(0, terminalOutput.scrollHeight - terminalOutput.clientHeight);
    if (movement > 48 && terminalOutput.scrollTop <= 0) pageTerminalScreen("page_up");
    else if (movement < -48 && terminalOutput.scrollTop >= maxScrollTop) pageTerminalScreen("page_down");
  }, { passive: true });
  terminalScrollbar.addEventListener("keydown", function (event) {
    var step = event.shiftKey ? terminalOutput.clientHeight : 40;
    var maxScrollTop = Math.max(0, terminalOutput.scrollHeight - terminalOutput.clientHeight);
    if (event.key === "ArrowDown") terminalOutput.scrollTop += step;
    else if (event.key === "ArrowUp") terminalOutput.scrollTop -= step;
    else if (event.key === "PageDown") {
      if (terminalOutput.scrollTop >= maxScrollTop) pageTerminalScreen("page_down");
      else terminalOutput.scrollTop += terminalOutput.clientHeight;
    }
    else if (event.key === "PageUp") {
      if (terminalOutput.scrollTop <= 0) pageTerminalScreen("page_up");
      else terminalOutput.scrollTop -= terminalOutput.clientHeight;
    }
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
