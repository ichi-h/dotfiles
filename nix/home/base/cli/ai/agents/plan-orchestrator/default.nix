{
  name = "plan-orchestrator";
  description = "計画オーケストレーター。ユーザーの要望を整理し、承認用の計画を立案する。新しい課題・機能要望・改善要求など、まず計画から進めるべきときに有効である。このエージェントはヒアリング・計画立案・タスク分解・計画のセキュリティチェックが可能である。";
  claude = {
    tools = [
      "Agent"
      "AskUserQuestion"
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
    sandbox_mode = "read-only";
    web_search = "disabled";
    agents.enabled = true;
  };
}
