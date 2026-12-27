// Runs the steps of the job "webhook" from deploy.yml against a pretend Dokploy and a pretend site.
import assert from 'node:assert/strict';
import { execFile, execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';

const TOKEN = 'abcdefghijklmnopqrstu';
const HOOK = `/api/deploy/compose/${TOKEN}`;
const VERSION = '20270101-1200-1a2b3c4';
const json = (status, message) => [status, 'application/json', JSON.stringify({ message })];

let answer; // what the server says next: [status, type, text] or a function
let received;
let origin;
const server = http.createServer(async (request, response) => {
  let body = '';
  for await (const chunk of request) body += chunk;
  received = { method: request.method, url: request.url, headers: request.headers, body };
  const [status, type, text, headers] = typeof answer === 'function' ? answer() : answer;
  response.writeHead(status, { 'Content-Type': type, ...headers }).end(text);
});
before(async () => {
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  origin = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

const step = (name) =>
  execFileSync(process.execPath, [new URL('step.mjs', import.meta.url).pathname, 'webhook', name], {
    encoding: 'utf8',
  });

// The way GitHub runs a step: bash -e
function run(script, env) {
  const cwd = mkdtempSync(join(tmpdir(), 'step-'));
  const summary = join(cwd, 'summary');
  return new Promise((resolve) => {
    execFile(
      'bash',
      ['-e', '-c', script],
      { cwd, env: { PATH: process.env.PATH, VERSION, GITHUB_STEP_SUMMARY: summary, ...env } },
      (error, stdout, stderr) =>
        resolve({
          code: error?.code ?? 0,
          log: stdout + stderr,
          summary: () => readFileSync(summary, 'utf8'),
        }),
    );
  });
}

const tell = (url = origin + HOOK, env = {}) =>
  run(step('Tell Dokploy'), { WEBHOOK_URL: url, SITE_URL: origin, GITHUB_REF: 'refs/heads/main', ...env });

test('sends what every kind of Dokploy service understands', async () => {
  answer = json(200, 'Compose deployed successfully');
  const { code, log } = await tell();
  assert.equal(code, 0, log);
  assert.equal(received.method, 'POST');
  assert.equal(received.url, HOOK);
  assert.equal(received.headers['x-github-event'], 'push');
  assert.deepEqual(JSON.parse(received.body), {
    ref: 'refs/heads/main',
    head_commit: { id: VERSION, message: VERSION },
    commits: [],
  });
});

test('fails when Dokploy refuses, and says why', async () => {
  // Dokploy refuses with a redirect that leads nowhere. curl --fail takes that for a success.
  answer = json(301, 'Branch Not Match');
  const { code, log } = await tell();
  assert.equal(code, 1);
  assert.match(log, /Dokploy answers 301: Branch Not Match/);
});

test('fails at a bot check or a login page, and does not print it', async () => {
  for (const status of [403, 200]) {
    answer = [status, 'text/html', `<title>Just a moment...</title><a href="${HOOK}">secret</a>`];
    const { code, log } = await tell();
    assert.equal(code, 1);
    assert.match(log, new RegExp(`in front of Dokploy answered with HTTP ${status}`));
    assert.doesNotMatch(log.replace(`::add-mask::${TOKEN}`, ''), new RegExp(`${TOKEN}|Just a moment`));
  }
});

test('takes only a webhook URL', async () => {
  for (const url of ['', `${origin}/api/deploy/`, `${origin}/api/deploy/${TOKEN}\nx`, 'https://example.com']) {
    received = undefined;
    const { code, log } = await tell(url);
    assert.equal(code, 1);
    assert.match(log, /::error::The secret DOKPLOY_WEBHOOK_URL/);
    assert.equal(received, undefined);
  }
});

const wait = (env) =>
  run(step('Wait for the new version').replace('+ 600', '+ 2').replace('sleep 5', 'sleep 0.2'), {
    SITE_URL: origin,
    VERSION_PATH: '/healthz',
    ...env,
  });

test('waits until the new version answers', async () => {
  let calls = 0;
  for (const says of [
    (version) => [200, 'text/plain', 'ok\n', { 'X-Version': version }],
    (version) => [200, 'text/plain', `${version}\n`],
  ]) {
    calls = 0;
    answer = () => says(++calls > 2 ? VERSION : '20261231-1200-0000000');
    const result = await wait({ SITE_URL: `${origin}/` });
    assert.equal(result.code, 0, result.log);
    assert.equal(received.url, '/healthz');
    assert.equal(calls, 5); // twice the old version, three times the new one
    assert.match(result.summary(), /is live/);
  }
});

test('fails when the old version stays or only part of the version fits', async () => {
  for (const version of ['20261231-1200-0000000', `${VERSION}5`, `1${VERSION}`]) {
    answer = [200, 'text/plain', 'ok', { 'X-Version': version }];
    const { code, log } = await wait();
    assert.equal(code, 1);
    assert.match(log, new RegExp(`::error::After 10 minutes .* answers "HTTP/1.1 200 OK x-version: ${version}"`, 'i'));
  }
  answer = [200, 'text/plain', '20261231-1200-0000000\nnothing else of the page\n'];
  assert.match((await wait()).log, /answers "HTTP\/1.1 200 OK 20261231-1200-0000000"/);
  assert.match((await wait({ SITE_URL: 'http://127.0.0.1:1' })).log, /answers "curl: \(7\) /);
});

test('takes no error page for the new version', async () => {
  answer = [503, 'text/plain', 'no database', { 'X-Version': VERSION }];
  const { code, log } = await wait();
  assert.equal(code, 1);
  assert.match(log, /answers "HTTP\/1.1 503 Service Unavailable X-Version: /);
});

test('fails when the new version dies after its first answer', async () => {
  let calls = 0;
  answer = () => [200, 'text/plain', ++calls === 2 || calls === 3 ? VERSION : '20261231-1200-0000000'];
  assert.equal((await wait()).code, 1);
});

test('deploys nothing that it cannot check', async () => {
  answer = json(200, 'Application deployed successfully');
  for (const env of [{ SITE_URL: '' }, { SITE_URL: 'app.example.com' }, { VERSION: '' }]) {
    received = undefined;
    const { code, log } = await tell(undefined, env);
    assert.equal(code, 1);
    assert.match(log, new RegExp(`::error::The .*${Object.keys(env)[0]}`, 'i'));
    assert.equal(received, undefined);
  }
});
