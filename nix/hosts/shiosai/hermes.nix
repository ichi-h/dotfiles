{ pkgs, ... }:
{
  users.users.hermes = {
    isNormalUser = true;
    description = "Hermes development account";
    shell = pkgs.bashInteractive;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINdFzBeIYjCkJmxmiFZicyoyGRcmwEz1EGfIXbpi8LMi"
    ];
  };

  services.openssh.settings.AllowUsers = [ "hermes" ];
  services.openssh.extraConfig = ''
    Match User hermes
      DisableForwarding yes
    Match all
  '';
}
