{
  name = "system-designer";
  description = "アーキテクチャ設計・技術選定・データモデル設計を行うエージェント。新機能の設計判断・アーキテクチャ方針の決定・技術選定・データモデル設計・API設計・設計書の作成が必要なときに有効である。このエージェントはアーキテクチャ設計、技術選定・比較、データモデル設計、API設計、設計ドキュメント作成が可能である。";
  claude = {
    tools = [
      "Glob"
      "Grep"
      "Read"
      "Agent"
      "Bash"
      "Write"
      "Edit"
      "WebSearch"
      "mcp__github-mcp-server__*"
    ];
    model = null;
  };
  copilot = {
    tools = [
      "glob"
      "grep"
      "view"
      "create"
      "edit"
      "web_search"
      "github-mcp-server-*"
    ];
    model = null;
  };
  codex = {
    sandbox_mode = "workspace-write";
    web_search = "live";
    agents.enabled = true;
  };
}
