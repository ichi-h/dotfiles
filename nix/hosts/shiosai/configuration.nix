# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).

{
  config,
  pkgs,
  vars,
  impurelibs,
  ...
}:
let
  interface = "enp1s0";
  wolModule = (import ../../modules/network/wakeonlan.nix) interface;
in
{
  imports = [
    ./hardware-configuration.nix
    ./hermes.nix
    ../../modules/base
    ../../modules/k8s/node.nix
    wolModule
  ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelModules = [
    "ceph"
    "rbd"
  ];

  networking = {
    hostName = "shiosai"; # Define your hostname.
    networkmanager.unmanaged = [ interface ];
    interfaces.enp1s0 = {
      ipv4.addresses = [
        {
          address = impurelibs.secrets.ip-address-shiosai.private;
          prefixLength = 24;
        }
      ];
    };
    defaultGateway = vars.default-gateway;
    nameservers = [
      vars.default-gateway
      "8.8.8.8"
    ];
  };

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  users.users."${impurelibs.secrets.username}".hashedPassword =
    impurelibs.secrets.hashed-user-passwd-shiosai;

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.11"; # Did you read the comment?
}
