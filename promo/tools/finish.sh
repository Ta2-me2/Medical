#!/bin/sh
# Masters the Remotion render for Upwork.
#
# Upwork's project video accepts MP4 up to 60 seconds and 100 MB. Two things
# are done here that Remotion does not do:
#   - the audio is brought to -16 LUFS, the usual level for web video, in two
#     passes so loudnorm works from measured values rather than guesses;
#   - the moov atom is moved to the front so the file starts playing before it
#     has finished downloading.
# The video stream is copied, never re-encoded.
set -e
cd "$(dirname "$0")/.."
. tools/ff.sh

IN=out/promo-raw.mp4
OUT=out/medical-promo.mp4

[ -f "$IN" ] || { echo "no $IN — run the render first"; exit 1; }

echo "pass 1: measuring loudness"
MEAS=$("$FF" -hide_banner -i "$IN" -af loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json -f null - 2>&1 \
  | awk '/^\{/,/^\}/')

get() { printf '%s' "$MEAS" | sed -n "s/.*\"$1\"[^\"]*\"\([^\"]*\)\".*/\1/p" | head -1; }
I=$(get input_i); TP=$(get input_tp); LRA=$(get input_lra); TH=$(get input_thresh); OFF=$(get target_offset)

echo "  measured I=$I TP=$TP LRA=$LRA thresh=$TH offset=$OFF"
echo "pass 2: applying, copying video, moving moov to the front"
"$FF" -hide_banner -loglevel error -y -i "$IN" \
  -c:v copy \
  -af "loudnorm=I=-16:TP=-1.5:LRA=11:measured_I=$I:measured_TP=$TP:measured_LRA=$LRA:measured_thresh=$TH:offset=$OFF:linear=true:print_format=summary" \
  -c:a aac -b:a 192k -ar 48000 \
  -movflags +faststart \
  "$OUT"

echo
echo "wrote $OUT"
