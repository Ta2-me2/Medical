#!/bin/zsh
# Compiles the domain model on its own and runs the checks in main.swift.
# The model has no framework dependencies, so it can be verified without
# building or launching the app.
set -e
cd "$(dirname "$0")"

# The server's sources without its entry point: the checks have their own.
mcp_sources=(../MedicalMCP/*.swift)
mcp_sources=(${mcp_sources:#*/main.swift})

# The medical-mcp target takes the model from the app's folder file by file
# (project.pbxproj, "Exceptions for Medical folder in medical-mcp target").
# A model file missing from that list builds here and fails in Xcode.
for file in ../Medical/Model/*.swift; do
  if ! grep -q "\"Model/${file:t}\"," ../Medical.xcodeproj/project.pbxproj; then
    print -u2 "Model/${file:t} is not in the medical-mcp target: add it to the exceptions in project.pbxproj."
    exit 1
  fi
done
# The catalog by itself: every text has its Russian (DECISIONS п. 22).
../Scripts/check-strings.py --catalog-only

swiftc -swift-version 6 -default-isolation MainActor -O \
  ../Medical/Model/*.swift ../Medical/Features/Search/SearchService.swift \
  ../Medical/Persistence/*.swift \
  ../Medical/Services/LibraryBackup.swift ../Medical/Services/LibraryDirectory.swift \
  ../Medical/Services/AssistantConnection.swift ../Medical/Services/PDFReport.swift ../Medical/Services/DoctorReport.swift ../Medical/Services/DemoArchive.swift \
  LibraryLocation.swift LibraryChoosing.swift LibraryRestore.swift ReportChecks.swift \
  KeptData.swift DemoChecks.swift DocumentUsage.swift LibraryOverride.swift FormatThree.swift \
  ${mcp_sources} MCPServerChecks.swift AssistantChanges.swift ReviewChecks.swift FamilyChecks.swift LabChecks.swift IncomingChecks.swift OrderChecks.swift DigestChecks.swift ConnectionChecks.swift main.swift -o /tmp/medicalid-modelchecks

# The MCP server on its own, built as Xcode builds the medical-mcp target, so
# the checks can talk to the real executable over a pipe.
swiftc -swift-version 6 -default-isolation MainActor -O \
  ../Medical/Model/*.swift ../Medical/Persistence/ArchiveLocation.swift \
  ../Medical/Persistence/AssistantQueue.swift ../MedicalMCP/*.swift \
  -o /tmp/medicalid-mcp

# The library-location checks move folders around, so they are given a home
# directory of their own to move them in. Nothing here can reach the real one.
STUB_HOME="$(mktemp -d)/home"
mkdir -p "$STUB_HOME/Documents" "$STUB_HOME/Library/Application Support"
# Runs on the way out whatever happened, a failed check included.
#
# The checks write a few defaults, and cfprefsd puts them in the real home
# whatever CFFIXED_USER_HOME says. Removing the file straight after the run is
# not enough: cfprefsd writes it back a moment later from what it still has
# cached. `defaults delete` goes through cfprefsd itself, so it lands after
# those pending writes rather than before them.
cleanup() {
  rm -rf "$(dirname "$STUB_HOME")"
  # `|| true`: under `set -e` a failing step would end the cleanup early, and
  # `defaults delete` fails whenever there is nothing left to delete.
  defaults delete medicalid-modelchecks >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Preferences/medicalid-modelchecks.plist"
}
trap cleanup EXIT

CFFIXED_USER_HOME="$STUB_HOME" MEDICAL_MCP_BINARY=/tmp/medicalid-mcp /tmp/medicalid-modelchecks
