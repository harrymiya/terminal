import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const layoutCss = fs.readFileSync(path.join(rootDir, 'windows/native/www/layout.css'), 'utf8');
const indexHtml = fs.readFileSync(path.join(rootDir, 'windows/native/www/index.html'), 'utf8');
const mainJs = fs.readFileSync(path.join(rootDir, 'windows/native/web/src/main.js'), 'utf8');
const bundledAppJs = fs.readFileSync(path.join(rootDir, 'windows/native/www/app.js'), 'utf8');
const mainWindowCs = fs.readFileSync(path.join(rootDir, 'windows/native/MainWindow.xaml.cs'), 'utf8');

// Tile mode: zero outer padding, zero gap between cards, and sharp card corners
assert.match(layoutCss, /\.terminal-grid\s*\{[^}]*padding:\s*0;[^}]*gap:\s*0;/s);
assert.match(layoutCss, /\.tile-splitter\s*\{[^}]*flex:\s*0 0 0;/s);
assert.match(layoutCss, /\.terminal-card\s*\{[^}]*border-radius:\s*0;/s);

// File download UI + native bridge
assert.match(indexHtml, /id="download-file"/);
assert.match(indexHtml, /id="toolbar-download-file"/);
assert.match(indexHtml, /id="download-dialog"/);
assert.match(mainJs, /action:\s*'download-remote-file'/);
assert.match(mainJs, /attachCustomKeyEventHandler/);
assert.match(mainJs, /event\.code === 'KeyC'/);
assert.match(mainJs, /event\.code === 'KeyV'/);
assert.match(mainJs, /pasteClipboardToTerminal/);
assert.match(mainJs, /applyUiScale\(100\)/);
assert.match(bundledAppJs, /download-remote-file/);
assert.match(bundledAppJs, /read-clipboard-text/);
assert.match(mainWindowCs, /case "download-remote-file":/);
assert.match(mainWindowCs, /DownloadRemoteFileAsync/);
assert.match(mainWindowCs, /case "read-clipboard-text":/);

// No 20MB file upload/download limit across platforms
assert.doesNotMatch(mainWindowCs, /20\s*\*\s*1024\s*\*\s*1024|20971520|28_000_000/);
assert.doesNotMatch(mainJs, /20\s*\*\s*1024\s*\*\s*1024/);
assert.doesNotMatch(indexHtml, /20\s*MB/);
assert.doesNotMatch(fs.readFileSync(path.join(rootDir, 'backend/web_terminal.py'), 'utf8'), /超过 20 MB/);
assert.doesNotMatch(fs.readFileSync(path.join(rootDir, 'omarchy/core.py'), 'utf8'), /超过 20 MB/);
assert.doesNotMatch(fs.readFileSync(path.join(rootDir, 'ubuntu/core.py'), 'utf8'), /超过 20 MB/);
assert.doesNotMatch(
  fs.readFileSync(path.join(rootDir, 'android/app/src/main/java/dev/remote/terminal/ssh/SshTerminalController.kt'), 'utf8'),
  /20\s*\*\s*1024\s*\*\s*1024/
);
assert.doesNotMatch(
  fs.readFileSync(path.join(rootDir, 'harmony/entry/src/main/ets/files/RemoteFilePolicy.ets'), 'utf8'),
  /sizeBytes <= MAX_UPLOAD_BYTES/
);

console.log('Windows tile layout and file download checks passed');
