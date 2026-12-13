{
  vars,
  impurelibs,
  ...
}:
{
  imports = [
    ../../modules/darwin/core.nix
    ../../modules/darwin/brew/core.nix
    ../../modules/darwin/brew/extra.nix
  ];

  users.users.${impurelibs.secrets.username}.home = "/Users/${impurelibs.secrets.username}";

  # Used for backwards compatibility, please read the changelog before changing.
  # $ darwin-rebuild changelog
  system.stateVersion = 6;

  networking = {
    hostName = "koharubi"; # Define your hostname.
    computerName = "koharubi";
  };

  # The platform the configuration will be used on.
  nixpkgs.hostPlatform = "aarch64-darwin";
}
