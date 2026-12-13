{ pkgs, ... }:
let
  srt-settings = pkgs.writeShellScriptBin "srt-settings" ''
    exec "${pkgs.nodejs}/bin/node" "${./srt-settings.cjs}" "$@"
  '';
in
{
  home.packages = with pkgs; [
    sandbox-runtime
    srt-settings
  ];

  home.file.".srt-settings.json".source = ./.srt-settings.json;
}
