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
    ../base/home.nix
    ./base
  ];
  home.homeDirectory = "/home/${impurelibs.secrets.username}";
}
