import sshbridge from 'libsshbridge.so';
import { LocalStore } from '../storage/LocalStore';
import { HostKeyStore } from './HostKeyStore';

export interface SshConnectOptions {
  address: string;
  port: number;
  username: string;
  password?: string;
  publicKey?: string;
  privateKey?: string;
  privateKeyPassphrase?: string;
  timeoutMs?: number;
}

export interface HostKeyChallenge {
  address: string;
  port: number;
  fingerprint: string;
}

export type HostKeyApproval = (challenge: HostKeyChallenge) => Promise<boolean>;

export interface CommandExecResult {
  exitCode: number;
  stdout: string;
  stderr: string;
  timedOut: boolean;
}

export interface RemoteFileEntry {
  name: string;
  longName: string;
  size: number;
  modifiedAt: number;
  permissions: number;
  directory: boolean;
  symbolicLink: boolean;
}

export interface RemoteFileListing {
  path: string;
  entries: RemoteFileEntry[];
}

export interface SshKeyPair {
  privateKey: string;
  publicKey: string;
}

interface SshNativeError extends Error {
  code?: string;
}

/** ArkTS facade: native SSH always checks a server key before sending credentials. */
export class SshNative {
  private readonly hostKeys: HostKeyStore;
  private readonly pendingApprovals: Map<string, Promise<void>> = new Map<string, Promise<void>>();

  constructor(store: LocalStore) {
    this.hostKeys = new HostKeyStore(store);
  }

  async connect(options: SshConnectOptions, onHostKey: HostKeyApproval): Promise<number> {
    const trustedFingerprints = await this.hostKeys.getTrustedFingerprints(options.address, options.port);
    const nativeOptions = this.toNativeOptions(options, trustedFingerprints);
    try {
      return await sshbridge.connect(nativeOptions);
    } catch (error) {
      const failure = error as SshNativeError;
      if (failure.code !== 'HOST_KEY_APPROVAL_REQUIRED') throw this.describeFailure(error as Object);
      const challenge = this.parseChallenge(failure.message, options);
      await this.approveHostKeyOnce(challenge, onHostKey);
      const updatedFingerprints = await this.hostKeys.getTrustedFingerprints(options.address, options.port);
      try {
        return await sshbridge.connect(this.toNativeOptions(options, updatedFingerprints));
      } catch (retryError) {
        throw this.describeFailure(retryError);
      }
    }
  }

  private describeFailure(error: Object): Error {
    const failure = error as SshNativeError;
    return new Error(failure.code === undefined ? failure.message : `${failure.code}: ${failure.message}`);
  }

  private async approveHostKeyOnce(challenge: HostKeyChallenge, onHostKey: HostKeyApproval): Promise<void> {
    const key: string = `${this.hostKeys.activeAccountName()}\u0000${challenge.address}\u0000${challenge.port}\u0000${challenge.fingerprint}`;
    let approval: Promise<void> | undefined = this.pendingApprovals.get(key);
    if (approval === undefined) {
      approval = (async (): Promise<void> => {
        const approved: boolean = await onHostKey(challenge);
        if (!approved) throw new Error('SSH host key was not approved');
        await this.hostKeys.trust(challenge.address, challenge.port, challenge.fingerprint);
      })();
      this.pendingApprovals.set(key, approval);
    }
    try {
      await approval;
    } finally {
      if (this.pendingApprovals.get(key) === approval) this.pendingApprovals.delete(key);
    }
  }

  async openPty(connectionId: number, columns: number, rows: number, command: string = ''): Promise<void> {
    return await sshbridge.openPty(connectionId, columns, rows, command);
  }

  async write(connectionId: number, data: string): Promise<void> {
    return await sshbridge.write(connectionId, data);
  }

  async read(connectionId: number, maximumBytes: number = 16384, timeoutMs: number = 250): Promise<Uint8Array> {
    return await sshbridge.read(connectionId, maximumBytes, timeoutMs);
  }

  async resize(connectionId: number, columns: number, rows: number): Promise<void> {
    return await sshbridge.resize(connectionId, columns, rows);
  }

  async exec(connectionId: number, command: string, cwd: string = '', timeoutMs: number = 30000): Promise<CommandExecResult> {
    return await sshbridge.exec(connectionId, command, cwd, timeoutMs);
  }

  async listFiles(connectionId: number, path: string): Promise<RemoteFileListing> {
    return await sshbridge.listFiles(connectionId, path) as RemoteFileListing;
  }

  async upload(connectionId: number, source: string, destination: string,
    onProgress?: (transferred: number, total: number) => void): Promise<void> {
    return await sshbridge.upload(connectionId, source, destination, onProgress);
  }

  async download(connectionId: number, source: string, destination: string,
    onProgress?: (transferred: number, total: number) => void): Promise<void> {
    return await sshbridge.download(connectionId, source, destination, onProgress);
  }

  async close(connectionId: number): Promise<void> {
    return await sshbridge.close(connectionId);
  }

  cancel(connectionId: number): void {
    sshbridge.cancel(connectionId);
  }

  async generateSshKeyPair(): Promise<SshKeyPair> {
    const pair: SshKeyPair = await sshbridge.generateSshKeyPair();
    if (!pair.privateKey.startsWith('-----BEGIN PRIVATE KEY-----') || !pair.publicKey.startsWith('ssh-rsa ')) {
      throw new Error('原生 SSH 密钥生成结果格式无效');
    }
    return pair;
  }

  private toNativeOptions(options: SshConnectOptions, trustedFingerprints: string[]): NativeConnectOptions {
    return {
      address: options.address,
      port: options.port,
      username: options.username,
      password: options.password ?? '',
      publicKey: options.publicKey ?? '',
      privateKey: options.privateKey ?? '',
      privateKeyPassphrase: options.privateKeyPassphrase ?? '',
      timeoutMs: options.timeoutMs ?? 12000,
      trustedFingerprints
    };
  }

  private parseChallenge(message: string, options: SshConnectOptions): HostKeyChallenge {
    let challenge: HostKeyChallenge;
    try {
      challenge = JSON.parse(message) as HostKeyChallenge;
    } catch (_error) {
      throw new Error('SSH server returned an invalid host-key challenge');
    }
    if (challenge.address !== options.address || challenge.port !== options.port ||
      challenge.fingerprint.length === 0) {
      throw new Error('SSH host-key challenge did not match the requested endpoint');
    }
    return challenge;
  }
}

interface NativeConnectOptions {
  address: string;
  port: number;
  username: string;
  password: string;
  publicKey: string;
  privateKey: string;
  privateKeyPassphrase: string;
  timeoutMs: number;
  trustedFingerprints: string[];
}
