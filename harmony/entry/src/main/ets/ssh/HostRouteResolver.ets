import socket from '@ohos.net.socket';
import { HostEndpoint, HostProfile, HostRoute, hostEndpoints } from '../model/Models';

export type RouteProbe = (endpoint: HostEndpoint, timeoutMs: number) => Promise<boolean>;

async function tcpProbe(endpoint: HostEndpoint, timeoutMs: number): Promise<boolean> {
  if (endpoint.address.trim().length === 0 || endpoint.port < 1 || endpoint.port > 65535) return false;
  const tcp = socket.constructTCPSocketInstance();
  let timeoutId: number = -1;
  try {
    const connectAttempt: Promise<boolean> = tcp.connect({
      address: { address: endpoint.address, port: endpoint.port },
      timeout: timeoutMs
    }).then((): boolean => true).catch((_error: Object): boolean => false);
    const timeoutAttempt: Promise<boolean> = new Promise<boolean>((resolve): void => {
      timeoutId = setTimeout((): void => resolve(false), timeoutMs);
    });
    return await Promise.race([connectAttempt, timeoutAttempt]);
  } catch (_error) {
    return false;
  } finally {
    if (timeoutId >= 0) clearTimeout(timeoutId);
    try {
      void tcp.close().catch((_closeError: Object): void => {});
    } catch (_closeError) {
      // A failed probe may close the socket before the explicit cleanup.
    }
  }
}

/** Resolves LAN-first routes while keeping route state keyed to the stable host id. */
export class HostRouteResolver {
  private readonly routeCache: Map<string, HostRoute> = new Map<string, HostRoute>();
  private readonly resolvedHostIds: Set<string> = new Set<string>();
  private readonly probe: RouteProbe;

  constructor(probe: RouteProbe = tcpProbe) {
    this.probe = probe;
  }

  getRoute(hostId: string): HostRoute | undefined {
    return this.routeCache.get(hostId);
  }

  updateRoute(hostId: string, route: HostRoute): void {
    this.routeCache.set(hostId, route);
    this.resolvedHostIds.add(hostId);
  }

  invalidate(hostId: string): void {
    this.resolvedHostIds.delete(hostId);
    this.routeCache.delete(hostId);
  }

  /** Returns ordered endpoints for the real SSH attempt, without a separate TCP preflight. */
  candidates(host: HostProfile, force: boolean = false): HostRoute[] {
    const candidates: HostRoute[] = hostEndpoints(host).map((endpoint: HostEndpoint): HostRoute => ({
      address: endpoint.address,
      port: endpoint.port,
      isLan: endpoint.isLan,
      reachable: false
    }));
    if (force) return candidates;
    const cached: HostRoute | undefined = this.routeCache.get(host.id);
    if (cached === undefined || !this.resolvedHostIds.has(host.id)) return candidates;
    return [cached].concat(candidates.filter((route: HostRoute): boolean =>
      route.address !== cached.address || route.port !== cached.port));
  }

  async resolve(host: HostProfile, force: boolean = false): Promise<HostRoute> {
    const cached = this.routeCache.get(host.id);
    if (!force && this.resolvedHostIds.has(host.id) && cached !== undefined) return cached;

    const candidates = hostEndpoints(host);
    for (const endpoint of candidates) {
      const timeoutMs = endpoint.isLan ? 1200 : 1800;
      if (await this.probe(endpoint, timeoutMs)) {
        const route: HostRoute = {
          address: endpoint.address,
          port: endpoint.port,
          isLan: endpoint.isLan,
          reachable: true
        };
        this.updateRoute(host.id, route);
        return route;
      }
    }

    const fallback: HostEndpoint | undefined = candidates.find((endpoint: HostEndpoint): boolean => !endpoint.isLan) ??
      candidates[0];
    const selected: HostEndpoint = fallback ?? {
      address: '', port: 0, isLan: false
    };
    const route: HostRoute = {
      address: selected.address,
      port: selected.port,
      isLan: selected.isLan,
      reachable: false
    };
    this.updateRoute(host.id, route);
    return route;
  }
}
