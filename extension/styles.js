const stenoStyles = new CSSStyleSheet();
stenoStyles.replaceSync(`
  :host {
    all: initial;
    position: absolute;
    z-index: 2147483647;
    inset-block-start: 14px;
    inset-block-end: 46px;
    inset-inline-end: 14px;
    max-inline-size: calc(100% - 28px);
    pointer-events: none;
    color-scheme: dark;
    direction: ltr;
    font: 13px/1.4 system-ui, sans-serif;
    color: #f4f7f6;
    -webkit-font-smoothing: antialiased;
  }

  :host([data-side="left"]) {
    inset-inline: 14px auto;
  }

  *, *::before, *::after { box-sizing: border-box; }
  [hidden] { display: none !important; }
  button, textarea { font: inherit; color: inherit; }
  button {
    border: 1px solid #394743;
    border-radius: 7px;
    padding: 5px 9px;
    background: #222e2a;
    cursor: pointer;
  }
  button:hover { background: #31423b; }
  button:focus-visible, textarea:focus-visible {
    outline: 2px solid #97e9c2;
    outline-offset: 2px;
  }
  .launcher, .panel {
    pointer-events: auto;
    border: 1px solid #455851;
    background: rgb(19 28 26 / 96%);
    box-shadow: 0 5px 22px #0007;
  }
  .launcher {
    display: flex;
    align-items: center;
    gap: 7px;
    padding: 5px 11px;
    border-radius: 100px;
    font-weight: 650;
  }
  .launcher:hover { background: #23352d; }
  .launcher::before {
    content: "";
    width: 7px;
    height: 7px;
    border-radius: 100%;
    background: #97e9c2;
  }
  .panel {
    width: 340px;
    max-width: 100%;
    max-height: 100%;
    overflow: auto;
    overscroll-behavior: contain;
    padding: 11px;
    border-radius: 12px;
  }
  header, footer, .modes, .actions { display: flex; align-items: center; gap: 5px; }
  header, footer { justify-content: space-between; }
  header strong { font-size: 14px; font-weight: 650; }
  .actions button { min-width: 28px; min-height: 28px; padding: 2px 5px; font-size: 16px; }
  .modes {
    width: fit-content;
    padding: 2px;
    margin: 8px 0;
    border-radius: 8px;
    background: #0d1512;
  }
  .modes button {
    border: 0;
    background: transparent;
    color: #c0cbc6;
    padding: 4px 9px;
  }
  .modes button:hover { background: #22342b; }
  .modes [aria-pressed="true"] { background: #2c463a; color: #e3faee; }
  .pad, textarea {
    padding: 7px;
    border: 1px solid #394743;
    border-radius: 8px;
    background: #101714;
  }
  .pad { cursor: text; }
  .pad:focus, textarea:focus { outline: none; border-color: #97e9c2; }
  .pad:focus-visible, textarea:focus-visible { box-shadow: 0 0 0 1px #97e9c2; }
  .pad-status { margin: 0 0 6px; font-size: 12px; color: #b9c9c1; }
  .pad:focus .pad-status { color: #b3f0d0; }
  .key-row {
    display: grid;
    grid-auto-flow: column;
    grid-auto-columns: minmax(0, 1fr);
    gap: 3px;
    margin-top: 3px;
  }
  .key-row:last-child { width: 45%; margin-inline: auto; }
  .key {
    min-width: 0;
    padding: 2px 0;
    border: 1px solid #3c4a44;
    border-radius: 4px;
    background: #26332e;
    text-align: center;
    font: 650 12px/1.15 ui-monospace, monospace;
  }
  .key small {
    display: block;
    color: #b8c8bf;
    font-size: 9px;
    font-weight: 400;
    white-space: nowrap;
  }
  .key[data-active] { border-color: #97e9c2; background: #97e9c2; color: #102019; }
  .key[data-active] small { color: #243e31; }
  .key-row:first-child .key small { display: inline; margin-inline-start: 4px; }
  .recent {
    display: flex;
    align-items: center;
    gap: 4px;
    min-height: 23px;
    min-width: 0;
    overflow: hidden;
  }
  .recent span {
    flex: 0 0 auto;
    padding: 2px 5px;
    border-radius: 4px;
    background: #26332e;
    font: 12px/1.3 ui-monospace, monospace;
  }
  .recent span:first-child { color: #b3f0d0; }
  .hint, .empty { margin: 0; color: #b9c9c1; font-size: 11px; }
  .announcement {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
  }
  footer { margin-top: 7px; }
  footer button { flex: 0 0 auto; padding: 3px 7px; font-size: 11px; }
  footer button:disabled { cursor: default; opacity: 0.5; }
  textarea {
    display: block;
    width: 100%;
    height: 110px;
    resize: vertical;
    line-height: 1.5;
  }
  textarea::placeholder { color: #b9c9c1; }
`);
