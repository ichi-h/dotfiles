FROM node:24-trixie-slim AS node

FROM debian:trixie-slim AS common

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
    bash \
    ca-certificates \
    coreutils \
    curl \
    diffutils \
    fd-find \
    file \
    findutils \
    gh \
    git \
    grep \
    gzip \
    jq \
    nix-bin \
    openssh-client \
    patch \
    python3 \
    ripgrep \
    sed \
    tar \
    unzip \
    xz-utils \
    zip \
    && rm -rf /var/lib/apt/lists/*

COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx \
    && ln -s /usr/bin/fdfind /usr/local/bin/fd \
    && npm install --global --no-audit --no-fund --cache /tmp/npm-cache @ast-grep/cli \
    && rm -rf /tmp/npm-cache \
    && groupadd --gid 1000 sandbox \
    && useradd --uid 1000 --gid 1000 --create-home --shell /bin/bash sandbox \
    && install -d -o sandbox -g sandbox /workspace /nix/store /nix/var/nix /nix/var/log/nix

# Use single-user Nix inside the container without a daemon or nested build sandbox.
RUN install -d /etc/nix \
    && printf '%s\n' 'experimental-features = nix-command flakes' \
        'build-users-group =' 'sandbox = false' > /etc/nix/nix.conf

COPY proxy.sh /etc/profile.d/github-gateway.sh
# Debian reads bash.bashrc for interactive non-login Bash shells.
RUN printf '\n. /etc/profile.d/github-gateway.sh\n' >> /etc/bash.bashrc

ENV HOME=/home/sandbox \
    SHELL=/bin/bash \
    TERM=xterm-256color \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    BASH_ENV=/etc/profile.d/github-gateway.sh

USER 1000:1000
WORKDIR /workspace
CMD ["/bin/sleep", "infinity"]

FROM common AS base
COPY hermes.gitconfig /etc/gitconfig

FROM common AS pi
COPY pi.gitconfig /etc/gitconfig
COPY --chmod=755 pi-attempt.py /usr/local/bin/pi-attempt
COPY pi-attempt-events.mjs /usr/local/bin/pi-attempt-events.mjs

USER root
RUN npm install --global --no-audit --no-fund --cache /tmp/npm-cache @earendil-works/pi-coding-agent@1.12.0 \
    && rm -rf /tmp/npm-cache

COPY --chown=1000:1000 pi/ /home/sandbox/.pi/agent/
USER 1000:1000

RUN <<'EOF'
set -eu
export npm_config_cache=/tmp/pi-npm-cache

# Extensions
pi install npm:pi-lens@4.8.0
pi install npm:pi-subagents@0.91.0

# Skills
# export DISABLE_TELEMETRY=1
# npx --yes skills@1.12.2 add mattpocock/skills --global --yes --agent pi --skill grilling

rm -rf "$npm_config_cache"
EOF
