import { HostProfile, HostRoute } from '../model/Models';
import { HostRouteResolver } from '../ssh/HostRouteResolver';
import { HostKeyApproval, RemoteFileEntry as NativeRemoteFileEntry, RemoteFileListing as NativeRemoteFileListing, SshConnectOptions, SshNative } from '../ssh/SshNative';
import { loadHostSshCredentials } from '../ssh/HostCredentials';
import { LocalStore } from '../storage/LocalStore';
import { joinRemotePath } from './RemoteFilePolicy';

export interface RemoteFileEntry {
  name: string;
  path: string;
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

export type RemoteConnectionAction<T> = (connectionId: number) => Promise<T>;

/** Lists remote files and keeps each SFTP operation on a host-key-verified SSH connection. */
export class RemoteFileBrowser {
  private readonly store: LocalStore;
  private readonly ssh: SshNative;
  private readonly routeResolver: HostRouteResolver;
  private readonly hostKeyApproval: HostKeyApproval;

  constructor(store: LocalStore, ssh: SshNative, hostKeyApproval: HostKeyApproval,
    routeResolver: HostRouteResolver = new HostRouteResolver()) {
    this.store = store;
    this.ssh = ssh;
    this.hostKeyApproval = hostKeyApproval;
    this.routeResolver = routeResolver;
  }

  async list(host: HostProfile, path: string): Promise<RemoteFileListing> {
    return this.withConnection(host, async (connectionId: number): Promise<RemoteFileListing> => {
      const absolutePath: string = await this.resolvePath(connectionId, path);
      const listing: NativeRemoteFileListing = await this.ssh.listFiles(connectionId, absolutePath);
      const entries: RemoteFileEntry[] = listing.entries
        .filter((entry: NativeRemoteFileEntry): boolean => entry.name !== '.' && entry.name !== '..')
        .map((entry: NativeRemoteFileEntry): RemoteFileEntry => ({
          name: entry.name,
          path: joinRemotePath(listing.path, entry.name),
          size: entry.size,
          modifiedAt: entry.modifiedAt,
          permissions: entry.permissions,
          directory: entry.directory,
          symbolicLink: entry.symbolicLink
        }))
        .sort((left: RemoteFileEntry, right: RemoteFileEntry): number => {
          if (left.directory !== right.directory) return left.directory ? -1 : 1;
          return left.name.toLowerCase().localeCompare(right.name.toLowerCase());
        });
      return { path: listing.path, entries };
    });
  }

  async withConnection<T>(host: HostProfile, action: RemoteConnectionAction<T>): Promise<T> {
    const route: HostRoute = await this.routeResolver.resolve(host, true);
    if (route.address.trim().length === 0 || route.port < 1 || route.port > 65535) {
      throw new Error('主机没有有效的 SSH 地址或端口');
    }
    const credentials = await loadHostSshCredentials(this.store, host);
    const options: SshConnectOptions = {
      address: route.address,
      port: route.port,
      username: host.username,
      password: credentials.password,
      privateKey: credentials.privateKey,
      privateKeyPassphrase: credentials.privateKeyPassphrase,
      timeoutMs: 15000
    };
    const connectionId: number = await this.ssh.connect(options, this.hostKeyApproval);
    try {
      return await action(connectionId);
    } finally {
      await this.ssh.close(connectionId);
    }
  }

  async resolvePath(connectionId: number, requestedPath: string): Promise<string> {
    const requested: string = requestedPath.trim();
    if (requested.length === 0 || requested === '~' || requested.startsWith('~/')) {
      const result = await this.ssh.exec(connectionId, 'printf %s "$HOME"', '', 10000);
      const home: string = result.stdout.trim();
      if (result.exitCode !== 0 || !home.startsWith('/')) throw new Error('无法读取远端用户主目录');
      return requested === '~' || requested.length === 0 ? home : joinRemotePath(home, requested.slice(2));
    }
    if (!requested.startsWith('/')) throw new Error('远端路径必须是绝对路径或以 ~/ 开头');
    return requested;
  }
}
