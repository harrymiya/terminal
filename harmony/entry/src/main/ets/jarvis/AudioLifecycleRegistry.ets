/** Bridges UI-owned microphone services to UIAbility foreground/background callbacks. */
export class AudioLifecycleRegistry {
  private static backgroundHandler: (() => void) | undefined = undefined;

  static registerBackgroundHandler(handler: () => void): void { AudioLifecycleRegistry.backgroundHandler = handler; }
  static onBackground(): void { AudioLifecycleRegistry.backgroundHandler?.(); }
}
