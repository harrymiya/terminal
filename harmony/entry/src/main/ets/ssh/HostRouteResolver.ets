import socket from '@ohos.net.socket';
import { HostEndpoint, HostProfile, HostRoute, hostEndpoints } from '../model/Models';

export type RouteProbe = (endpoint: HostEndpoint, timeoutMs: number) => Promise<boolean>;

async function tcpProbe(endpoint: HostEndpoint, timeoutMs: number): Promise<boolean> {
  if (endpoint.address.trim().length === 0 || endpoint.port < 1 || endpoint.port > 65535) return false;
  const tcp = socket.constructTCPSocketInstance();
  try {
    await tcp.connect({
      address: { address: endpoint.address, port: endpoint.port },
      timeout: timeoutMs
    });
    return true;
  } catch (_error) {
    return false;
  } finally {
    try {
      await tcp.close();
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

    const fallback: HostEndpoint = candidates.length > 0 ? candidates[0] : {
      address: '', port: 0, isLan: false
    };
    const route: HostRoute = {
      address: fallback.address,
      port: fallback.port,
      isLan: fallback.isLan,
      reachable: false
    };
    this.updateRoute(host.id, route);
    return route;
  }
}
