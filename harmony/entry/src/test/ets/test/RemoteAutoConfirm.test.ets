import { describe, expect, it } from '@ohos/hypium';
import {
  remoteAutoConfirmMonitorReady,
  remoteInputDisposition,
  RemoteAutoConfirmReply
} from '../../../main/ets/settings/RemoteAutoConfirm';

export default function remoteAutoConfirmTest(): void {
  describe('Remote auto-confirm monitor', () => {
    it('requires a versioned running task monitor even when auto-confirm is disabled', 0, () => {
      const configured: RemoteAutoConfirmReply = {
        protocol_version: 1, ok: true, enabled: false, monitoring_enabled: true
      };
      const started: RemoteAutoConfirmReply = {
        protocol_version: 1, ok: true, status: 'running'
      };
      expect(remoteAutoConfirmMonitorReady(configured, started)).assertTrue();
      expect(remoteAutoConfirmMonitorReady(configured,
        { protocol_version: 1, ok: true, status: 'stopped' })).assertFalse();
      expect(remoteAutoConfirmMonitorReady(configured,
        { protocol_version: 2, ok: true, status: 'running' })).assertFalse();
    });

    it('blocks input while remote configuration is pending and leases it only after remote auto-confirm starts', 0, () => {
      expect(remoteInputDisposition(true, true, true)).assertEqual('block');
      expect(remoteInputDisposition(true, false, false)).assertEqual('block');
      expect(remoteInputDisposition(true, false, true)).assertEqual('lease');
      expect(remoteInputDisposition(false, false, true)).assertEqual('send');
    });
  });
}
