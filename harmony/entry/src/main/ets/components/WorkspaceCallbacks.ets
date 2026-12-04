export class WorkspacePageCallbacks {
  onNavigateHome: () => void = (): void => {};
  onRefreshSessions: () => Promise<void> = async (): Promise<void> => {};
  onCyclePaneLayout: () => void = (): void => {};
  onToggleMaximize: (sessionId: string) => void = (_sessionId: string): void => {};
}
