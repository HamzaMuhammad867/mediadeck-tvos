#!/usr/bin/env bash
# Checks that every demo stream URL in the app answers, and that HLS master playlists point to
# variant playlists that answer too. Runs in CI on each build; failures become warnings in the
# Actions summary (they don't block the IPA, so a temporarily flaky CDN can't break the build).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
URLS=$(grep -ohE 'https://[^" ]+' "$ROOT/MediaDeck/Services/DemoContent.swift" "$ROOT/DemoMedia/demo-channels.m3u" \
  | grep -v 'raw.githubusercontent.com' | sort -u)
fail=0
report=""
for url in $URLS; do
  code=$(curl -sS -L -o /tmp/body -w '%{http_code}' --max-time 20 -r 0-65535 "$url" || echo "000")
  status="ok"
  detail="HTTP $code"
  if [[ "$code" != "200" && "$code" != "206" ]]; then
    status="FAIL"
  elif [[ "$url" == *.m3u8 ]] && grep -q '#EXT-X-STREAM-INF' /tmp/body; then
    variant=$(grep -v '^#' /tmp/body | grep -v '^[[:space:]]*$' | head -1 | tr -d '\r')
    if [[ -n "$variant" ]]; then
      if [[ "$variant" != http* ]]; then variant="${url%/*}/$variant"; fi
      vcode=$(curl -sS -L -o /dev/null -w '%{http_code}' --max-time 20 -r 0-1023 "$variant" || echo "000")
      detail="$detail, first variant HTTP $vcode"
      [[ "$vcode" == "200" || "$vcode" == "206" ]] || status="FAIL"
    fi
  fi
  echo "$status  $detail  $url"
  report+="$status $detail $url%0A"
  [[ "$status" == "FAIL" ]] && fail=1
done
if [[ $fail -eq 1 ]]; then
  echo "::warning title=Demo stream check::Some demo streams failed:%0A$report"
else
  echo "::notice title=Demo stream check::All demo streams reachable:%0A$report"
fi
exit 0
