#!/usr/bin/env bash
# Installs a real Dokploy on this machine and deploys to it through rollout/, the way a server does.
# Takes over Docker's swarm and the ports 80, 443, 3000 and 5000, so only for machines to throw away:
#   CI=true test/dokploy.sh [VERSION]     VERSION is a tag of dokploy/dokploy, otherwise latest
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${CI:-}" = true ]] || { sed -n '2,4s/^# *//p' "$0" >&2; exit 1; }

dokploy=dokploy/dokploy:${1:-latest}
image=127.0.0.1:5000/demo/app
work=$(mktemp -d)
# For kernels without IPVS: ENDPOINT_MODE=dnsrr
mode=${ENDPOINT_MODE:-vip}

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
fail() {
  echo "✗ $*" >&2
  docker service logs --raw --tail 20 dokploy >&2 || true
  exit 1
}
api() { # METHOD ROUTE [JSON]
  curl -q --silent --show-error --noproxy '*' --max-time 60 --cookie "$work/cookies" --cookie-jar "$work/cookies" \
    --request "$1" --header 'Content-Type: application/json' --header 'Origin: http://127.0.0.1:3000' \
    ${3:+--data "$3"} "http://127.0.0.1:3000/api/$2"
}
site() { # HOST: "200 v1"
  curl -q --silent --noproxy '*' --max-time 5 --output /dev/null --write-out '%{http_code} %header{x-version}' \
    --header "Host: $1" http://127.0.0.1/healthz || true
}

say "Installing $dokploy"
if ! docker service inspect dokploy > /dev/null 2>&1; then
  docker swarm init --advertise-addr 127.0.0.1 > /dev/null
  docker network create --driver overlay --attachable dokploy-network > /dev/null
  openssl rand -hex 16 | docker secret create postgres - > /dev/null
  sudo mkdir -p /etc/dokploy
  docker service create --quiet --detach --name dokploy-postgres --network dokploy-network --endpoint-mode "$mode" \
    --env POSTGRES_USER=dokploy --env POSTGRES_DB=dokploy --env POSTGRES_PASSWORD_FILE=/run/secrets/postgres \
    --secret postgres postgres:16 > /dev/null
  docker service create --quiet --detach --name dokploy --network dokploy-network --endpoint-mode "$mode" \
    --mount type=bind,source=/var/run/docker.sock,target=/var/run/docker.sock \
    --mount type=bind,source=/etc/dokploy,target=/etc/dokploy \
    --mount type=volume,source=dokploy,target=/root/.docker \
    --publish published=3000,target=3000,mode=host \
    --env ADVERTISE_ADDR=127.0.0.1 --env POSTGRES_PASSWORD_FILE=/run/secrets/postgres --secret postgres \
    "$dokploy" > /dev/null
fi
for _ in {1..90}; do
  [[ "$(api GET health 2> /dev/null)" != *ok* ]] || break
  sleep 2
done
[[ "$(api GET health)" = *ok* ]] || fail 'Dokploy does not start.'
[[ "$(docker service inspect --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' dokploy)" = "$dokploy"* ]] ||
  fail 'This machine already has another version of Dokploy.'
if ! docker inspect dokploy-traefik > /dev/null 2>&1; then
  docker run --detach --name dokploy-traefik --network dokploy-network --publish 80:80 --publish 443:443 \
    --volume /etc/dokploy/traefik/traefik.yml:/etc/traefik/traefik.yml \
    --volume /etc/dokploy/traefik/dynamic:/etc/dokploy/traefik/dynamic \
    --volume /var/run/docker.sock:/var/run/docker.sock:ro traefik:v3 > /dev/null
fi
login='"email":"admin@example.com","password":"Only-for-this-test-1"'
api POST auth/sign-up/email "{$login,\"name\":\"Test\",\"lastName\":\"Test\"}" > /dev/null || true
api POST auth/sign-in/email "{$login}" > /dev/null
environment=$(api POST project.create '{"name":"test","description":""}' | jq --raw-output .environment.environmentId)
[[ "$environment" != null ]] || fail 'No project.'

say 'Building three versions of the example, the last one broken'
docker inspect registry > /dev/null 2>&1 || docker run --detach --name registry --publish 127.0.0.1:5000:5000 registry:3 > /dev/null
for version in v1 v2; do docker build --quiet --build-arg VERSION=$version --tag "$image:$version" . ; done
docker build --quiet --tag "$image:broken" - <<< "FROM $image:v2
ENV VERSION=broken
CMD [\"node\", \"-e\", \"setTimeout(() => process.exit(1), 1000)\"]"
for version in v1 v2 broken; do docker push --quiet "$image:$version" > /dev/null; done

say 'Creating the application and installing rollout/ next to it'
app=$(api POST application.create "{\"name\":\"app\",\"environmentId\":\"$environment\"}" | jq --raw-output .applicationId)
api POST application.saveDockerProvider "{\"applicationId\":\"$app\",\"dockerImage\":\"$image:production\",\"username\":null,\"password\":null,\"registryUrl\":null}" > /dev/null
api POST application.update "{\"applicationId\":\"$app\",\"endpointSpecSwarm\":{\"Mode\":\"$mode\"}}" > /dev/null
api POST domain.create "{\"applicationId\":\"$app\",\"domainType\":\"application\",\"host\":\"app.test\",\"path\":\"/\",\"port\":3000,\"https\":false,\"certificateType\":\"none\"}" > /dev/null
# As the README says: the first deployment by hand finds no image, but Dokploy v0.32.0 shows the webhook only after it
api POST application.deploy "{\"applicationId\":\"$app\"}" > /dev/null
hook() { # PATH
  echo "https://dokploy.example.com/api/deploy/$1" | sudo install -m 400 -o 1001 -g 1001 /dev/stdin "$work/rollout/webhook"
}
cp -R rollout "$work/"
printf '%s\n' REPOSITORY=owner/name SITE_URL=https://app.test > "$work/rollout/.env"
hook "$(api GET "application.one?applicationId=$app" | jq --raw-output .refreshToken)"
# COMPOSE_OVERRIDE: a second file for the build, where it needs a proxy
server() { docker compose --progress quiet --file "$work/rollout/compose.yaml" ${COMPOSE_OVERRIDE:+--file "$COMPOSE_OVERRIDE"} "$@"; }
server build --quiet runner
server up --detach relay
server run --rm --no-TTY runner check.sh || fail 'The check does not pass.'

# What GitHub does, without GitHub
steps="set -e
$(node test/step.mjs rollout 'Tell Dokploy')
$(node test/step.mjs rollout 'Wait for the new version')"
deploy() { # VERSION [SECONDS]
  docker buildx imagetools create --prefer-index=false --tag "$image:production" "$image:$1" 2> /dev/null
  server run --rm --no-TTY --env VERSION="$1" --env GITHUB_STEP_SUMMARY=/dev/null runner bash -c "${steps/+ 600/+ ${2:-60}}" 2>&1
}

say 'The first version goes live'
deploy v1 || fail 'v1 does not go live.'
[[ "$(site app.test)" = '200 v1' ]] || fail "The site answers $(site app.test)."

say 'The second one replaces it, and nobody notices'
(while [[ ! -e "$work/stop" ]]; do site app.test; echo; sleep 0.05; done | sort | uniq --count > "$work/visits") &
deploy v2 || fail 'v2 does not go live.'
sleep 2
touch "$work/stop"
wait
cat "$work/visits"
[[ "$(awk '{print $2, $3}' "$work/visits" | paste -sd,)" = '200 v1,200 v2' ]] || fail 'Some visitors got no answer.'

say 'A broken one fails, and the site stays up'
! deploy broken 25 || fail 'The job calls a broken version a success.'
[[ "$(site app.test)" = '200 v2' ]] || fail "The site answers $(site app.test)."

say 'Going back'
deploy v1 || fail 'v1 does not come back.'
for _ in {1..30}; do # the site is faster than Dokploy's list
  api GET "deployment.all?applicationId=$app" | jq --raw-output '.[] | "\(.title): \(.status)"' > "$work/deployments"
  grep --quiet running "$work/deployments" || break
  sleep 1
done
cat "$work/deployments"
[[ "$(paste -sd, "$work/deployments")" = 'v1: done,broken: error,v2: done,v1: done,Manual deployment: error' ]] || fail 'Dokploy tells another story.'

say 'With Autodeploy off, the job says so'
api POST application.update "{\"applicationId\":\"$app\",\"autoDeploy\":false}" > /dev/null
deploy v2 1 | tee "$work/log" && fail 'The job takes a refusal for a success.'
grep --quiet 'Automatic deployments are disabled' "$work/log" || fail 'The job does not say why.'

say 'A service of the type Compose'
file=$(sed "s|ghcr.io/owner/name|$image|; s|app.example.com|stack.test|" examples/compose.yaml | jq --raw-input --slurp .)
stack=$(api POST compose.create "{\"name\":\"stack\",\"composeType\":\"docker-compose\",\"environmentId\":\"$environment\"}" | jq --raw-output .composeId)
hook "compose/$(api POST compose.update "{\"composeId\":\"$stack\",\"sourceType\":\"raw\",\"composeFile\":$file}" | jq --raw-output .refreshToken)"
sed -i 's/app.test/stack.test/' "$work/rollout/.env"
server up --detach --force-recreate relay
for version in v1 v2; do deploy $version || fail "$version does not go live."; done
[[ "$(site stack.test)" = '200 v2' ]] || fail "The site answers $(site stack.test)."

say "All right with $dokploy"
