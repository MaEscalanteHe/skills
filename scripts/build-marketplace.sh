#!/usr/bin/env bash
set -euo pipefail

# Regenerates the plugin list in .claude-plugin/marketplace.json and the
# Skills/Agents/MCPs tables in README.md from plugins/*/ and vendored/*/
# .claude-plugin/plugin.json, so deprecated/ is left out, plus the entries in
# referenced/*.json, whose source is another GitHub repo. Requires jq.

REPO="$(cd "$(dirname "$0")/.." && pwd)"
MARKETPLACE="$REPO/.claude-plugin/marketplace.json"
README="$REPO/README.md"

cd "$REPO"
# An empty folder (no referenced plugins left) yields no entries instead of a literal glob.
shopt -s nullglob

plugins="$(
  {
    for manifest in plugins/*/.claude-plugin/plugin.json vendored/*/.claude-plugin/plugin.json; do
      jq --arg source "./${manifest%/.claude-plugin/plugin.json}" \
        '{name, description, source: $source}' "$manifest"
    done
    for ref in referenced/*.json; do cat "$ref"; done
  } | jq -s .
)"

jq --argjson plugins "$plugins" \
  '.plugins = ($plugins | sort_by(.name))' \
  "$MARKETPLACE" > "$MARKETPLACE.tmp"
mv "$MARKETPLACE.tmp" "$MARKETPLACE"
echo "wrote $(jq '.plugins | length' "$MARKETPLACE") plugins to $MARKETPLACE"

# Prints a markdown table of the plugins that ship skills/, agents/ or a
# .mcp.json (kind = skill, agent or mcp). Referenced plugins count as skills.
table() {
  local header="$1" kind="$2"
  printf '| %s | Description |\n| --- | --- |\n' "$header"
  jq -r '.plugins[] | [.name, .description, (.source |
      if type == "string" then ltrimstr("./") + "/"
      elif .source == "github" then "https://github.com/\(.repo)"
      else error("unsupported source: \(.source)") end)] | @tsv' "$MARKETPLACE" |
    while IFS=$'\t' read -r name description link; do
      case "$kind" in
        skill) [[ -d "$link/skills" || "$link" == https://* ]] ;;
        agent) [[ -d "$link/agents" ]] ;;
        mcp) [[ -e "$link/.mcp.json" ]] ;;
      esac || continue
      echo "| [**$name**]($link) | $description |"
    done
}

# Replaces the lines between <!-- $1:start --> and <!-- $1:end --> in README.md.
replace_block() {
  local marker="$1"
  grep -qx "<!-- $marker:start -->" "$README" && grep -qx "<!-- $marker:end -->" "$README" ||
    { echo "error: missing <!-- $marker:start/end --> markers in $README" >&2; exit 1; }
  BLOCK="$2" awk -v start="<!-- $marker:start -->" -v end="<!-- $marker:end -->" '
    $0 == end { skip = 0 }
    !skip
    $0 == start { print ENVIRON["BLOCK"]; skip = 1 }
  ' "$README" > "$README.tmp"
  mv "$README.tmp" "$README"
}

replace_block skills "$(table Skill skill)"
replace_block agents "$(table Agent agent)"
replace_block mcps "$(table MCP mcp)"
echo "updated Skills, Agents and MCPs tables in $README"
