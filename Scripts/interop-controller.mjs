// Independent test controller only. Install the pinned test dependencies described in README.md.
// This script is not used by the macOS app or the Swift protocol implementation.
import '@matter/nodejs';
import { Environment, Logger } from '@matter/general';
import { CommissioningController } from '@project-chip/matter.js';
import { OnOff } from '@matter/types/clusters';
import { MdnsClient } from '@matter/protocol';
import { readFile, writeFile } from 'node:fs/promises';
const directory = process.argv[2];
if (!directory) throw new Error('Pass the directory used by MATTER_INTEROP_DIRECTORY.');
Logger.level = 'info';
Environment.default.vars.set('storage.path', directory + '/controller-state');
const info = JSON.parse(await readFile(directory + '/ready.json', 'utf8'));
// This test supplies the known loopback endpoint because multicast is unavailable in this host environment.
MdnsClient.prototype.findOperationalDevice = async function(fabric, nodeId) {
  return { deviceIdentifier: String(nodeId), addresses: [{ type: 'udp', ip: '127.0.0.1', port: info.port }], SII: 500, SAI: 300, SAT: 4000 };
};
const controller = new CommissioningController({ environment: { environment: Environment.default, id: 'swift-interop-controller' }, adminFabricLabel: 'Swift Interop', autoConnect: false, autoSubscribe: false });
try {
  await controller.start();
  const nodeId = await controller.commissionNode({ commissioning: { regulatoryLocation: 0, regulatoryCountryCode: 'XX' }, discovery: { knownAddress: { type: 'udp', ip: '127.0.0.1', port: info.port } }, passcode: info.passcode, autoSubscribe: false });
  console.log('INDEPENDENT_COMMISSIONING_SUCCEEDED', String(nodeId));
  const node = await controller.getNode(nodeId);
  const onoff = node.getClusterClientForDevice(1, OnOff.Cluster);
  await onoff.on();
  const on = await onoff.getOnOffAttribute(true);
  console.log('ONOFF_READ', on);
  if (!on) throw new Error('OnOff state did not change');
  let resolveReport;
  const changed = new Promise(resolve => { resolveReport = resolve; });
  await onoff.subscribeOnOffAttribute(value => { if (value === false) resolveReport(); }, 0, 2);
  await onoff.off();
  let timeout;
  try { await Promise.race([changed, new Promise((_, reject) => { timeout = setTimeout(() => reject(new Error('Subscription report timed out')), 5000); })]); }
  finally { clearTimeout(timeout); }
  console.log('INDEPENDENT_SUBSCRIPTION_SUCCEEDED');
  await onoff.on();
  if (!await onoff.getOnOffAttribute(true)) throw new Error('Final OnOff read failed');
  await writeFile(directory + '/result.json', JSON.stringify({ commissioned: true, on: true, subscribed: true, discovery: 'known IPv4 loopback endpoint' }));
} catch (error) {
  console.error('INDEPENDENT_COMMISSIONING_FAILED', error);
  process.exitCode = 1;
} finally {
  await controller.close().catch(console.error);
  await writeFile(directory + '/done', 'done');
}
