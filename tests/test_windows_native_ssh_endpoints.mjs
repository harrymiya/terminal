import assert from 'node:assert/strict';
import { describeSshEndpoint, findHostForEdit, hostEndpointFields, hostSshEndpoints, sshEndpointSignature } from '../windows/native/web/src/ssh-endpoints.js';

const externalForm = {
  lan_address: '', lan_port: '22',
  external_address: ' 203.0.113.8:4422 ', external_port: '22',
};
const saved = hostEndpointFields(externalForm);
assert.deepEqual(saved, {
  lan_address: '', lan_port: 4422, external_address: '203.0.113.8', external_port: 4422,
  address: '203.0.113.8', port: 4422,
});
const reopened = JSON.parse(JSON.stringify(saved));
assert.deepEqual(hostSshEndpoints(reopened).external, { address: '203.0.113.8', port: 4422 });
assert.deepEqual(hostSshEndpoints({ address: '[2001:db8::1]:2200', port: 22 }).external,
  { address: '2001:db8::1', port: 2200 });
assert.deepEqual(hostSshEndpoints({ external_address: '2001:db8::1', external_port: 2200 }).external,
  { address: '2001:db8::1', port: 2200 });
assert.throws(() => hostEndpointFields({ ...externalForm, external_address: '203.0.113.8:99999' }), /端口/);
assert.throws(() => hostEndpointFields({ ...externalForm, external_address: 'server.example:invalid' }), /端口/);
assert.throws(() => hostEndpointFields({ ...externalForm, external_address: '203.0.113.8', external_port: '' }), /端口/);
assert.throws(() => hostEndpointFields({ ...externalForm, external_address: '-server' }), /IP/);
const dual = { ...saved, username: 'dev', lan_address: '192.168.1.2', lan_port: 22 };
assert.equal(describeSshEndpoint(dual, null), '正在探测 SSH 地址…');
assert.equal(describeSshEndpoint(dual, { address: dual.lan_address, port: 22 }), '内网 dev@192.168.1.2:22');
assert.equal(describeSshEndpoint(dual, { address: dual.external_address, port: 4422 }), '外网 dev@203.0.113.8:4422');
assert.equal(describeSshEndpoint({ ...dual, lan_address: dual.external_address }, { address: dual.external_address, port: 4422 }),
  '外网 dev@203.0.113.8:4422');
assert.equal(describeSshEndpoint({ ...dual, lan_port: 'bad' }, null), '外网 dev@203.0.113.8:4422');
assert.deepEqual(hostSshEndpoints({ lan_address: '192.168.1.2', address: '203.0.113.8', port: 2200 }).external,
  { address: '203.0.113.8', port: 2200 });

const oldHost = { id: 'host-1', external_address: '203.0.113.4' };
const latestHost = JSON.parse(JSON.stringify({ ...oldHost, directories: [{ path: '/latest' }] }));
Object.assign(findHostForEdit([latestHost], oldHost.id), reopened);
assert.equal(oldHost.external_address, '203.0.113.4');
assert.equal(latestHost.external_address, '203.0.113.8');
assert.deepEqual(latestHost.directories, [{ path: '/latest' }]);
assert.equal(findHostForEdit([], oldHost.id), null);

assert.notEqual(sshEndpointSignature(latestHost), sshEndpointSignature({ ...latestHost, external_port: 22 }));
console.log('Windows SSH address persistence and route settings passed');
