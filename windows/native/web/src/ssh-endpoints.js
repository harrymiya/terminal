export function sshPort(value, fallback = 22) {
  const text = String(value ?? '').trim();
  const port = /^\d+$/.test(text) ? Number(text) : 0;
  return port >= 1 && port <= 65535 ? port : fallback;
}

export function splitSshAddress(value, port) {
  const address = String(value ?? '').trim();
  const bracketed = /^\[([^\]]+)\](?::(\d+))?$/.exec(address);
  const inline = /^([^:\s/]+):(\d+)$/.exec(address);
  const match = bracketed || inline;
  return match ? { address: match[1], port: match[2] ? sshPort(match[2], 0) : port } : { address, port };
}

export function hostSshEndpoints(host) {
  const port = sshPort(host.port);
  const lan = splitSshAddress(host.lan_address, sshPort(host.lan_port, port));
  const externalAddress = String(host.external_address ?? '').trim();
  const external = splitSshAddress(externalAddress || (!lan.address ? host.address : ''), sshPort(host.external_port, port));
  return { lan, external };
}

export function sshEndpointSignature(host) {
  const { lan, external } = hostSshEndpoints(host);
  return [host.id || '', host.username || '', lan.address, lan.port, external.address, external.port,
    host.external_only ? 'external' : 'auto'].join('\u001f');
}

export function findHostForEdit(hosts, id) {
  return hosts.find(host => host.id === id) || null;
}

export function hostEndpointFields(values) {
  const lan = splitSshAddress(values.lan_address, sshPort(values.lan_port, 0));
  const external = splitSshAddress(values.external_address, sshPort(values.external_port, 0));
  if (!lan.address && !external.address) throw new Error('请填写至少一个 SSH 地址。');
  if (values.external_only && !external.address) throw new Error('仅用外网地址时必须填写外网 IP 或域名。');
  for (const endpoint of [lan, external]) {
    if (!endpoint.address) continue;
    if (/[/\[\]\s@\\]/.test(endpoint.address)) throw new Error('请填写 IP 或域名。端口可单独填写。');
    if (endpoint.address.includes(':') && !/^(?=[^%]*:.*:)[0-9a-f:.]+(?:%[a-z0-9_.-]+)?$/i.test(endpoint.address))
      throw new Error('请填写有效的 IPv6 地址，或将端口单独填写。');
    if (!endpoint.port) throw new Error('端口必须是 1 到 65535 之间的数字。');
  }
  const primary = lan.address ? lan : external;
  return { lan_address: lan.address, external_address: external.address, lan_port: lan.port || 22,
    external_port: external.port || 22, address: primary.address, port: primary.port };
}
