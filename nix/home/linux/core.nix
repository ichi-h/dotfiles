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
    ../base/home.nix
    ./base
  ];
  home.homeDirectory = "/home/${impurelibs.secrets.username}";
}
