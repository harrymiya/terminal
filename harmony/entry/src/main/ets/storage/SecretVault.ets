import { huks } from '@kit.UniversalKeystoreKit';
import cryptoFramework from '@ohos.security.cryptoFramework';
import util from '@ohos.util';
import { normalizeAccountName } from '../model/Models';

/** AES/GCM envelopes are bound to an account and secret name through authenticated data. */
export class SecretVault {
  private readonly keyAlias: string = 'remote.dev.terminal.harmony.secret.v1';
  private keyReady: Promise<void> | undefined = undefined;
  private readonly base64: util.Base64Helper = new util.Base64Helper();
  private readonly encoder: util.TextEncoder = new util.TextEncoder();
  private readonly decoder: util.TextDecoder = new util.TextDecoder('utf-8');

  async encrypt(account: string, key: string, plaintext: string): Promise<string> {
    await this.ensureKey();
    const nonce = (await cryptoFramework.createRandom().generateRandom(12)).data;
    const aad = this.encoder.encodeInto(`${normalizeAccountName(account)}\u0000${key}`);
    const properties = this.cipherProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT, nonce, aad);
    const options: huks.HuksOptions = { properties, inData: this.encoder.encodeInto(plaintext) };
    const handle = await huks.initSession(this.keyAlias, options);
    try {
      const result = await huks.finishSession(handle.handle, options);
      const encrypted = result.outData;
      if (encrypted === undefined) throw new Error('HUKS AES-GCM encryption returned no ciphertext');
      return `huks:v1:${this.base64.encodeToStringSync(nonce)}:${this.base64.encodeToStringSync(encrypted)}`;
    } catch (error) {
      await this.abort(handle.handle);
      throw new Error('HUKS AES-GCM encryption failed');
    }
  }

  async decrypt(account: string, key: string, envelope: string): Promise<string | undefined> {
    if (!envelope.startsWith('huks:v1:')) return undefined;
    const parts = envelope.split(':');
    if (parts.length !== 4) return undefined;
    const nonce = this.base64.decodeSync(parts[2]);
    const ciphertextAndTag = this.base64.decodeSync(parts[3]);
    if (nonce.length !== 12 || ciphertextAndTag.length < 16) return undefined;

    await this.ensureKey();
    const ciphertext = ciphertextAndTag.slice(0, ciphertextAndTag.length - 16);
    const tag = ciphertextAndTag.slice(ciphertextAndTag.length - 16);
    const aad = this.encoder.encodeInto(`${normalizeAccountName(account)}\u0000${key}`);
    const properties = this.cipherProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT, nonce, aad);
    properties.push({ tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: tag });
    const options: huks.HuksOptions = { properties, inData: ciphertext };
    const handle = await huks.initSession(this.keyAlias, options);
    try {
      const result = await huks.finishSession(handle.handle, options);
      if (result.outData === undefined) throw new Error('HUKS AES-GCM decryption returned no plaintext');
      return this.decoder.decodeToString(result.outData);
    } catch (error) {
      await this.abort(handle.handle);
      throw new Error('HUKS AES-GCM decryption failed');
    }
  }

  private async ensureKey(): Promise<void> {
    if (this.keyReady !== undefined) return this.keyReady;
    this.keyReady = (async (): Promise<void> => {
      const empty: huks.HuksOptions = { properties: [] };
      if (await huks.hasKeyItem(this.keyAlias, empty)) return;
      const properties: huks.HuksParam[] = [
        { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
        { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
        {
          tag: huks.HuksTag.HUKS_TAG_PURPOSE,
          value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT
        }
      ];
      await huks.generateKeyItem(this.keyAlias, { properties });
    })();
    try {
      await this.keyReady;
    } catch (error) {
      this.keyReady = undefined;
      throw new Error('HUKS secret key initialization failed');
    }
  }

  private cipherProperties(purpose: number, nonce: Uint8Array, aad: Uint8Array): huks.HuksParam[] {
    return [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: purpose },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
      { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce },
      { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: aad }
    ];
  }

  private async abort(handle: number): Promise<void> {
    try {
      await huks.abortSession(handle, { properties: [] });
    } catch (_) {
      // The HUKS operation may already have closed its session while returning an error.
    }
  }
}
