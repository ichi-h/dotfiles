{ pkgs, ... }:
{
  imports = [
    ./direnv
    ./git
    ./herdr
    ./neovim
    ./node
    ./theme-color
    # ./tmux
    ./zsh
  ];

  home.packages = with pkgs; [
    curl
    fastfetch
    tree
    wakeonlan
    bashInteractive
    python3
  ];
}
