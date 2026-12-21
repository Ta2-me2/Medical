#!/bin/zsh
# Writes an MCP configuration that points the debug build's medical-mcp at a
# copy of the library, for trying the server in Claude Code or Claude Desktop.
#
#   Scripts/mcp-config.sh                  # copy in build/libraries/copy
#   Scripts/mcp-config.sh stage4           # copy in build/libraries/stage4
#   Scripts/mcp-config.sh stage4 --derived build/stage4-dd
#
# The file goes to build/mcp/<name>.json (build/ is ignored by git: the paths
# in it are this machine's). Nothing outside build/ is changed. Then:
#
#   Claude Code, this run only:
#     claude --mcp-config build/mcp/<name>.json
#   Claude Desktop: the "medical-copy" entry of the file goes under
#     "mcpServers" in ~/Library/Application Support/Claude/claude_desktop_config.json
#     (by hand; remove it again to disconnect).
#
# The server only ever reads the library it is given; it refuses nothing else,
# so point it at a copy, never at the real library, while experimenting.
set -euo pipefail

cd "$(dirname "$0")/.."

name=""
derived="build"
while (( $# )); do
  case "$1" in
    --derived) shift; derived="${1:?--derived needs a folder}" ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    -*) print -u2 "Unknown option: $1"; exit 2 ;;
    *)
      [[ -z "$name" ]] || { print -u2 "Give one name only."; exit 2 }
      name="$1" ;;
  esac
  shift
done
name="${name:-copy}"

if [[ "$name" == */* || "$name" == .* ]]; then
  print -u2 "The name must be a plain folder name: $name"
  exit 2
fi

library="$PWD/build/libraries/$name"
server="$PWD/${derived%/}/Build/Products/Debug/Medical.app/Contents/MacOS/medical-mcp"

[[ -f "$library/Archive.json" ]] || { print -u2 "No copy at $library. Make one with Scripts/copy-library.sh $name"; exit 1 }
[[ -x "$server" ]] || { print -u2 "No server at $server. Build the Debug app first (-derivedDataPath $derived)."; exit 1 }

mkdir -p build/mcp
output="build/mcp/$name.json"
/usr/bin/python3 -I -c '
import json, sys
server, library, output = sys.argv[1:4]
config = {"mcpServers": {"medical-copy": {"command": server, "args": [], "env": {"MEDICAL_LIBRARY": library}}}}
with open(output, "w") as f:
    json.dump(config, f, indent=2)
    f.write("\n")
' "$server" "$library" "$output"

print "Wrote $output"
print "  server  $server"
print "  library $library"
