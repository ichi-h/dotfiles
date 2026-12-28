{
  config,
  lib,
  pkgs,
  impurelibs,
  ...
}:
let
  inherit (config.services.helmfile-cd) mode;
  userHome = config.users.users.${impurelibs.secrets.username}.home;
in
{
  options.services.helmfile-cd.mode = lib.mkOption {
    type = lib.types.enum [
      "diff"
      "apply"
    ];
    default = "diff";
    description = "Helmfile action for the protected main branch.";
  };

  config = {
    systemd.timers.helmfile-cd = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnUnitInactiveSec = "1min";
        AccuracySec = "5s";
      };
    };

    systemd.services.helmfile-cd = {
      description = "Helmfile ${mode} for dotfiles/k8s (prod)";
      after = [
        "network-online.target"
        "k8s-setup.service"
      ];
      wants = [ "network-online.target" ];
      path = with pkgs; [
        bash
        config.nix.package
        curl
        direnv
        gitMinimal
        gnutar
        nodejs
        util-linux
      ];
      environment = {
        DISCORD_WEBHOOK_URL = impurelibs.secrets.discord-webhook-url;
        HOME = "/var/lib/helmfile-cd";
        KUBECONFIG = "/etc/kubernetes/cluster-admin.kubeconfig";
      };
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        StateDirectory = "helmfile-cd";
        StateDirectoryMode = "0700";
        LoadCredential = "age-key:${userHome}/dotfiles/k8s/key.txt";
        PrivateTmp = true;
        UMask = "0077";
        TimeoutStartSec = "45min";
      };
      script = ''
        exec ${pkgs.bash}/bin/bash ${./helmfile-cd.sh} ${mode} https://github.com/ichi-h/dotfiles.git ${./helmfile-discord.mjs}
      '';
    };
  };
}
