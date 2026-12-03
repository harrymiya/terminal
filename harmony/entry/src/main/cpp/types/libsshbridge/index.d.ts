interface SshConnectOptions {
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

interface CommandExecResult {
  exitCode: number;
  stdout: string;
  stderr: string;
  timedOut: boolean;
}

interface NativeRemoteFileEntry {
  name: string;
  longName: string;
  size: number;
  modifiedAt: number;
  permissions: number;
  directory: boolean;
  symbolicLink: boolean;
}

interface RemoteFileListing {
  path: string;
  entries: NativeRemoteFileEntry[];
}

interface SshKeyPair {
  privateKey: string;
  publicKey: string;
}

declare const sshbridge: {
  connect(options: SshConnectOptions): Promise<number>;
  openPty(connectionId: number, columns: number, rows: number, command: string): Promise<void>;
  write(connectionId: number, data: string): Promise<void>;
  read(connectionId: number, maximumBytes: number, timeoutMs: number): Promise<Uint8Array>;
  resize(connectionId: number, columns: number, rows: number): Promise<void>;
  exec(connectionId: number, command: string, cwd: string, timeoutMs: number): Promise<CommandExecResult>;
  listFiles(connectionId: number, path: string): Promise<RemoteFileListing>;
  upload(connectionId: number, source: string, destination: string,
    onProgress?: (transferred: number, total: number) => void): Promise<void>;
  download(connectionId: number, source: string, destination: string,
    onProgress?: (transferred: number, total: number) => void): Promise<void>;
  close(connectionId: number): Promise<void>;
  cancel(connectionId: number): void;
  generateSshKeyPair(): Promise<SshKeyPair>;
};

export default sshbridge;
