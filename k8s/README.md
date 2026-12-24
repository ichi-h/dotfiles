# Kubernetes

## Dev usage

```sh
nix develop # or write `use flake` in .envrc

touch key.txt # edit secret key

# Create Kind cluster.
./scripts/create-kind-cluster.sh

# Apply Helmfiles.
helmfile -e dev apply

# Download available Helm Chart values.
helm inspect values {helm_chart} > {file_name}.yaml

# Encrypt and edit secrets.
helm secrets encrypt -i secrets/{environment}-secrets.yaml
helm secrets edit secrets/{environment}-secrets.yaml

# Port Forwarding
kubectl --context kind-kind -n traefik port-forward --address 127.0.0.1 svc/traefik 8443:443 8080:80
```

## Prod usage

```sh
nix develop # or write `use flake` in .envrc

touch key.txt # edit secret key

# Deploy Helmfiles.
./deploy-prod.sh

# Create backup.
velero backup create app-backup --include-namespaces default,traefik

# Get backup list.
velero backup get

# Restore backup.
velero restore create --from-backup app-backup --restore-volumes

# Delete backup.
velero backup delete app-backup --confirm
```

## Update Hermes Agent

```sh
# Check the current and latest image tags and digests.
./scripts/update-hermes-agent.sh

# Update image.tag in releases/hermes-agent/base-values.yaml without deploying.
./scripts/update-hermes-agent.sh --write
```

## dev-sandbox-images

Development sandbox images for AI coding agents, based on `debian:trixie-slim`.

- `base`: Common development tools and single-user Nix with flakes enabled.
- `pi`: The base image plus Pi, without custom skills, extensions, or personal settings.

### Build and test locally

Run these commands from the `k8s/` directory with Docker running.

#### Base image

```sh
# Build image
docker build --target base -t dev-sandbox-base:local releases/opensandbox/images

# Check version
docker run -d --rm --name dev-sandbox-base dev-sandbox-base:local

# Run bash
docker exec -it dev-sandbox-base bash

# Stop container
docker stop dev-sandbox-base

# Remove image
docker rmi dev-sandbox-base:local
```

#### Pi image

```sh
# Build image
docker build --target pi -t dev-sandbox-pi:local releases/opensandbox/images

# Check version
docker run -d --rm --name dev-sandbox-pi dev-sandbox-pi:local

# Run bash
docker exec -it dev-sandbox-pi bash

# Stop container
docker stop dev-sandbox-pi

# Remove image
docker rmi dev-sandbox-pi:local
```

Both images can run `nix flake` and `nix build` as the `sandbox` user without a
Nix daemon. Fetching remote flake inputs and binary caches still requires network
access to those endpoints.

### GitHub gateway

When the gateway is enabled, OpenSandbox mounts its CA at `/etc/github-gateway/ca.crt`.
Bash loads the proxy settings from `/etc/profile.d/github-gateway.sh` and only enables
them when the CA is present. For a direct invocation that needs the gateway, run it
through Bash (for example, `bash -c 'gh repo view'`). The ConfigMap no longer
provides `/etc/github-gateway/proxy.sh`.
