{
  name = "implementer";
  description = "コード実装・設定変更・テスト作成を担当するタスク実行エージェント。コーディング・ファイル変更・設定更新・テスト実装・ドキュメント作成などの具体的な実装タスクを委譲したいときに有効である。このエージェントはコードの実装・修正・リファクタリング、設定ファイルの作成・変更、テスト作成・実行、フォーマッター・リンター実行、ドキュメント作成・更新を行うことができる。一方で、実装において設計判断・アーキテクチャ選定が必要なとき、問題の根本原因を調査するときは適切ではない。";
  claude = {
    tools = [
      "Glob"
      "Grep"
      "Read"
      "Edit"
      "Bash"
      "Write"
    ];
    model = null;
  };
  copilot = {
    tools = [
      "glob"
      "grep"
      "view"
      "edit"
      "bash"
      "create"
    ];
    model = null;
  };
  codex = {
    sandbox_mode = "workspace-write";
    web_search = "disabled";
    agents.enabled = true;
  };
}
