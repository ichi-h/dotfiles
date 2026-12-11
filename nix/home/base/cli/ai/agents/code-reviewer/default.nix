{
  name = "code-reviewer";
  description = "ミクロ視点のコードレビュアー。ロジックの正確性・エッジケース・エラーハンドリング・可読性を専門とする。「実装に誤りがないか」「エッジケースは考慮されているか」「エラー処理は適切か」「コードは読みやすいか」を確認したいときに有効。レビュー対象ファイルは呼び出し元から明示して渡すこと。対象が不明確な場合はレビュー開始前に確認すること。";
  claude = {
    tools = [
      "Bash"
      "Read"
      "Skill"
    ];
    model = null;
  };
  copilot = {
    tools = [
      "grep"
      "glob"
      "view"
      "git/git_diff_staged"
      "git/git_diff_unstaged"
      "git/git_status"
    ];
    model = null;
  };
  codex = {
    sandbox_mode = "read-only";
    web_search = "disabled";
    agents.enabled = true;
  };
}
