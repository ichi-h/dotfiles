{ pkgs }:
import ./base.nix {
  inherit pkgs;
  name = "dev-sandbox-pi";
  username = "sandbox";
  extraPackages = [ pkgs.pi-coding-agent ];
}
