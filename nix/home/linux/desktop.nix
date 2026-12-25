{
  config,
  pkgs,
  vars,
  impurelibs,
  ...
}:
{
  imports = [
    ../base/cli/core.nix
    ../base/cli/dev.nix
    ../base/gui
    ../base/home.nix
    ./base
    ./gui
  ];

  nixpkgs.config.allowUnfree = true;

  home.homeDirectory = "/home/${impurelibs.secrets.username}";
}
