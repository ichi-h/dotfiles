{
  config,
  lib,
  pkgs,
  vars,
  impurelibs,
  ...
}:
{
  imports = [
    ../base/cli
    ../base/home.nix
  ];

  nixpkgs.config.allowUnfree = true;

  # nix-darwin's zsh startup does not load Homebrew's /etc/paths.d entry.
  programs.zsh.envExtra = lib.mkAfter ''
    if [[ -x /opt/homebrew/bin/brew ]]; then
      [[ ":$PATH:" == *:/opt/homebrew/bin:* ]] || path+=(/opt/homebrew/bin)
      [[ ":$PATH:" == *:/opt/homebrew/sbin:* ]] || path+=(/opt/homebrew/sbin)
    fi
  '';

  home = {
    homeDirectory = "/Users/${impurelibs.secrets.username}";
    file.".config/karabiner/karabiner.json" = {
      source = ./karabiner.json;
    };
  };
}
