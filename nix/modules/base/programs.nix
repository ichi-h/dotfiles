{
  programs = {
    git = {
      enable = true;
    };
    neovim = {
      enable = true;
      defaultEditor = true;
      viAlias = true;
      vimAlias = true;
    };
    zsh = {
      enable = true;
    };
    # Run unpatched dynamic binaries on NixOS.
    nix-ld = {
      enable = true;
    };
  };
}
