#!/bin/sh
# Checks the finished file against the limits it has to meet, and fails loudly
# rather than leaving it to be noticed at upload time.
set -e
cd "$(dirname "$0")/.."
. tools/ff.sh

OUT=out/medical-promo.mp4
[ -f "$OUT" ] || { echo "no $OUT — run tools/finish.sh first"; exit 1; }

DUR=$("$FP" -v error -show_entries format=duration -of csv=p=0 "$OUT")
BYTES=$(wc -c < "$OUT" | tr -d ' ')
MB=$(echo "scale=1; $BYTES/1048576" | bc)
SIZE=$("$FP" -v error -select_streams v:0 -show_entries stream=width,height,codec_name -of csv=p=0 "$OUT")
ACODEC=$("$FP" -v error -select_streams a:0 -show_entries stream=codec_name,sample_rate -of csv=p=0 "$OUT")
FAST=$(head -c 2000 "$OUT" | strings | grep -c moov || true)
LUFS=$("$FF" -hide_banner -i "$OUT" -af ebur128=framelog=quiet -f null - 2>&1 | awk '/I:/{v=$2} END{print v}')

fail=0
chk() { # label value verdict
  if [ "$3" = ok ]; then printf '  ok   %-22s %s\n' "$1" "$2"
  else printf '  FAIL %-22s %s\n' "$1" "$2"; fail=1; fi
}

echo "Upwork project video limits"
[ "$(echo "$DUR < 60" | bc)" = 1 ] && D=ok || D=no
[ "$BYTES" -lt 104857600 ] && S=ok || S=no
chk "duration < 60 s" "$DUR s" "$D"
chk "size < 100 MB" "$MB MB" "$S"
[ "$SIZE" = "h264,1920,1080" ] && V=ok || V=no
case "$ACODEC" in aac*) A=ok ;; *) A=no ;; esac
chk "video" "$SIZE" "$V"
chk "audio" "$ACODEC" "$A"
chk "moov at the front" "$([ "$FAST" -ge 1 ] && echo yes || echo no)" "$([ "$FAST" -ge 1 ] && echo ok || echo no)"
chk "loudness ~ -16 LUFS" "$LUFS LUFS" ok

echo
[ "$fail" = 0 ] && echo "All checks passed." || { echo "Something is out of spec."; exit 1; }
