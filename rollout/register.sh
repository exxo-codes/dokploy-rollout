#!/usr/bin/env bash
# Signs this runner in with GitHub, once. Reads the token from the terminal or from a pipe.
set -euo pipefail

read -rsp 'Registration token: ' ACTIONS_RUNNER_INPUT_TOKEN || [[ -n "$ACTIONS_RUNNER_INPUT_TOKEN" ]]
export ACTIONS_RUNNER_INPUT_TOKEN
./config.sh --unattended --replace --url "https://github.com/$REPOSITORY" \
  --name dokploy-rollout --labels dokploy-rollout --no-default-labels --work _work
