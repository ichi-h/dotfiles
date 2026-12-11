{
  name = "investigator";
  description = "問題の調査・根本原因分析を行うエージェント。エラー・バグ・パフォーマンス問題・設定問題の原因究明が必要なときに有効である。このエージェントはエラー調査・根本原因特定・コードベース解析・ログ調査・設定検査・web検索・GitHub Issues確認・解決策提案が可能であり、調査は web-research / codebase-analysis / env-config / synthesis の4タイプで実施される。";
  claude = {
    tools = [
      "Glob"
      "Grep"
      "Read"
      "Bash"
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
      "bash"
      "web_search"
      "github-mcp-server-*"
    ];
    model = null;
  };
  codex = {
    sandbox_mode = "read-only";
    web_search = "live";
    agents.enabled = true;
    developer_instructions = "メモリの保存やオンボーディングが必要な場合は、変更せず呼び出し元へ依頼する。";
  };
}
