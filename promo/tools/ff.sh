#!/bin/sh
# Paths to the two ffmpeg builds this project uses.
#   FF   full static build (all filters) - mastering and analysis
#   FP   ffprobe shipped with Remotion   - inspection
#
# npm blocks ffmpeg-static's postinstall, so after `npm install` the binary is
# fetched by hand:  node node_modules/ffmpeg-static/install.js
ROOT=$(cd "$(dirname "$0")/.." && pwd)
FF="$ROOT/node_modules/ffmpeg-static/ffmpeg"
FP="$ROOT/node_modules/@remotion/compositor-darwin-arm64/ffprobe"
export DYLD_LIBRARY_PATH="$ROOT/node_modules/@remotion/compositor-darwin-arm64"
