<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.svg"><img src="docs/hero-light.svg" alt="dokploy-rollout. Builds on GitHub, not on your server. Deploys to Dokploy, reachable or not. Waits until your site runs it. Green means live." width="828"></picture></p>

<p align="center">
<a href="../../actions/workflows/test.yml"><img src="../../actions/workflows/test.yml/badge.svg" alt="Test"></a><br>
<a href="#how-it-works">How it works</a> · <a href="#setup">Setup</a> · <a href="#going-back">Going back</a> · <a href="rollout/README.md">The runner</a>
</p>

Deploy to [Dokploy](https://dokploy.com) from GitHub Actions, and get a green check only when your site really runs the new version. Works for a Dokploy that nobody can reach from outside, too.

A deploy step with `curl --fail` and Dokploy's webhook URL looks finished, but it goes green in cases where nothing was deployed. Dokploy refuses some calls with status 301, which `curl --fail` takes for a success. And its 200 only means "queued": whether the new container ever starts is decided later.

<p align="center">
<picture><source media="(prefers-color-scheme: dark)" srcset="docs/curl-dark.svg"><img src="docs/curl-light.svg" alt="A step with curl --fail: Dokploy answers 301, Branch Not Match, and the job Deploy is green although nothing was deployed." width="412"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="docs/rollout-dark.svg"><img src="docs/rollout-light.svg" alt="The same refusal with dokploy-rollout: the job Deploy is red and says Dokploy answers 301: Branch Not Match." width="412"></picture>
</p>

## How it works

This is a workflow to copy into your repository. It runs after every push.

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/how-dark.svg"><img src="docs/how-light.svg" alt="On GitHub: build the image, try it out, push it to GitHub’s registry. On your server: Dokploy starts v2 next to v1, and your site answers with the new version. Only now the run turns green." width="828"></picture></p>

The image gets a name like `20270101-1200-1a2b3c4`, which you can go back to at any time, and the name `production`, which Dokploy runs. The last step asks your site for its version until the new one has answered three times in a row.

There is no Dokploy API key involved. All the workflow gets is the webhook of one service, which can do one thing: deploy that service again.

## Which way fits you

<p align="center">
<a href="#setup"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/webhook-dark.svg"><img src="docs/webhook-light.svg" alt="Way 1, the webhook: GitHub calls Dokploy. For a Dokploy that can be reached from the internet. One secret, two variables, done." width="412"></picture></a>
<a href="rollout/README.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/runner-dark.svg"><img src="docs/runner-light.svg" alt="Way 2, the runner: a runner next to your Dokploy asks GitHub for work and tells Dokploy to deploy. For a Dokploy behind Cloudflare, a VPN or a firewall. Opens no port." width="412"></picture></a>
</p>

With way 2, a small container on your server fetches its jobs from GitHub, and GitHub never gets the webhook or the URL of your Dokploy. It is for private repositories only, [here is why](rollout/README.md#what-it-can-and-cannot-do). Other answers to an unreachable Dokploy are under [When Dokploy is not reachable](#when-dokploy-is-not-reachable).

## Setup

You need Dokploy v0.31.8 or newer. Older ones call a deployment done before the container has started, and versions before v0.31.1 have [serious security holes](https://cve.threatint.com/CVE/CVE-2026-129989).

### 1. Your repository

Copy [`.github/workflows/deploy.yml`](.github/workflows/deploy.yml) into it and adjust the two values under `env`, the port and the path. Change `branches` as well if yours is not called `main`, and `runs-on` of the first job if your server has an ARM processor.

Then your container has to say which version it is. It gets the version as the build argument `VERSION`, and shows it at the path, with status 200, either as the header `X-Version` or as a page that holds nothing else:

```dockerfile
# An application that sends process.env.VERSION, or whatever your language calls it, as X-Version
ARG VERSION
ENV VERSION=$VERSION
```

```dockerfile
# A static site with nginx. The path is /version.txt
ARG VERSION
RUN echo "$VERSION" > /usr/share/nginx/html/version.txt
```

Give the image a `HEALTHCHECK` as well. With it, Dokploy starts the new container next to the old one and switches over once the new one is healthy. Without it, visitors may hit a container that is still starting, and a version that crashes takes your site down. The [`Dockerfile`](Dockerfile) and [`app/`](app/server.mjs) here show both in a few lines.

Push. The workflow builds the image and tries it out. The run turns green with a warning, because nothing is deployed until step 3.

### 2. Dokploy

Create an **Application** and open its **Settings**. The names here are those of v0.32.0, in older versions the pages are called General and Domains.

- **Docker image** is the source, not Repository. Otherwise Dokploy also deploys on its own after each push, before the image exists. Enter `ghcr.io/owner/name:production`, all in lower case.
- **Registry URL, Username, Password** are only for a private image: `ghcr.io`, your GitHub name and a [classic token](https://github.com/settings/tokens/new?scopes=read:packages&description=Dokploy) with nothing but `read:packages`. Once it has expired, nothing can be deployed until you enter a new one.
- **Autodeploy** stays on. The webhook does not work without it.
- **Add domain** asks for the container port. That is the same number as `PORT` in `deploy.yml`.
- **Add port** is not needed. If you do publish one, keep the mode Ingress. With Host, the new container cannot start next to the old one.

Press **Deploy** once. That fails, because there is no image yet, but only then does Dokploy show the webhook: under **Deployments**, in the menu **…** next to **History**, as **Copy webhook URL**.

For a service of the type **Compose**, see [below](#services-of-the-type-compose).

### 3. Connect the two

**Way 1, the webhook.** In your repository under **Settings > Secrets and variables > Actions**:

| | Name | Value |
| --- | --- | --- |
| Secret | `DOKPLOY_WEBHOOK_URL` | the URL you just copied |
| Variable | `SITE_URL` | `https://app.example.com` |
| Variable | `DEPLOY_VIA` | `webhook` |

Treat the webhook URL like a password. Whoever knows it can deploy, and opening it in a browser is enough.

**Way 2, the runner.** Follow [`rollout/README.md`](rollout/README.md), which takes about ten minutes on the server. After that, the variable `DEPLOY_VIA` with the value `runner` is all GitHub needs.

Now start the workflow by hand under **Actions > Deploy > Run workflow**. From here on, a push is enough.

## Going back

**Actions > Deploy > Run workflow**, and enter the version you want back. You find all of them in the summary of earlier runs and under **Packages**. Nothing is built again: `production` points to the old image, Dokploy deploys it, and the run waits until it is live. If the failed run is still waiting, cancel it first, because only one runs at a time.

## When a deployment fails

If your image has a `HEALTHCHECK` and the new container does not become healthy, Dokploy leaves the old one running and your visitors notice nothing.

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/visitors-dark.svg"><img src="docs/visitors-light.svg" alt="v1 keeps running while v2 starts, then v2 takes over. v3 never gets healthy and is taken away, while v2 keeps running. Every visit gets an answer." width="828"></picture></p>

**Still, do not leave it at that.** `production` now names the broken image, and your server fetches it the next time it has to create the container again, for example after a reboot. Push a fix, or go back.

What the run says, and what it means:

| Message | What to do |
| --- | --- |
| `Dokploy answers 400: Automatic deployments are disabled…` | Switch **Autodeploy** on. |
| `Dokploy answers 404: … Not Found` | The webhook was regenerated or the service deleted. Copy the URL again. |
| `Dokploy answers 301: Branch Not Match` | Your service comes from a Git repository, and there it waits for another branch. |
| `Dokploy answers 301: Watch Paths Not Match` | Empty the **Watch Paths** of the service. |
| `Something in front of Dokploy answered…` | See [When Dokploy is not reachable](#when-dokploy-is-not-reachable). Also check that the URL starts with `https`. |
| `After 10 minutes … does not run …` | Dokploy shows why under **Deployments** and **Logs**. Most often the server may not read the image (`denied`), or the container needs a variable that is only missing there. |
| the same, with `answers "HTTP/2 403"` | A bot check in front of your site stops GitHub. Way 2 asks your site from inside and does not run into it. |

## When Dokploy is not reachable

GitHub's machines come from data centers, and that is what bot checks look for. Cloudflare's Bot Fight Mode answers them with "Just a moment…", and on the free plan [there is no exception for a single path](https://developers.cloudflare.com/bots/get-started/bot-fight-mode/). Things that help:

- **The runner in [`rollout/`](rollout/README.md).** Nothing has to be reachable, not even the webhook.
- **Cloudflare Access, as long as no bot check is on:** open the Access application of your panel and add `/api/deploy/*` under **Destinations > Manage public paths**, then save it. The rest of the panel stays behind the login, and the webhook URL is then the only thing that protects this path.
- **Tailscale:** let the job join your network with [Tailscale's action](https://github.com/tailscale/github-action), then call the webhook there.
- **Any other self-hosted runner.** Look at what it can reach before you do that. Many get Docker's socket, and with it the whole server.

We did not find another template that puts the runner behind a relay the way `rollout/` does. If you know one, open an issue and it goes on this list.

## Services of the type Compose

[`examples/compose.yaml`](examples/compose.yaml) is a complete one. Two things are different from an application:

- **The file needs `pull_policy: always`**, or the switch **Pull latest images on deploy** in its settings. Otherwise Dokploy keeps running the image it already has, and calls the deployment done.
- **There is a short gap at each deployment**, because Compose stops the old container before it starts the new one. A broken version does take your site down. Prefer an application for whatever your visitors see.

Paste the file as **Raw**, not from a repository, for the same reason as above. For a private image, add the registry in Dokploy's settings.

## What has been tested

[`test/dokploy.sh`](test/dokploy.sh) installs a real Dokploy on an empty machine and deploys to it through `rollout/`: a first version, a second one while visitors keep coming, a broken one and the way back, then two versions of a Compose service. [`test/webhook.test.mjs`](test/webhook.test.mjs) runs the steps of way 1 against a pretend Dokploy that accepts, refuses or hides behind a bot check. Both run after each change and every Monday, the first one with Dokploy v0.32.0 and with the newest.

If you started from a copy of this whole repository, delete `test/` and `.github/workflows/test.yml`. They test the template, not your project.

## License

[MIT](LICENSE). This is a community project, not affiliated with or endorsed by Dokploy.
