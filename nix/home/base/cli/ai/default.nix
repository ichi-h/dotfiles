{ pkgs, ... }:
let
  allAgents = [
    "antigravity-cli"
    "claude-code"
    "codex"
    "github-copilot"
    "pi"
  ];
in
{
  imports = [
    ./agent-skills-manager
    ./agents
    ./antigravity-cli
    ./claude-code
    ./codex
    ./copilot-cli
    # ./mcp
    ./pi
    ./sandbox-runtime

    (import ./skills [
      ".pi/agent/skills"
      ".claude/skills"
      ".codex/skills"
      ".copilot/skills"
      ".gemini/skills"
    ])
  ];

  agentSkillsManager.sources = [
    {
      repository = "mattpocock/skills";
      skills = [ "grilling" ];
      agents = allAgents;
    }
    {
      repository = "herdrdev/herdr";
      skills = [ "herdr" ];
      agents = allAgents;
    }
    # {
    #   repository = "jomatsu/doc-style-skill";
    #   skills = [
    #     "author-style-builder"
    #   ];
    #   agents = allAgents;
    # }
  ];
}
