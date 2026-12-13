{ pkgs, ... }:
let
  srt-settings = pkgs.writeShellScriptBin "srt-settings" ''
    exec "${pkgs.nodejs}/bin/node" "${./srt-settings.cjs}" "$@"
  '';
  srt-pi = pkgs.writeShellScriptBin "srt-pi" ''
    exec "${pkgs.sandbox-runtime}/bin/srt" "--settings" "$(${srt-settings}/bin/srt-settings)" "--" "${pkgs.pi-coding-agent}/bin/pi" "$@"
  '';
in
{
  home.packages = with pkgs; [
    sandbox-runtime
    srt-settings
    srt-pi
  ];

  home.file.".srt-settings.json".source = ./.srt-settings.json;
}
