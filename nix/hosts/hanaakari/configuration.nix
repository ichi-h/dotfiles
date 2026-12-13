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
    ../../modules/base
    ../../modules/coredns
    ../../modules/k8s/node.nix
    ../../modules/nginx/k8s-port-forward
    # ../../modules/desktop
    wolModule
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelModules = [
    "ceph"
    "rbd"
  ];

  networking = {
    hostName = "hanaakari"; # Define your hostname.
    networkmanager.unmanaged = [ interface ];
    interfaces.enp1s0 = {
      ipv4.addresses = [
        {
          address = impurelibs.secrets.ip-address-hanaakari.private;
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

  users.users."${impurelibs.secrets.username}".hashedPassword =
    impurelibs.secrets.hashed-user-passwd-hanaakari;

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "25.05"; # Did you read the comment?
}
