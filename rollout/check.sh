#!/usr/bin/env bash
# Looks whether the runner can do what it should, and nothing else. Deploys nothing.
set -euo pipefail
fail() { echo "✗ $*" >&2; exit 1; }

[[ "$(id -u)" != 0 ]] || fail 'The runner is root.'
[[ ! -e /var/run/docker.sock ]] || fail 'The runner can reach Docker.'
[[ "$(wc -l < /proc/net/route)" = 1 ]] || fail 'The runner has a network.'
[[ ! -w /usr/local/bin/guard.sh ]] || fail 'The runner can change its guard.'
[[ -S /run/rollout/relay.sock ]] || fail 'The relay is not running. "docker compose logs relay" says why.'
echo '✓ Locked in: no root, no Docker, no network'

file=$(mktemp)
trap 'rm -f "$file"' EXIT
export GITHUB_EVENT_PATH=$file GITHUB_REPOSITORY=$REPOSITORY GITHUB_REF=refs/heads/$BRANCH
export GITHUB_WORKFLOW_REF=$REPOSITORY/.github/workflows/deploy.yml@refs/heads/$BRANCH
export GITHUB_JOB=rollout GITHUB_EVENT_NAME=push GRACE=0
# The guard has to kill whoever called it, which is what stops a job for good
lets_in() { [[ "$(env "$@" bash -c 'guard.sh > /dev/null; echo "goes on, $?"' 2> /dev/null)" = 'goes on, 0' ]]; }
stops() { [[ -z "$(env "$@" bash -c 'guard.sh > /dev/null; echo "goes on"' 2> /dev/null)" ]]; }
echo '{"repository":{"private":true}}' > "$file"
lets_in A=1 || fail 'The guard stops the right job.'
for field in GITHUB_REPOSITORY GITHUB_REF GITHUB_WORKFLOW_REF GITHUB_JOB GITHUB_EVENT_NAME GITHUB_EVENT_PATH; do
  stops "$field=/other" || fail "The guard ignores $field."
done
echo '{"repository":{"private":false}}' > "$file"
stops A=1 || fail 'The guard lets a public repository in.'
echo "✓ Only the job rollout of $REPOSITORY gets in"

relay=http://127.0.0.1:8080
ask() { curl --silent --max-time 30 --write-out '%{http_code}' --output "$file" "$@" || true; }
[[ "$(ask --request POST "$relay/rollout")" = 400 ]] || fail 'The relay takes a rollout without a version.'
for host in 127.0.0.1:443 dokploy:3000 example.com:443 api.github.com:22 codeload.github.com:443; do
  [[ "$(ask --request CONNECT --request-target "$host" "$relay")" = 403 ]] || fail "The relay opens a tunnel to $host."
done
[[ "$(curl --silent --max-time 15 --output /dev/null --write-out '%{http_code}' https://api.github.com/zen)" =~ ^[24] ]] ||
  fail 'GitHub is out of reach.'
echo '✓ The relay lets it through to GitHub and nowhere else'

[[ "$(ask "$relay/dokploy")" = 200 ]] || fail "$(cat "$file")"
echo '✓ Dokploy answers. Whether it knows the webhook shows in the first deployment.'
if [[ "$(ask "$relay/version")" = 200 ]]; then
  echo "✓ The site runs version $(cat "$file")"
else
  echo "– $(cat "$file") That is fine before the first deployment."
fi
