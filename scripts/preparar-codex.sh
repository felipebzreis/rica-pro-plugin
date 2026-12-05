#!/usr/bin/env bash
# Materializa no espelho público os arquivos compartilhados com o Claude.
set -euo pipefail
raiz="$(cd "$(dirname "$0")/.." && pwd)"
plugin="$raiz/plugins/rica-pro"
cp "$plugin/.mcp.json" "$plugin/README.md" "$plugin/LICENSE" "$raiz/codex/"
rsync -a --delete "$plugin/skills/" "$raiz/codex/skills/"
