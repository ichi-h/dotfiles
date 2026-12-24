{
  description = "home-server";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        overlays = [
          (final: prev: rec {
            kubernetes-helm-wrapped = prev.wrapHelm prev.kubernetes-helm {
              plugins = with prev.kubernetes-helmPlugins; [
                helm-diff
                helm-secrets
              ];
            };
          })
        ];
        pkgs = import nixpkgs { inherit system overlays; };
        # Upstream only distributes the charts as source with file:// dependencies.
        opensandboxSource = pkgs.fetchurl {
          url = "https://codeload.github.com/opensandbox-group/OpenSandbox/tar.gz/refs/tags/release-1.3.1";
          hash = "sha256-dOeNg1stTZ3ysod+nC9Iu91or65KZJ8700om/tTv+w4=";
        };
        opensandboxChart = pkgs.runCommand "opensandbox-1.3.1" { } ''
          tar xzf ${opensandboxSource} --strip-components=3 --wildcards '*/manifests/charts/*'
          # Replace the server's unconditional cluster-wide grants with a local Role.
          rm server/templates/rbac.yaml
          # Keep the controller's leader election Role, scope its manager binding.
          manager='  name: {{ include "opensandbox.managerRoleName" . }}'
          substituteInPlace controller/templates/clusterrolebinding.yaml \
            --replace-fail $'kind: ClusterRoleBinding\nmetadata:\n'"$manager" \
                           $'kind: RoleBinding\nmetadata:\n  namespace: opensandbox\n'"$manager"
          mkdir -p opensandbox/charts
          mv base controller server ingress-gateway node-agent fast-sandbox opensandbox/charts/
          mv opensandbox "$out"
        '';
      in
      {
        devShells.default = pkgs.mkShell {
          OPENSANDBOX_CHART = opensandboxChart;
          packages = with pkgs; [
            curl
            jq
            kind
            kubectl
            kubernetes-helm-wrapped
            helmfile-wrapped
            kustomize
            k9s
            velero
          ];
        };

        packages = {
          base-image = import ./releases/opensandbox/images/base.nix { inherit pkgs; };
          pi-image = import ./releases/opensandbox/images/pi.nix { inherit pkgs; };
        };
      }
    );
}
