{ pkgs, ... }:
let
  srt-settings = pkgs.writeShellScriptBin "srt-settings" ''
    exec "${pkgs.nodejs}/bin/node" "${./srt-settings.cjs}" "$@"
  '';
  srt-pi = pkgs.writeShellScriptBin "srt-pi" ''
    settings_args=()
    if [[ "''${1-}" == --trust-project-settings ]]; then
      settings_args+=(--trust-project-settings)
      shift
    fi
    settings="$("${srt-settings}/bin/srt-settings" "''${settings_args[@]}")" || exit 1
    exec "${pkgs.sandbox-runtime}/bin/srt" --settings "$settings" -- "${pkgs.pi-coding-agent}/bin/pi" "$@"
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
