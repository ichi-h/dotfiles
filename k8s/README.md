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

Development sandbox images for AI coding agents, built with Nix.

- `base-image`: Nix and common development tools.
- `pi-image`: The base image plus Pi, without custom skills, extensions, or personal settings.

### Build and test locally

Run these commands from the repository root on Linux with Nix flakes enabled and Docker running.

#### Base image

```sh
docker load -i "$(nix build --no-link --print-out-paths path:.#base-image)"
docker run --rm dev-sandbox-base:local bash -ec 'git --version; nix --version'
```

#### Pi image

```sh
docker load -i "$(nix build --no-link --print-out-paths path:.#pi-image)"
docker run --rm dev-sandbox-pi:local pi --version
```
