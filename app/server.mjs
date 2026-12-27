// Stands in for your application. All a rollout needs from it is an address that says which version is
// running: the X-Version header below, or a page that holds nothing but the version.
import http from 'node:http';

const version = process.env.VERSION || 'dev';

const server = http.createServer((request, response) => {
  response.setHeader('X-Version', version);
  if (request.url === '/healthz') return response.end('ok\n');
  if (request.url !== '/') return response.writeHead(404).end('Not found\n');
  response.setHeader('Content-Type', 'text/html; charset=utf-8');
  response.end(`<!doctype html><title>It works</title><h1>It works</h1><p>Version <code>${version}</code></p>\n`);
});

server.listen(3000);
// Swarm stops the old container once the new one is healthy. Let it finish what it is doing.
process.on('SIGTERM', () => server.close(() => process.exit()));
