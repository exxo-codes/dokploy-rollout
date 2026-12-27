#!/usr/bin/env bash
set -euo pipefail

# The runner reads this file, and it wins over the settings of the container. A job could switch the guard off.
rm -f .env

# The runner has no network but the socket. GitHub's client wants an HTTP proxy, so give it one.
socat TCP4-LISTEN:8080,bind=127.0.0.1,reuseaddr,fork UNIX-CONNECT:/run/rollout/relay.sock &
exec "$@"
