import abilityAccessCtrl, { PermissionRequestResult, Permissions } from '@ohos.abilityAccessCtrl';
import pasteboard from '@ohos.pasteboard';

const READ_PASTEBOARD_PERMISSION: Permissions = 'ohos.permission.READ_PASTEBOARD';

export interface TerminalClipboardReadResult {
  text: string;
  permissionGranted: boolean;
}

export async function writeTerminalClipboard(text: string): Promise<void> {
  try {
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    await pasteboard.getSystemPasteboard().setData(data);
  } catch (_) {
    return;
  }
}

/** Requests pasteboard access only after the user explicitly taps Paste or presses Ctrl+V. */
export async function readTerminalClipboard(component: Object): Promise<TerminalClipboardReadResult> {
  try {
    const context: Context = getContext(component);
    const permissions: Array<Permissions> = [READ_PASTEBOARD_PERMISSION];
    const result: PermissionRequestResult =
      await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, permissions);
    if (result.authResults.length === 0 || result.authResults[0] !== 0) {
      return { text: '', permissionGranted: false };
    }
    const data: pasteboard.PasteData = await pasteboard.getSystemPasteboard().getData();
    if (data.getRecordCount() === 0) return { text: '', permissionGranted: true };
    return { text: data.getRecord(0).plainText, permissionGranted: true };
  } catch (_) {
    return { text: '', permissionGranted: false };
  }
}
