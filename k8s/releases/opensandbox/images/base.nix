{
  pkgs,
  name ? "dev-sandbox-base",
  username ? "sandbox",
  homeDirectory ? "/home/${username}",
  extraPackages ? [ ],
  extraCommands ? "",
}:
let
  uid = "1000";
  gid = "1000";
  sslCertFile = "/etc/ssl/certs/ca-certificates.crt";
in
pkgs.dockerTools.buildLayeredImage {
  inherit name;
  tag = "local";
  includeNixDB = true;
  contents = [
    (pkgs.buildEnv {
      name = "${name}-runtime";
      paths =
        extraPackages
        ++ (with pkgs; [
          ast-grep
          bashInteractive
          coreutils
          curl
          diffutils
          fd
          file
          findutils
          gawk
          git
          gnumake
          gnugrep
          gnused
          gnutar
          gzip
          jq
          less
          nix
          nodejs
          ncurses
          openssh
          patch
          python3
          ripgrep
          tree
          unzip
          xz
          zip
        ]);
      pathsToLink = [
        "/bin"
        "/share/terminfo"
      ];
    })
    pkgs.dockerTools.caCertificates
    pkgs.dockerTools.usrBinEnv
    (pkgs.dockerTools.fakeNss.override {
      extraPasswdLines = [ "${username}:x:${uid}:${gid}:${username}:${homeDirectory}:/bin/bash" ];
      extraGroupLines = [ "${username}:x:${gid}:" ];
    })
  ];
  extraCommands = ''
    mkdir -p .${homeDirectory} ./workspace ./tmp ./etc/nix ./nix/var/log/nix
    cat > ./etc/nix/nix.conf <<'EOF'
    experimental-features = nix-command flakes
    build-users-group =
    sandbox = false
    EOF
  ''
  + extraCommands;
  fakeRootCommands = ''
    chown -R ${uid}:${gid} .${homeDirectory} ./workspace
    chown ${uid}:${gid} ./nix/store
    chown -R ${uid}:${gid} ./nix/var
    chmod 1777 ./tmp
  '';
  config = {
    User = "${uid}:${gid}";
    WorkingDir = "/workspace";
    Cmd = [
      "/bin/sleep"
      "infinity"
    ];
    Env = [
      "HOME=${homeDirectory}"
      "PATH=/bin:/usr/bin"
      "SHELL=/bin/bash"
      "TERM=xterm-256color"
      "SSL_CERT_FILE=${sslCertFile}"
      "NIX_SSL_CERT_FILE=${sslCertFile}"
    ];
  };
}
