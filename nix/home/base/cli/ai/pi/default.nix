{
  pkgs,
  pi,
  impurelibs,
  ...
}:
let
  piDefault = pi.packages.${pkgs.system}.default;
in
{
  imports = [
    (import ./extensions ".pi/agent/extensions")
  ];

  home.packages = [
    piDefault
  ];

  home.file = {
    ".pi/agent/settings.json".text = builtins.toJSON {
      lastChangelogVersion = piDefault.version;
      defaultProvider = "router";
      defaultModel = "auto";
      defaultThinkingLevel = "medium";
      packages = [
        "npm:billion-context"
        "npm:pi-web-access"
        "npm:pi-sleep-agent"
        "npm:context-mode"
        "npm:cc-safety-net"
        "npm:pi-context-view"
        "npm:pi-btw"
        "npm:pi-goal-x"
        "pi-rewind"
        "npm:@juicesharp/rpiv-ask-user-question"
        "npm:@juicesharp/rpiv-todo"
        "npm:@ichi-h/pi-auto-router"
      ];
      autoRouter = {
        thinkingAuto = true;
        modelAutoMode = "always";
        thinkingAutoMode = "always";
        classifier = {
          provider = "openrouter";
          model = "perplexity/pplx-decider-v1.3:free";
        };
        default = {
          provider = "openai";
          model = "gpt-6.2-sol";
          thinkingEffort = "medium";
        };
        models = [
          {
            provider = "openai";
            model = "gpt-6.2-astra";
            rule = "Use for tasks requiring exceptional reasoning, advanced problem-solving, nuanced judgment, or high-quality outputs. Avoid using it for routine tasks or straightforward execution that does not require advanced capabilities.";
          }
          {
            provider = "openai";
            model = "gpt-6-luna";
            rule = "Use only for well-defined, narrowly scoped, low-complexity tasks with predictable execution and outcomes. Do not use for coding tasks or tasks requiring investigation, contextual understanding, design decisions, or complex reasoning, even when instructions are clear.";
          }
        ];
      };
    };

    ".pi/agent/mcp.json".text = ''
      {
        "mcpServers" : ${builtins.readFile ../mcp/mcp-config.json}
      }
    '';

    ".pi/agent/AGENTS.md".source = ../AGENTS.md;
  };
}
