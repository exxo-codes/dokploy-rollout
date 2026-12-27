#!/usr/bin/env bash
# Runs before every job on this runner. A label only picks the runner. This looks at the job itself.
set -eo pipefail # not -u: what is unset has to be refused, too

refuse() {
  echo "::error::$1"
  # A failed hook alone does not stop steps with "if: always()". A dead worker does.
  sleep "${GRACE:-3}" # until the message has reached GitHub
  kill -KILL "$PPID"
  exit 1
}

if [[ "${GITHUB_REPOSITORY,,}" != "${REPOSITORY,,}" ||
      "${GITHUB_WORKFLOW_REF,,}" != "${REPOSITORY,,}/.github/workflows/deploy.yml@refs/heads/${BRANCH,,}" ||
      "$GITHUB_REF" != "refs/heads/$BRANCH" ||
      "$GITHUB_JOB" != rollout ||
      ! "$GITHUB_EVENT_NAME" =~ ^(push|workflow_dispatch)$ ]]; then
  refuse "Only the job rollout of deploy.yml on $BRANCH runs here."
fi

# In a public repository anyone can open a pull request that asks for this runner.
if ! jq --exit-status '.repository.private' "$GITHUB_EVENT_PATH" > /dev/null; then
  refuse 'This runner is for private repositories only. rollout/README.md says why.'
fi
