import { HostProfile } from '../model/Models';
import { LocalStore } from '../storage/LocalStore';

export interface HostSshCredentials {
  password?: string;
  privateKey?: string;
  privateKeyPassphrase?: string;
}

export function hostPrivateKeySecret(hostId: string): string {
  return `ssh.host.${hostId}.privateKey`;
}

export function hostPrivateKeyPassphraseSecret(hostId: string): string {
  return `ssh.host.${hostId}.privateKeyPassphrase`;
}

export async function loadHostSshCredentials(store: LocalStore, host: HostProfile): Promise<HostSshCredentials> {
  const account: string = store.activeAccountName();
  const hostKey: string | undefined = await store.loadSecret(account, hostPrivateKeySecret(host.id));
  const privateKey: string | undefined = hostKey ?? await store.loadSecret(account, 'ssh.identity.privateKey');
  const privateKeyPassphrase: string | undefined = await store.loadSecret(account, hostPrivateKeyPassphraseSecret(host.id));
  return {
    password: host.password,
    privateKey,
    privateKeyPassphrase
  };
}
