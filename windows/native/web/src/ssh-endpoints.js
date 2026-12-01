function sshPort(value, fallback = 0) {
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
  const sharedPort = sshPort(host.port);
  const routePort = value => value ? sshPort(value) : sharedPort;
  const lan = splitSshAddress(host.lan_address, routePort(host.lan_port));
  const external = splitSshAddress(host.external_address ?? host.address, routePort(host.external_port));
  if (!lan.address && !external.address) return { lan, external: splitSshAddress(host.address, sharedPort) };
  return { lan, external };
}

export function sshEndpointSignature(host) {
  const { lan, external } = hostSshEndpoints(host);
  return [host.id || '', host.username || '', lan.address, lan.port, external.address, external.port].join('\u001f');
}

export function describeSshEndpoint(host, endpoint) {
  const { lan, external } = hostSshEndpoints(host);
  const validLan = lan.address && lan.port;
  const validExternal = external.address && external.port;
  if (!endpoint && validLan && validExternal && (lan.address !== external.address || lan.port !== external.port))
    return '正在探测 SSH 地址…';
  const selected = endpoint || (validLan ? lan : external);
  if (!selected.address || !selected.port) return '请检查 SSH 地址和端口';
  const route = selected.address === lan.address && selected.port === lan.port ? '内网' : '外网';
  const address = selected.address.includes(':') ? `[${selected.address}]` : selected.address;
  return `${route} ${host.username || ''}@${address}:${selected.port}`;
}

export function findHostForEdit(hosts, id) {
  return hosts.find(host => host.id === id) || null;
}

export function hostEndpointFields(values) {
  const lan = splitSshAddress(values.lan_address, sshPort(values.lan_port, 0));
  const external = splitSshAddress(values.external_address, sshPort(values.external_port, 0));
  if (!lan.address && !external.address) throw new Error('请填写至少一个 SSH 地址。');
  for (const endpoint of [lan, external]) {
    if (!endpoint.address) continue;
    if (endpoint.address.startsWith('-') || /[/\[\]\s@\\]/.test(endpoint.address)) throw new Error('请填写 IP 或域名。端口可单独填写。');
    if (endpoint.address.includes(':') && !/^(?=[^%]*:.*:)[0-9a-f:.]+(?:%[a-z0-9_.-]+)?$/i.test(endpoint.address))
      throw new Error('请填写有效的 IPv6 地址，或将端口单独填写。');
    if (!endpoint.port) throw new Error('端口必须是 1 到 65535 之间的数字。');
  }
  const primary = lan.address ? lan : external;
  return { lan_address: lan.address, external_address: external.address, lan_port: lan.address ? lan.port : primary.port,
    external_port: external.address ? external.port : primary.port, address: primary.address, port: primary.port };
}
