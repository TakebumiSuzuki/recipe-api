#!/bin/sh
# postCreateCommand から呼ばれ、コンテナ内ユーザースコープに statusLine を配備する。
# - ~/.claude/settings.json に statusLine キーを jq でマージ(既存設定は保持)
# - ~/.claude/settings.json の statusLine 項目の中にある "command" には、
#   プロジェクト内の .devcontainer/statusline-command.sh のフルパスを直接書く。
#   statusline-command.sh はホストとコンテナで共有（bind mount）されているため、
#   編集して保存すればコンテナ再ビルドなしで即反映される。
set -e

CLAUDE_DIR="$HOME/.claude"
SETTINGS="$CLAUDE_DIR/settings.json"
STATUSLINE_SRC="$(pwd)/.devcontainer/statusline-command.sh"

mkdir -p "$CLAUDE_DIR"

STATUSLINE_JSON="{\"type\":\"command\",\"command\":\"bash $STATUSLINE_SRC\"}"
if [ -f "$SETTINGS" ]; then
  tmp=$(mktemp)
  jq --argjson sl "$STATUSLINE_JSON" '.statusLine = $sl' "$SETTINGS" > "$tmp" && mv "$tmp" "$SETTINGS"
else
  jq -n --argjson sl "$STATUSLINE_JSON" '{statusLine: $sl}' > "$SETTINGS"
fi

echo "statusLine setup complete: $SETTINGS -> $STATUSLINE_SRC"
