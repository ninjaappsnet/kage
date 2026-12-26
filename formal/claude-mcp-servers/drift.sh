#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: drift.sh record|check <covers.tsv>
  covers.tsv: one line per covered region: <path>\t<start regex>\t<end regex>
  (awk extended regexes; the region runs from the first line matching start to the
  next line matching end; paths are relative to the repository root)
  record   store each region's fingerprint in <covers.tsv>.sha256
  check    exit 0 when every region matches its fingerprint, 3 when code drifted, 2 when broken
EOF
}

die() { local code="$1"; shift; printf 'drift: %s\n' "$*" >&2; exit "$code"; }

root() { git rev-parse --show-toplevel 2>/dev/null || pwd; }

region() {
  DRIFT_START="$2" DRIFT_END="$3" awk '
    BEGIN { s = ENVIRON["DRIFT_START"]; e = ENVIRON["DRIFT_END"] }
    !on && $0 ~ s { on = 1; found = 1; first = NR }
    on { print }
    on && NR > first && $0 ~ e { exit }
    END { if (!found) exit 7 }
  ' "$1"
}

fingerprint() {
  local file="$1" start="$2" end="$3" body
  [[ -f "$file" ]] || { printf 'missing file'; return; }
  if ! body="$(region "$file" "$start" "$end")"; then printf 'start not found'; return; fi
  printf '%s' "$body" | shasum -a 256 | cut -d' ' -f1
}

cmd_record() {
  local covers="$1" r out path start end fp
  r="$(root)"; out="$(mktemp)"
  while IFS=$'\t' read -r path start end; do
    [[ -n "$path" ]] || continue
    fp="$(fingerprint "$r/$path" "$start" "$end")"
    [[ "$fp" =~ ^[0-9a-f]{64}$ ]] || { rm -f "$out"; die 2 "$path: $fp (start: $start)"; }
    printf '%s\t%s\t%s\n' "$path" "$start" "$fp" >> "$out"
  done < "$covers"
  mv "$out" "$covers.sha256"
  printf 'recorded %s regions -> %s\n' "$(wc -l < "$covers.sha256" | tr -d ' ')" "$covers.sha256"
}

cmd_check() {
  local covers="$1" r path start end fp want drifted=0
  [[ -f "$covers.sha256" ]] || die 2 "no fingerprints yet: run drift.sh record $covers after confirming the model describes the code"
  r="$(root)"
  while IFS=$'\t' read -r path start end; do
    [[ -n "$path" ]] || continue
    want="$(DRIFT_PATH="$path" DRIFT_START="$start" awk -F'\t' '$1 == ENVIRON["DRIFT_PATH"] && $2 == ENVIRON["DRIFT_START"] { print $3 }' "$covers.sha256")"
    fp="$(fingerprint "$r/$path" "$start" "$end")"
    if [[ "$fp" != "$want" ]]; then
      if [[ "$fp" =~ ^[0-9a-f]{64}$ ]]; then printf 'drift: %s (%s) changed since the model was last synced\n' "$path" "$start"
      else printf 'drift: %s (%s): %s\n' "$path" "$start" "$fp"; fi
      drifted=1
    fi
  done < "$covers"
  if [[ $drifted -eq 1 ]]; then
    printf 'The model may no longer describe the code. Follow the formal-verify maintain branch, then drift.sh record.\n' >&2
    exit 3
  fi
}

case "${1:-}" in
  record) cmd_record "${2:-$(cd "$(dirname "$0")" && pwd)/covers.tsv}" ;;
  check) cmd_check "${2:-$(cd "$(dirname "$0")" && pwd)/covers.tsv}" ;;
  -h|--help|help|"") usage ;;
  *) usage >&2; exit 2 ;;
esac
