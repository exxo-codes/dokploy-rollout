# The runner on your server

For a Dokploy that GitHub cannot reach. Two small containers on your server:

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="../docs/relay-dark.svg"><img src="../docs/relay-light.svg" alt="The runner has no network, only a socket to the relay. The relay lets jobs from GitHub and logs to GitHub through, tells Dokploy to deploy this service, and asks your site which version is live. Out of the runner’s reach: the internet except GitHub, your network and other containers, Docker and the webhook itself." width="828"></picture></p>

The **runner** is GitHub's own. It asks GitHub for work, so nobody has to reach your server. It has no network, only a socket to the **relay**. The relay knows your webhook and allows three things: a connection to GitHub, a deployment of this one service, and the question which version is live.

## Install

On your computer, download this repository and copy the folder `rollout` to the server that runs Dokploy:

```sh
scp -r rollout root@your-server:/opt
```

On the server, as root:

```sh
cd /opt/rollout
cp .env.example .env
nano .env          # your repository, your site
```

Save the webhook URL of your service, [here is where to find it](../README.md#2-dokploy). Run this, paste the URL, press Enter and then Ctrl+D:

```sh
install -m 400 -o 1001 -g 1001 /dev/stdin webhook
```

Build the runner and check it. This deploys nothing:

```sh
docker compose build --pull
docker compose run --rm runner check.sh
```

```
✓ Locked in: no root, no Docker, no network
✓ Only the job rollout of owner/name gets in
✓ The relay lets it through to GitHub and nowhere else
✓ Dokploy answers. Whether it knows the webhook shows in the first deployment.
– The site does not say which version it is. That is fine before the first deployment.
```

Sign it in with GitHub. The token is in your repository under **Settings > Actions > Runners > New self-hosted runner**, in the line with `--token`. It is valid for an hour and used once:

```sh
docker compose run --rm runner register.sh
docker compose up -d
```

The runner now shows up as **Idle** on that page. Last, add the variable `DEPLOY_VIA` with the value `runner` under **Settings > Secrets and variables > Actions**.

## What it can and cannot do

**Only for private repositories.** In a public one, anyone can open a pull request that asks for your runner, and [GitHub advises against it](https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/add-runners). The guard refuses public repositories.

Before each job, `guard.sh` checks that it is the job `rollout` of `deploy.yml` on your branch, and kills everything else before its first step.

**Whoever can push to that branch decides what this job does.** The guard checks where a job comes from, not what is in it. So this is what a malicious one could do:

- deploy the current image of this one service again, and see which version is live,
- send things to GitHub, though there is nothing on the runner but its own registration,
- leave something behind in the runner's volume that is still there for the next job.

It could not reach Dokploy itself, Docker, your other containers or your network, and it could not read the webhook. If you suspect such a job, delete the runner in GitHub's settings, run `docker compose down --volumes`, and install it again. A new container alone is not enough.

The runner also needs no action from the Marketplace, and the relay leaves out the host that GitHub usually serves them from.

## Keep it running

- **The runner updates itself.** For the rest, run `docker compose pull relay && docker compose build --pull && docker compose up -d` now and then.
- **After two weeks offline GitHub forgets it.** Run `docker compose down --volumes`, take a fresh copy of this folder if yours is old, and install it again.
- **After you change `.env` or `webhook`:** `docker compose up -d --force-recreate`.
- **After you rename the repository or your account:** change `REPOSITORY` in `.env`, run `docker compose down --volumes`, and sign the runner in again as above. The image has a new address as well, which goes into Dokploy.
- **A second project** gets its own folder with another `NAME` in `.env`. Each runner belongs to one repository and one service.
- **Dokploy runs your site on another server?** The relay stays with Dokploy. Set `TRAEFIK` in `.env` to the address of the other server.
- **Remove it:** `docker compose down --volumes`, delete the folder, and delete the runner in GitHub's settings.

If something is wrong, `docker compose run --rm runner check.sh` usually says what, and `docker compose logs` shows whether the runner is connected.
