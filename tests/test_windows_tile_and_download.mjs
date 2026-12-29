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
assert.match(indexHtml, /id="download-dialog"/);
assert.match(mainJs, /action:\s*'download-remote-file'/);
assert.match(bundledAppJs, /download-remote-file/);
assert.match(mainWindowCs, /case "download-remote-file":/);
assert.match(mainWindowCs, /DownloadRemoteFileAsync/);

console.log('Windows tile layout and file download checks passed');
