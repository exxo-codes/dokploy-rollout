// The runner's only way out. Whatever a job asks for, there are three things to get here: a tunnel to
// GitHub, a deployment of the one service from the file "webhook", and the version the site is running.
// The two containers share a socket for this, so there is no port, and nothing that passes is logged.
import { lookup } from 'node:dns/promises';
import { readFileSync, rmSync } from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import net from 'node:net';

const { SITE_URL, VERSION_PATH, BRANCH, TRAEFIK } = process.env;
const SOCKET = '/run/rollout/relay.sock';
const site = new URL(SITE_URL.replace(/\/$/, '') + VERSION_PATH);

const WEBHOOK = /^https?:\/\/[^/]+(\/api\/deploy\/(?:compose\/)?[\w-]{16,128})$/;
const VERSION = /^\w[\w.-]{0,127}$/;

// What GitHub itself would send after a push. Dokploy shows the version as the title of the deployment,
// and compares the branch if the service comes from a repository.
async function dokploy(event, version) {
  let webhook;
  try {
    webhook = WEBHOOK.exec(readFileSync('/run/secrets/webhook', 'utf8').trim())?.[1];
  } catch {
    return [500, 'The relay cannot read the file "webhook". It has to belong to the user 1001.'];
  }
  if (!webhook) return [500, 'The file "webhook" does not hold the webhook URL of the service.'];
  const answer = await fetch(`http://dokploy:3000${webhook}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-GitHub-Event': event },
    redirect: 'manual',
    signal: AbortSignal.timeout(25_000),
    body: JSON.stringify({
      ref: `refs/heads/${BRANCH}`,
      head_commit: { id: version, message: version },
      commits: [],
    }),
  });
  const { message = 'no reason given' } = await answer.json().catch(() => ({}));
  return [answer.status === 200 ? 200 : 502, `Dokploy answers ${answer.status}: ${message}`];
}

// Straight to Traefik. From outside, Cloudflare or a login can be in the way.
function ask(client, port) {
  return new Promise((resolve, reject) => {
    const options = {
      host: TRAEFIK,
      port,
      path: site.pathname + site.search,
      headers: { Host: site.host },
      servername: site.hostname,
      // Behind a tunnel Traefik has no certificate of its own. All that comes back is a version.
      rejectUnauthorized: false,
      signal: AbortSignal.timeout(4000),
    };
    const request = client.get(options, async (response) => {
      try {
        let text = '';
        for await (const chunk of response) {
          text += chunk;
          if (text.length > 4096) break;
        }
        const version = response.headers['x-version'] ?? text.trim();
        resolve(response.statusCode === 200 && VERSION.test(version) ? version : undefined);
      } catch (error) {
        reject(error);
      }
    });
    request.on('error', reject);
  });
}

async function live() {
  const answers = await Promise.allSettled([ask(https, 443), ask(http, 80)]);
  return answers.map((answer) => answer.value).find(Boolean);
}

async function reply({ method, url, headers }) {
  if (method === 'GET' && url === '/version') {
    const version = await live();
    return version ? [200, version] : [503, 'The site does not say which version it is.'];
  }
  if (method === 'GET' && url === '/dokploy') return dokploy('ping');
  if (method === 'POST' && url === '/rollout') {
    const version = headers['x-version'] ?? '';
    if (!VERSION.test(version)) return [400, 'X-Version is missing or malformed.'];
    return dokploy('push', version);
  }
  return [404, 'There is /version, /dokploy and POST /rollout.'];
}

const server = http.createServer(
  { requestTimeout: 10_000, maxHeaderSize: 4096 },
  (request, response) => {
    reply(request)
      .catch((error) => [502, `No answer from Dokploy: ${error.cause?.code ?? error.name}`])
      .then(([status, text]) => response.writeHead(status).end(`${text}\n`));
  },
);

// What the runner needs to fetch jobs, to write logs and to update itself. codeload.github.com is
// missing on purpose: without it no job here can load an action.
// https://docs.github.com/en/actions/reference/runners/self-hosted-runners#accessible-domains-by-function
const GITHUB = [
  /^(api\.)?github\.com$/,
  /^([a-z0-9-]+\.)*actions\.githubusercontent\.com$/,
  /^productionresultssa\d+\.blob\.core\.windows\.net$/,
  /^(objects|objects-origin|github-releases|github-registry-files|release-assets)\.githubusercontent\.com$/,
];
const PRIVATE = new net.BlockList();
for (const range of [
  '0.0.0.0/8',
  '10.0.0.0/8',
  '100.64.0.0/10',
  '127.0.0.0/8',
  '169.254.0.0/16',
  '172.16.0.0/12',
  '192.168.0.0/16',
  '224.0.0.0/3',
]) {
  const [address, bits] = range.split('/');
  PRIVATE.addSubnet(address, Number(bits));
}

async function tunnel(target, client, head) {
  const host = /^([a-z0-9.-]+):443$/.exec(target)?.[1];
  if (!host || !GITHUB.some((name) => name.test(host))) return client.end('HTTP/1.1 403 Forbidden\r\n\r\n');
  const { address } = await lookup(host, { family: 4 });
  if (PRIVATE.check(address) || client.destroyed) return client.destroy();

  const upstream = net.connect(443, address);
  const close = () => {
    client.destroySoon(); // what GitHub said last still has to arrive
    upstream.destroy();
  };
  client.once('close', close);
  upstream.on('error', close).once('close', close).setTimeout(300_000, close);
  upstream.once('connect', () => {
    client.write('HTTP/1.1 200 Connection Established\r\n\r\n');
    if (head.length > 0) upstream.write(head);
    upstream.pipe(client);
    client.pipe(upstream);
  });
}

server.on('connect', (request, client, head) => {
  client.on('error', () => client.destroy());
  tunnel(request.url, client, head).catch(() => client.destroy());
});

rmSync(SOCKET, { force: true });
server.listen(SOCKET);
