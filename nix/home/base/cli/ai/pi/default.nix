{ pkgs, ... }:
let
  pi = pkgs.pi-coding-agent;
in
{
  imports = [
    (import ./extensions ".pi/agent/extensions")
  ];

  home.packages = with pkgs; [
    pi
  ];

  home.file = {
    ".pi/agent/settings.json".text = builtins.toJSON {
      lastChangelogVersion = pi.version;
      defaultProvider = "router";
      defaultModel = "auto";
      defaultThinkingLevel = "medium";
      packages = [
        # "npm:billion-context"
        # "npm:pi-web-access"
        "npm:pi-subagents"
        "npm:pi-sleep-agent"
        # "npm:context-mode"
        # "npm:cc-safety-net"
        "npm:pi-context-view"
        "npm:pi-goal-x"
        "npm:pi-rewind"
        "npm:pi-lens"
        "npm:@howaboua/pi-codex-conversion"
        "npm:@howaboua/pi-codex-provider"
        "npm:@howaboua/pi-codex-web-run"
        "npm:@juicesharp/rpiv-ask-user-question"
        # "npm:@juicesharp/rpiv-todo"
        "npm:@ichi-h/pi-auto-router"
      ];
    };

    ".pi/agent/pi-auto-router.json".text = builtins.toJSON {
      thinkingAuto = true;
      modelAutoMode = "always";
      thinkingAutoMode = "always";
      classifier = {
        provider = "openrouter";
        model = "perplexity/pplx-decider-v1.3:free";
      };
      default = {
        provider = "openai-codex";
        model = "gpt-6.2-sol";
        thinkingEffort = "medium";
      };
      models = [
        {
          provider = "openai-codex";
          model = "gpt-6.2-astra";
          rule = "Use for tasks requiring exceptional reasoning, advanced problem-solving, nuanced judgment, or high-quality outputs. Avoid using it for routine tasks or straightforward execution that does not require advanced capabilities.";
        }
        {
          provider = "openai-codex";
          model = "gpt-6-luna";
          rule = "Use only for well-defined, narrowly scoped, low-complexity tasks with predictable execution and outcomes. Do not use for coding tasks or tasks requiring investigation, contextual understanding, design decisions, or complex reasoning, even when instructions are clear.";
        }
      ];
    };

    ".pi/agent/pi-codex-conversion.json".text = builtins.toJSON {
      executionMode = "ts";
      prompt = {
        currentTimeReminderMinutes = 0;
        heavySystemPromptOverwrite = true;
      };
      notebook = {
        maxHeapMiB = 4096;
        plainCommandOutput = true;
      };
      tools = {
        autoReasoning = false;
        customRustBinariesDir = "";
        viewImageFallback = false;
      };
      toolkitScope = {
        mode = "all";
        modelOverrides = { };
      };
      ui = {
        toolRenaming = true;
        toolDetails = "compact";
        backgroundShellWidget = true;
        backgroundShellToggleShortcut = "alt+w";
        backgroundShellPrevShortcut = "alt+q";
        backgroundShellNextShortcut = "alt+e";
        backgroundShellCloseShortcut = "alt+r";
        toolkitStatusLine = true;
      };
      settingsVersion = 1;
    };

    ".pi/agent/mcp.json".text = ''
      {
        "mcpServers" : ${builtins.readFile ../mcp/mcp-config.json}
      }
    '';

    ".pi/agent/AGENTS.md".source = ../AGENTS.md;
  };
}
