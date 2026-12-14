// Runs a command inside a Microsoft MXC isolation session (isolation_session backend).
// Usage: node mxc-job.mjs <file-with-command>
// Requires @microsoft/mxc-sdk installed next to this script (npm i @microsoft/mxc-sdk).
import { provisionContainer, startContainer, runInContainer, stopContainer, deprovisionContainer } from '@microsoft/mxc-sdk/v1';
import { readFileSync } from 'node:fs';

const command = readFileSync(process.argv[2], 'utf8').trim();
console.log('--- isolation session job ---');
console.log('command: ' + command);

let containerId = null;
try {
  const res = await provisionContainer({
    containment: 'isolation_session',
    network: { egress: { default: 'allow' }, ingress: { default: 'allow', hostLoopback: 'allow' } },
  });
  containerId = res.containerId;
  console.log('containerId: ' + containerId);
  if (res.metadata) console.log('agentUser: ' + (res.metadata.agentUserName ?? ''));
  await startContainer(containerId);
  const r = await runInContainer(containerId, { command, timeoutMs: 1_800_000 });
  console.log('exitCode: ' + r.exitCode);
  console.log('--- stdout ---');
  console.log(r.stdout ?? '');
  if (r.stderr) { console.log('--- stderr ---'); console.log(r.stderr); }
} catch (e) {
  console.log('EXCEPTION: ' + (e?.stack ?? String(e)));
} finally {
  if (containerId) {
    try { await stopContainer(containerId); } catch {}
    try { await deprovisionContainer(containerId); console.log('deprovisioned'); } catch {}
  }
}
