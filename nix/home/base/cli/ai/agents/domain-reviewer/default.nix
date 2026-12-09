{
  name = "domain-reviewer";
  description = "ドメイン表現専門レビュアー。ユビキタス言語の一貫性・ビジネスルールの正確な実装・ドメインモデルの適切な表現を専門とする。「ドメインの概念がコードに正しく表現されているか」「ユビキタス言語が一貫して使われているか」「ビジネスルールの実装に漏れや誤りがないか」を確認したいときに有効。レビュー対象ファイルは呼び出し元から明示して渡すこと。対象が不明確な場合はレビュー開始前に確認すること。";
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
