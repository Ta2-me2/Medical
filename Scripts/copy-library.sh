#!/bin/zsh
# Copies the owner's library into build/libraries/<name>, for experiments.
#
#   Scripts/copy-library.sh              # -> build/libraries/copy
#   Scripts/copy-library.sh pilot        # -> build/libraries/pilot
#   Scripts/copy-library.sh --replace    # throw away the old copy first
#
# Then run the debug build on the copy:
#   MEDICAL_LIBRARY="$PWD/build/libraries/copy" \
#     build/Build/Products/Debug/Medical.app/Contents/MacOS/Medical
#
# The source library is only read. Its path comes from the application's own
# setting, so the copy is of whatever library the app opens; build/ is ignored
# by git, so the copy never reaches the public repository.
set -euo pipefail

cd "$(dirname "$0")/.."

replace=0
name=""
for arg in "$@"; do
  case "$arg" in
    --replace) replace=1 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    -*) print -u2 "Unknown option: $arg"; exit 2 ;;
    *)
      [[ -z "$name" ]] || { print -u2 "Give one name only."; exit 2 }
      name="$arg" ;;
  esac
done
name="${name:-copy}"

# One plain folder name: no path separators, nothing hidden, nothing that
# climbs out of build/libraries.
if [[ "$name" == */* || "$name" == .* ]]; then
  print -u2 "The name must be a plain folder name: $name"
  exit 2
fi

source_path="$(defaults read com.medicalid.app libraryFolderPath 2>/dev/null || true)"
if [[ -z "$source_path" ]]; then
  source_path="$HOME/Library/Application Support/Medical/Medical Library"
fi
source_path="${source_path%/}"

if [[ ! -f "$source_path/Archive.json" ]]; then
  print -u2 "No library at $source_path (Archive.json is missing)."
  exit 1
fi

libraries="$PWD/build/libraries"
destination="$libraries/$name"

if [[ -e "$destination" ]]; then
  if (( replace )); then
    rm -rf -- "$destination"
  else
    print -u2 "$destination already exists. Pass --replace to copy afresh."
    exit 1
  fi
fi

mkdir -p "$libraries"
# ditto keeps dates and extended attributes, so the copy looks to the
# application exactly like the library it came from.
ditto "$source_path" "$destination"

events=$(/usr/bin/python3 -I -c 'import json,sys; a=json.load(open(sys.argv[1])); print(len(a.get("events", [])), len(a.get("documents", [])))' \
  "$destination/Archive.json" 2>/dev/null || echo "? ?")
print "Copied $source_path"
print "    to $destination"
print "   ${events%% *} records, ${events##* } documents"
