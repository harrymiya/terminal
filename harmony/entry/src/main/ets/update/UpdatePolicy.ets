export interface HarmonyAppUpdate {
  versionCode: number;
  versionName: string;
  artifactType: 'hap';
  downloadUrl: string;
  sha256: string;
  size: number;
  updateLog: string;
  appGalleryUrl: string;
}

interface UpdateWire {
  action?: string;
  packageName?: string;
  package_name?: string;
  versionCode?: number;
  version_code?: number;
  versionName?: string;
  version_name?: string;
  artifactType?: string;
  artifact_type?: string;
  hapUrl?: string;
  hap_url?: string;
  downloadUrl?: string;
  download_url?: string;
  sha256?: string;
  size?: number;
  updateLog?: string;
  update_log?: string;
  appGalleryUrl?: string;
  app_gallery_url?: string;
}

interface UpdateEnvelope { code?: number; msg?: string; data?: UpdateWire; }

export function isLatestHarmonyManifest(serialized: string): boolean {
  try {
    const envelope: UpdateEnvelope = JSON.parse(serialized) as UpdateEnvelope;
    const wire: UpdateWire = envelope.data ?? envelope as UpdateWire;
    return (wire.action ?? '').trim().toLowerCase() === 'latest';
  } catch (_) {
    return false;
  }
}

export function isHapDownloadUrl(value: string): boolean {
  const path: string = value.trim().split(/[?#]/, 1)[0].toLowerCase();
  return path.endsWith('.hap');
}

export function httpsHost(value: string): string | undefined {
  const match: RegExpMatchArray | null = value.trim().match(/^https:\/\/([^/:?#@]+)(?::\d+)?(?:[/?#]|$)/i);
  return match === null ? undefined : match[1].toLowerCase();
}

export function parseHarmonyUpdateManifest(serialized: string, currentVersionCode: number, bundleName: string,
  allowedHost: string): HarmonyAppUpdate | undefined {
  try {
    const envelope: UpdateEnvelope = JSON.parse(serialized) as UpdateEnvelope;
    if (envelope.code !== undefined && envelope.code !== 0) throw new Error(envelope.msg ?? '更新服务返回失败');
    const wire: UpdateWire = envelope.data ?? envelope as UpdateWire;
    if (isLatestHarmonyManifest(serialized)) return undefined;
    const packageName: string = (wire.packageName ?? wire.package_name ?? '').trim();
    const versionCode: number = wire.versionCode ?? wire.version_code ?? 0;
    const versionName: string = (wire.versionName ?? wire.version_name ?? '').trim();
    const artifactType: string = (wire.artifactType ?? wire.artifact_type ?? 'hap').trim().toLowerCase();
    const downloadUrl: string = (wire.hapUrl ?? wire.hap_url ?? wire.downloadUrl ?? wire.download_url ?? '').trim();
    const sha256: string = (wire.sha256 ?? '').trim().toLowerCase();
    const size: number = wire.size ?? 0;
    const host: string | undefined = httpsHost(downloadUrl);
    if (packageName !== bundleName || versionCode <= currentVersionCode || versionName.length === 0 || artifactType !== 'hap' ||
      !isHapDownloadUrl(downloadUrl) || sha256.length !== 64 || !/^[a-f0-9]{64}$/.test(sha256) ||
      size < 1 || size > 500 * 1024 * 1024 || host === undefined || host !== allowedHost.trim().toLowerCase()) {
      throw new Error('HAP 更新清单无效或不属于当前应用');
    }
    return {
      versionCode,
      versionName,
      artifactType: 'hap',
      downloadUrl,
      sha256,
      size,
      updateLog: (wire.updateLog ?? wire.update_log ?? '').trim(),
      appGalleryUrl: (wire.appGalleryUrl ?? wire.app_gallery_url ?? '').trim()
    };
  } catch (_) {
    return undefined;
  }
}
