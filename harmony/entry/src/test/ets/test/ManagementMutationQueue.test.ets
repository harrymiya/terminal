import { describe, expect, it } from '@ohos/hypium';
import {
  emptyManagementSync,
  markAgentsDirty,
  markHostDeleted,
  markHostDirty,
  markWorkspaceDirty,
  remapPendingHostId
} from '../../../main/ets/sync/ManagementMutationQueue';

export default function managementQueueTest(): void {
  describe('Durable management sync queue', () => {
    it('keeps host upserts unique and cancels a pending delete', 0, () => {
      let queue = markHostDeleted(emptyManagementSync(), 'host-a');
      queue = markHostDirty(queue, 'host-a');
      queue = markHostDirty(queue, 'host-a');
      expect(queue.hostDeletes.length).assertEqual(0);
      expect(queue.hostUpserts.length).assertEqual(1);
    });

    it('deleting a host removes its pending edits and workspace mutations', 0, () => {
      let queue = markWorkspaceDirty(markHostDirty(emptyManagementSync(), 'host-a'), 'host-a');
      queue = markHostDeleted(queue, 'host-a');
      expect(queue.hostUpserts.length).assertEqual(0);
      expect(queue.workspaceHostIds.length).assertEqual(0);
      expect(queue.hostDeletes[0]).assertEqual('host-a');
    });

    it('remaps pending workspace and host edits after server canonicalization', 0, () => {
      let queue = markWorkspaceDirty(markHostDirty(emptyManagementSync(), 'old'), 'old');
      queue = remapPendingHostId(queue, 'old', 'canonical');
      expect(queue.hostUpserts[0]).assertEqual('canonical');
      expect(queue.workspaceHostIds[0]).assertEqual('canonical');
    });

    it('retains global agent edits until sync drains them', 0, () => {
      const queue = markAgentsDirty(emptyManagementSync());
      expect(queue.agentsDirty).assertTrue();
    });
  });
}
