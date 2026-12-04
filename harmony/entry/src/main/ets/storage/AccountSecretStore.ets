/** Minimal account-scoped secret interface used by local encrypted feature stores. */
export interface AccountSecretStore {
  activeAccountName(): string;
  loadSecret(account: string, key: string): Promise<string | undefined>;
  saveSecret(account: string, key: string, value: string): Promise<void>;
}
