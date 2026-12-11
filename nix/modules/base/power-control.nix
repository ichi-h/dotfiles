{
  config,
  lib,
  pkgs,
  ...
}:
let
  user = "powerctl";
  publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC5Zk7xAsXugu0DpGW0s42S94X0W8GlXBdBMqL0U/1no";
  actions = [
    "poweroff"
    "suspend"
    "reboot"
  ];
  systemctl = "${config.systemd.package}/bin/systemctl";
  dispatch = pkgs.writeShellScript "power-control-ssh" ''
    case "''${SSH_ORIGINAL_COMMAND-}" in
      ${lib.concatStringsSep "|" actions})
        exec ${config.security.wrapperDir}/sudo -n -- ${systemctl} "$SSH_ORIGINAL_COMMAND"
        ;;
      *)
        printf '%s\n' 'Allowed commands: ${lib.concatStringsSep ", " actions}' >&2
        exit 1
        ;;
    esac
  '';
in
{
  assertions = [
    {
      assertion =
        publicKey == "" || builtins.match "ssh-ed25519 [A-Za-z0-9+/]+={0,2}( [^\r\n]*)?" publicKey != null;
      message = "POWER_CONTROL_SSH_PUBLIC_KEY must be empty or contain one ssh-ed25519 public key.";
    }
  ];

  users.groups.${user} = { };
  users.users.${user} = {
    isSystemUser = true;
    group = user;
    shell = pkgs.bash;
    openssh.authorizedKeys.keys = lib.optional (publicKey != "") publicKey;
  };

  services.openssh.settings.AllowUsers = [ user ];
  services.openssh.extraConfig = lib.mkAfter ''
    Match User ${user}
      AuthenticationMethods publickey
      AuthorizedKeysFile /etc/ssh/authorized_keys.d/%u
      ForceCommand ${dispatch}
      DisableForwarding yes
      PermitTTY no
      PermitUserRC no
  '';

  security.sudo.extraRules = [
    {
      users = [ user ];
      runAs = "root";
      commands = map (action: {
        command = "${systemctl} ${action}";
        options = [
          "NOPASSWD"
          "NOSETENV"
        ];
      }) actions;
    }
  ];
}
