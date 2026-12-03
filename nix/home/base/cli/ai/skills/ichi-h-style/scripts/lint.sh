#!/usr/bin/env bash
# 生成 author スキルに同梱されたリンター実行ラッパ。
# 使い方: scripts/lint.sh --text <file> [--source-corpus <dir>] [--era <YYYY>]
# - cwd に依存しない(このファイルの位置から lint-config.json を解決)
# - `uv` があれば PEP 723 で sudachipy を自動解決、無ければ python3 の
#   fallback モード(POS 依存ゲートは skipped と報告される)
# - STYLE_LINT_PYTHON=<python> で解釈系を強制できる
set -euo pipefail
export PYTHONDONTWRITEBYTECODE=1  # スキル dir に __pycache__ を書かない
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$HERE/../lint-config.json"
LINT="$HERE/style_lint.py"
if [ ! -f "$CONFIG" ] || [ ! -f "$LINT" ]; then
  echo "error: 同梱リンターが見つかりません ($CONFIG / $LINT)。meta/provenance.json の runner を確認してください" >&2
  exit 1
fi
if [ -n "${STYLE_LINT_PYTHON:-}" ]; then
  exec "$STYLE_LINT_PYTHON" "$LINT" --config "$CONFIG" "$@"
elif command -v uv >/dev/null 2>&1; then
  exec uv run --quiet "$LINT" --config "$CONFIG" "$@"
elif command -v python3 >/dev/null 2>&1; then
  echo "note: uv が無いため python3 で実行します(sudachipy 不在なら fallback モード)" >&2
  exec python3 "$LINT" --config "$CONFIG" "$@"
else
  echo "error: uv も python3 も見つかりません。リンターを実行できません" >&2
  exit 1
fi
