import { LocalStore } from '../storage/LocalStore';

const SHA256_FINGERPRINT_PATTERN: RegExp = /^SHA256:[A-Za-z0-9+/]{43}$/;

function isValidFingerprint(fingerprint: string): boolean {
  return SHA256_FINGERPRINT_PATTERN.test(fingerprint);
}

export function containsTrustedFingerprint(serialized: string | undefined, fingerprint: string): boolean {
  if (!isValidFingerprint(fingerprint) || serialized === undefined || serialized.length === 0) return false;
  try {
    const values: string[] = JSON.parse(serialized) as string[];
    return Array.isArray(values) && values.some((value: string) =>
      typeof value === 'string' && isValidFingerprint(value) && value === fingerprint);
  } catch (_error) {
    return false;
  }
}

export function trustedFingerprintList(serialized: string | undefined): string[] {
  if (serialized === undefined || serialized.length === 0) return [];
  try {
    const values: string[] = JSON.parse(serialized) as string[];
    return Array.isArray(values) ? values.filter((value: string) =>
      typeof value === 'string' && isValidFingerprint(value)) : [];
  } catch (_error) {
    return [];
  }
}

export function mergeTrustedFingerprints(serialized: string | undefined, fingerprint: string): string {
  if (!isValidFingerprint(fingerprint)) throw new Error('Invalid SHA-256 SSH host fingerprint');
  const values: string[] = [];
  if (serialized !== undefined && serialized.length > 0) {
    try {
      const parsed: string[] = JSON.parse(serialized) as string[];
      if (Array.isArray(parsed)) {
        for (const value of parsed) {
          if (typeof value === 'string' && isValidFingerprint(value) && values.indexOf(value) < 0) {
            values.push(value);
          }
        }
      }
    } catch (_error) {
      // Corrupt trust data is discarded; only explicit approvals are written back.
    }
  }
  if (values.indexOf(fingerprint) < 0) values.push(fingerprint);
  return JSON.stringify(values);
}

export function hostKeySecretKey(address: string, port: number): string {
  return `ssh.trustedHostKeys.${encodeURIComponent(address)}.${port}`;
}

/** Device-local, account-scoped SSH trust backed by LocalStore's encrypted secret vault. */
export class HostKeyStore {
  private readonly store: LocalStore;
  private readonly fingerprintCache: Map<string, string[]> = new Map<string, string[]>();

  constructor(store: LocalStore) {
    this.store = store;
  }

  activeAccountName(): string {
    return this.store.activeAccountName();
  }

  async isTrusted(address: string, port: number, fingerprint: string): Promise<boolean> {
    if (!this.isValidEndpoint(address, port) || !isValidFingerprint(fingerprint)) return false;
    const fingerprints: string[] = await this.getTrustedFingerprints(address, port);
    return fingerprints.indexOf(fingerprint) >= 0;
  }

  async getTrustedFingerprints(address: string, port: number): Promise<string[]> {
    if (!this.isValidEndpoint(address, port)) return [];
    const key: string = this.cacheKey(address, port);
    const cached: string[] | undefined = this.fingerprintCache.get(key);
    if (cached !== undefined) return cached.slice();
    const saved = await this.store.loadSecret(this.store.activeAccountName(), this.secretKey(address, port));
    const fingerprints: string[] = trustedFingerprintList(saved);
    this.fingerprintCache.set(key, fingerprints);
    return fingerprints.slice();
  }

  async trust(address: string, port: number, fingerprint: string): Promise<void> {
    if (!this.isValidEndpoint(address, port)) throw new Error('Invalid SSH host endpoint');
    if (!isValidFingerprint(fingerprint)) throw new Error('Invalid SHA-256 SSH host fingerprint');
    const account = this.store.activeAccountName();
    const key = this.secretKey(address, port);
    const saved = await this.store.loadSecret(account, key);
    const merged: string = mergeTrustedFingerprints(saved, fingerprint);
    await this.store.saveSecret(account, key, merged);
    this.fingerprintCache.set(this.cacheKey(address, port), trustedFingerprintList(merged));
  }

  private secretKey(address: string, port: number): string {
    return hostKeySecretKey(address, port);
  }

  private cacheKey(address: string, port: number): string {
    return `${this.store.activeAccountName()}\u0000${address}\u0000${port}`;
  }

  private isValidEndpoint(address: string, port: number): boolean {
    return address.trim().length > 0 && Number.isInteger(port) && port >= 1 && port <= 65535;
  }
}

