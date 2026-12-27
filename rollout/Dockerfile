# The GitHub runner on the server, with nothing in it but what it takes to pass on a message.
FROM ubuntu:24.04

RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates curl jq libicu74 socat \
  && rm -rf /var/lib/apt/lists/* \
  && useradd --create-home --uid 1001 runner

# Only the first version. After that the runner keeps itself up to date in its volume.
ARG VERSION=2.339.1
ARG SHA256_amd64=54f810059f43463d2caf9d57fec2fc04fab8f57fd207c6d77be57ff7f07ba11f
ARG SHA256_arm64=e281e58381a03c67a5f4387b0323ac57c879e24872a46e14570b1ef0690f49d0
ARG TARGETARCH
USER runner
WORKDIR /home/runner/actions
RUN case "$TARGETARCH" in \
    amd64) arch=x64 sha256=$SHA256_amd64 ;; \
    arm64) arch=arm64 sha256=$SHA256_arm64 ;; \
    *) echo "There is no runner for $TARGETARCH" >&2; exit 1 ;; \
  esac \
  && curl -fsSL --retry 3 -o /tmp/runner.tar.gz \
    "https://github.com/actions/runner/releases/download/v$VERSION/actions-runner-linux-$arch-$VERSION.tar.gz" \
  && echo "$sha256  /tmp/runner.tar.gz" | sha256sum --check --quiet \
  && tar -xzf /tmp/runner.tar.gz \
  && rm /tmp/runner.tar.gz

COPY --chmod=0555 start.sh guard.sh register.sh check.sh /usr/local/bin/
ENV https_proxy=http://127.0.0.1:8080 no_proxy=127.0.0.1,localhost \
  ACTIONS_RUNNER_HOOK_JOB_STARTED=/usr/local/bin/guard.sh
ENTRYPOINT ["start.sh"]
CMD ["./run.sh"]
