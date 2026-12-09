{
  name = "test-reviewer";
  description = "テスト実装専門レビュアー。テストコードの品質・網羅性・設計を専門とする。「テストが実際に意味のある検証をしているか」「重要なケースが抜けていないか」「テストが壊れやすくないか」を確認したいときに有効。テストの有効性・信頼性・保守性の問題を検出する。レビュー対象ファイルは呼び出し元から明示して渡すこと。対象が不明確な場合はレビュー開始前に確認すること。";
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
