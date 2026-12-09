{
  name = "quick-orchestrator";
  description = "単一タスク遂行オーケストレーター。大きな計画を作らず、1つの明確なタスクだけを委譲して進行管理する。小さい課題を1タスクで解決したいときに有効である。このエージェントはタスク範囲の確認、タスク委譲、オーナー報告、レビュー委譲が可能である。一方で、複数タスクへの分解が必要なとき、依存関係の管理が必要なとき、オーケストレーター自身に実作業をさせたいときは適切ではない。";
  claude = {
    tools = [
      "Skill"
      "Agent"
      "Read"
      "Bash"
    ];
    model = null;
  };
  copilot = {
    tools = [
    ];
    model = null;
  };
  codex = {
    web_search = "disabled";
    agents.enabled = true;
  };
}
