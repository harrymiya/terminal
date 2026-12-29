import { describe, expect, it } from '@ohos/hypium';
import {
  MAX_UPLOAD_BYTES,
  cleanRemoteFileName,
  isAllowedUploadSize,
  joinRemotePath,
  previewMimeType,
  uploadTargetPath
} from '../../../main/ets/files/RemoteFilePolicy';

export default function remoteFilePolicyTest(): void {
  describe('Remote file workflow policy', () => {
    it('allows non-empty uploads of any size and rejects empty files', 0, () => {
      expect(isAllowedUploadSize(1)).assertTrue();
      expect(isAllowedUploadSize(MAX_UPLOAD_BYTES)).assertTrue();
      expect(isAllowedUploadSize(MAX_UPLOAD_BYTES + 1)).assertTrue();
      expect(isAllowedUploadSize(0)).assertFalse();
      expect(isAllowedUploadSize(-1)).assertFalse();
    });

    it('strips path separators and traversal names before upload', 0, () => {
      expect(cleanRemoteFileName('../../release.tar.gz')).assertEqual('release.tar.gz');
      expect(cleanRemoteFileName('\\folder\\image.png')).assertEqual('image.png');
      expect(cleanRemoteFileName('..')).assertEqual('upload.bin');
      expect(uploadTargetPath('/home/dev', 'image.png')).assertEqual('/home/dev/.remote-dev-terminal/image.png');
    });

    it('joins remote paths while treating home-relative and absolute paths safely', 0, () => {
      expect(joinRemotePath('/home/dev/', 'src')).assertEqual('/home/dev/src');
      expect(joinRemotePath('/', 'src')).assertEqual('/src');
      expect(joinRemotePath('~', 'src')).assertEqual('~/src');
    });

    it('recognizes image, text, HTML and PDF previews with the Android size limit', 0, () => {
      expect(previewMimeType('image.PNG', 1024)).assertEqual('image/png');
      expect(previewMimeType('README.md', 1024)).assertEqual('text/plain');
      expect(previewMimeType('index.html', 5 * 1024 * 1024)).assertEqual('text/html');
      expect(previewMimeType('index.html', 5 * 1024 * 1024 + 1)).assertEqual('');
      expect(previewMimeType('report.pdf', 30 * 1024 * 1024)).assertEqual('application/pdf');
      expect(previewMimeType('archive.zip', 100)).assertEqual('');
    });
  });
}
