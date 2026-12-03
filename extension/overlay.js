(() => {
  const host = document.createElement("steno-practice-overlay");
  const shadow = host.attachShadow({ mode: "open" });
  shadow.adoptedStyleSheets = [stenoStyles];

  function create(tag, className = "", label = "") {
    const element = document.createElement(tag);
    element.className = className;
    if (label) element.textContent = label;
    return element;
  }

  function button(label, accessibleName = label) {
    const control = create("button", "", label);
    control.type = "button";
    if (accessibleName !== label) {
      control.setAttribute("aria-label", accessibleName);
      control.title = accessibleName;
    }
    return control;
  }

  const launcher = button("Steno", "Open steno practice");
  launcher.className = "launcher";
  launcher.setAttribute("aria-controls", "steno-panel");
  launcher.setAttribute("aria-expanded", "false");

  const panel = create("section", "panel");
  panel.id = "steno-panel";
  panel.setAttribute("aria-label", "Steno practice");
  panel.hidden = true;

  const header = create("header");
  const actions = create("div", "actions");
  const fullscreenButton = button("⛶", "Enter fullscreen with steno");
  const move = button("⇆", "Move overlay to the left");
  const collapse = button("−", "Minimize steno practice");
  actions.append(fullscreenButton, move, collapse);
  header.append(create("strong", "", "Steno practice"), actions);

  const modes = create("div", "modes");
  modes.setAttribute("role", "group");
  modes.setAttribute("aria-label", "Input mode");
  const keyboardMode = button("QWERTY chords");
  const ploverMode = button("Plover text");
  modes.append(keyboardMode, ploverMode);

  const pad = create("div", "pad");
  pad.tabIndex = 0;
  pad.setAttribute("role", "group");
  pad.setAttribute("aria-label", "Steno chord input");
  pad.setAttribute("aria-describedby", "steno-pad-status");
  const padStatus = create("p", "pad-status", "Click here to capture chords");
  padStatus.id = "steno-pad-status";
  const keyboard = create("div");
  keyboard.setAttribute("aria-hidden", "true");
  const keyTiles = [];
  for (const row of stenoRows) {
    const rowElement = create("div", "key-row");
    for (const [key, label, ...codes] of row) {
      const tile = create("span", "key", key.replace("-", ""));
      tile.append(create("small", "", label));
      if (key === "#") tile.title = "Number bar (1–0, - or =)";
      rowElement.append(tile);
      keyTiles.push({ tile, codes });
    }
    keyboard.append(rowElement);
  }
  pad.append(padStatus, keyboard);

  const writingArea = create("textarea");
  writingArea.setAttribute("aria-label", "Plover practice text");
  writingArea.placeholder = "Click here and write with Plover…";
  writingArea.spellcheck = false;
  writingArea.autocapitalize = "off";

  const footer = create("footer");
  const fullscreenError = create("p", "hint", "Safari couldn’t switch fullscreen. Try again from the video tab.");
  fullscreenError.setAttribute("role", "status");
  fullscreenError.hidden = true;
  const output = create("div", "recent");
  output.setAttribute("aria-label", "Recent strokes, newest first");
  const announcement = create("span", "announcement");
  announcement.setAttribute("role", "status");
  const ploverHint = create("p", "hint", "Enable output in Plover to write here.");
  const clear = button("Clear");
  footer.append(output, ploverHint, clear);
  panel.append(header, modes, pad, writingArea, footer, fullscreenError, announcement);
  shadow.append(launcher, panel);

  const pressed = new Set();
  const stroke = new Set();
  const history = [];
  let mode = "keyboard";

  function updateKeyboard() {
    for (const { tile, codes } of keyTiles) {
      tile.toggleAttribute("data-active", codes.some(code => pressed.has(code)));
    }
  }

  function cancelStroke() {
    if (pressed.size === 0 && stroke.size === 0) return;
    pressed.clear();
    stroke.clear();
    updateKeyboard();
  }

  function updateOutput() {
    output.replaceChildren(...history.map(outline => create("span", "", outline)));
    if (history.length === 0) output.append(create("p", "empty", "Recent strokes appear here"));
    clear.disabled = mode === "keyboard" ? history.length === 0 : writingArea.value.length === 0;
  }

  function setMode(nextMode) {
    mode = nextMode;
    cancelStroke();
    const keyboardActive = mode === "keyboard";
    keyboardMode.setAttribute("aria-pressed", String(keyboardActive));
    ploverMode.setAttribute("aria-pressed", String(!keyboardActive));
    pad.hidden = output.hidden = !keyboardActive;
    writingArea.hidden = ploverHint.hidden = keyboardActive;
    announcement.textContent = "";
    updateOutput();
  }

  function focusInput() {
    (mode === "keyboard" ? pad : writingArea).focus({ preventScroll: true });
  }

  function setOpen(open) {
    launcher.hidden = open;
    launcher.setAttribute("aria-expanded", String(open));
    panel.hidden = !open;
    if (open) {
      focusInput();
    } else {
      cancelStroke();
      launcher.focus({ preventScroll: true });
    }
  }

  launcher.addEventListener("click", () => setOpen(true));
  collapse.addEventListener("click", () => setOpen(false));
  fullscreenButton.addEventListener("click", async () => {
    fullscreenError.hidden = true;
    try {
      if (document.fullscreenElement?.contains(host)) {
        await document.exitFullscreen();
      } else {
        await host.parentElement.requestFullscreen();
      }
      focusInput();
    } catch {
      fullscreenError.hidden = false;
    }
  });
  move.addEventListener("click", () => {
    host.dataset.side = host.dataset.side === "left" ? "right" : "left";
    const label = host.dataset.side === "left" ? "Move overlay to the right" : "Move overlay to the left";
    move.setAttribute("aria-label", label);
    move.title = label;
  });
  keyboardMode.addEventListener("click", () => {
    setMode("keyboard");
    focusInput();
  });
  ploverMode.addEventListener("click", () => {
    setMode("plover");
    focusInput();
  });
  pad.addEventListener("click", focusInput);
  pad.addEventListener("focus", () => {
    padStatus.textContent = "Chord together, then release all keys";
  });
  pad.addEventListener("blur", () => {
    cancelStroke();
    padStatus.textContent = "Click here to capture chords";
  });
  writingArea.addEventListener("input", () => {
    clear.disabled = writingArea.value.length === 0;
  });
  clear.addEventListener("click", () => {
    if (mode === "keyboard") {
      history.length = 0;
      announcement.textContent = "";
      cancelStroke();
    } else {
      writingArea.value = "";
    }
    focusInput();
    updateOutput();
  });

  function stopChordEvent(event) {
    event.preventDefault();
    event.stopImmediatePropagation();
  }

  window.addEventListener("keydown", event => {
    if (panel.hidden || shadow.activeElement !== pad || event.isComposing) return;
    if (event.metaKey || event.ctrlKey || event.altKey) {
      cancelStroke();
      return;
    }
    const key = stenoKeysByCode.get(event.code);
    if (!key) return;
    stopChordEvent(event);
    if (event.repeat) return;
    pressed.add(event.code);
    stroke.add(key);
    updateKeyboard();
  }, true);

  window.addEventListener("keyup", event => {
    if (shadow.activeElement !== pad || !stenoKeysByCode.has(event.code)) return;
    if (!pressed.has(event.code) && (event.metaKey || event.ctrlKey || event.altKey)) return;
    stopChordEvent(event);
    if (!pressed.delete(event.code)) return;
    updateKeyboard();
    if (pressed.size > 0) return;
    const outline = formatStenoStroke(stroke);
    stroke.clear();
    history.unshift(outline);
    if (history.length > 8) history.pop();
    announcement.textContent = outline;
    updateOutput();
  }, true);

  for (const type of ["keydown", "keyup", "keypress"]) {
    window.addEventListener(type, event => {
      if (shadow.activeElement === writingArea) event.stopImmediatePropagation();
    }, true);
  }

  // Keep player shortcuts and seek clicks from reacting to events inside the overlay.
  for (const type of ["pointerdown", "pointerup", "mousedown", "mouseup", "click", "dblclick", "keydown", "keyup", "keypress"]) {
    host.addEventListener(type, event => event.stopPropagation());
  }

  window.addEventListener("pointerdown", event => {
    const active = shadow.activeElement;
    if (active && !event.composedPath().includes(host)) active.blur();
  }, true);

  window.addEventListener("blur", cancelStroke);
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) cancelStroke();
  });

  let lastPath;
  let player;

  function isVideoPage(path) {
    return path === "/watch" || path.startsWith("/live/");
  }

  function syncPlayer() {
    lastPath = location.pathname;
    player = isVideoPage(lastPath) ? document.getElementById("movie_player") : null;
    const fullscreen = document.fullscreenElement;
    const parent = (!fullscreen || fullscreen.contains(player)) ? player : null;
    if (!parent) {
      host.remove();
    } else if (host.parentElement !== parent) {
      parent.append(host);
    }
    const label = fullscreen?.contains(host) ? "Exit fullscreen" : "Enter fullscreen with steno";
    fullscreenButton.setAttribute("aria-label", label);
    fullscreenButton.title = label;
  }

  // YouTube can swap its player without a page load. Wait for the replacement if needed.
  new MutationObserver(() => {
    const path = location.pathname;
    const needsPlayer = isVideoPage(path) && (!player?.isConnected || !host.isConnected);
    if (path !== lastPath || needsPlayer) syncPlayer();
  }).observe(document, { childList: true, subtree: true });
  document.addEventListener("yt-navigate-finish", syncPlayer);
  document.addEventListener("fullscreenchange", syncPlayer);
  setMode("keyboard");
  syncPlayer();
})();
