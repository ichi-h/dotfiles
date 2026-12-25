{ pkgs, ... }:
{
  imports = [
    ./ai
  ];

  home.packages = with pkgs; [
    nixfmt
    gh
    mermaid-cli
    jq
  ];
}
