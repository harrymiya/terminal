export const MAX_UPLOAD_BYTES: number = 20 * 1024 * 1024;
export const MAX_TEXT_PREVIEW_BYTES: number = 5 * 1024 * 1024;
export const REMOTE_UPLOAD_DIRECTORY: string = '.remote-dev-terminal';

export function isAllowedUploadSize(sizeBytes: number): boolean {
  return Number.isFinite(sizeBytes) && sizeBytes > 0 && sizeBytes <= MAX_UPLOAD_BYTES;
}

export function cleanRemoteFileName(name: string): string {
  const segments: string[] = name.replace(/\\/g, '/').split('/');
  let clean: string = segments[segments.length - 1].replace(/[\u0000-\u001f\u007f]/g, '').trim();
  if (clean === '.' || clean === '..' || clean.length === 0) clean = 'upload.bin';
  return clean.slice(0, 240);
}

export function joinRemotePath(parent: string, child: string): string {
  const normalizedParent: string = parent.trim();
  const normalizedChild: string = child.trim().replace(/\\/g, '/');
  if (normalizedChild.startsWith('/')) return collapseRemotePath(normalizedChild);
  if (normalizedParent.length === 0) return collapseRemotePath(normalizedChild);
  return collapseRemotePath(`${normalizedParent.replace(/\/+$/g, '')}/${normalizedChild.replace(/^\/+/, '')}`);
}

export function uploadTargetPath(homePath: string, fileName: string): string {
  const home: string = homePath.trim();
  if (home.length === 0 || !home.startsWith('/')) throw new Error('无法确定远端用户目录');
  return joinRemotePath(joinRemotePath(home, REMOTE_UPLOAD_DIRECTORY), cleanRemoteFileName(fileName));
}

export function previewMimeType(name: string, sizeBytes: number): string {
  const extension: string = name.split('.').pop()?.toLowerCase() ?? '';
  if (['html', 'htm', 'svg'].includes(extension)) {
    return sizeBytes <= MAX_TEXT_PREVIEW_BYTES ? 'text/html' : '';
  }
  if (extension === 'pdf') return 'application/pdf';
  const imageTypes: Map<string, string> = new Map<string, string>([
    ['png', 'image/png'], ['jpg', 'image/jpeg'], ['jpeg', 'image/jpeg'], ['gif', 'image/gif'],
    ['webp', 'image/webp'], ['bmp', 'image/bmp']
  ]);
  const imageMime: string | undefined = imageTypes.get(extension);
  if (imageMime !== undefined) return imageMime;
  const textTypes: string[] = [
    'txt', 'log', 'md', 'markdown', 'json', 'xml', 'csv', 'tsv', 'yaml', 'yml', 'ini', 'conf',
    'properties', 'kt', 'java', 'py', 'js', 'ts', 'css', 'sh', 'toml', 'sql', 'gradle', 'kts',
    'c', 'h', 'cpp', 'hpp', 'rs', 'go', 'swift'
  ];
  if (textTypes.includes(extension)) return sizeBytes <= MAX_TEXT_PREVIEW_BYTES ? 'text/plain' : '';
  return '';
}

export function verifyDownloadedBytes(expectedBytes: number, actualBytes: number): void {
  if (actualBytes < 0 || (expectedBytes >= 0 && expectedBytes !== actualBytes)) {
    throw new Error(`下载文件长度校验失败：预期 ${expectedBytes} 字节，实际 ${actualBytes} 字节`);
  }
}

function collapseRemotePath(path: string): string {
  const rooted: boolean = path.startsWith('/');
  const parts: string[] = path.split('/');
  const output: string[] = [];
  for (const part of parts) {
    if (part.length === 0 || part === '.') continue;
    if (part === '..') {
      if (output.length > 0 && output[output.length - 1] !== '..') output.pop();
      else if (!rooted) output.push(part);
      continue;
    }
    output.push(part);
  }
  return `${rooted ? '/' : ''}${output.join('/')}` || (rooted ? '/' : '.');
}
