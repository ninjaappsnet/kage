#!/usr/bin/env bash
set -euo pipefail

VERSION="v1.7.4"
SHA256="936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/formal-verify"
JAR="$CACHE/tla2tools-$VERSION.jar"
WORKERS="${TLC_WORKERS:-auto}"

usage() {
  cat <<'EOF'
usage: tlc.sh <Spec.tla> [Spec.cfg] [extra TLC flags]
       tlc.sh --version
  TLC_WORKERS=<number> limits the cores it uses (default: all of them)
Runs the TLC model checker pinned to tla2tools v1.7.4 (downloaded once, sha256-checked).
Exit 0: every property holds in the model. Exit 1: a property is violated or the model
deadlocks; the counterexample is in the output. Exit 2: the spec or config is broken,
or the tool could not run.
EOF
}

die() { printf 'tlc: %s\n' "$*" >&2; exit 2; }

ensure_jar() {
  command -v java >/dev/null 2>&1 || die "java is not installed (brew install openjdk)"
  if [[ ! -f "$JAR" ]]; then
    mkdir -p "$CACHE"
    curl -fsSL -o "$JAR.part" "https://github.com/tlaplus/tlaplus/releases/download/$VERSION/tla2tools.jar" || die "download failed"
    mv "$JAR.part" "$JAR"
  fi
  [[ "$(shasum -a 256 "$JAR" | cut -d' ' -f1)" == "$SHA256" ]] || { rm -f "$JAR"; die "checksum mismatch for $JAR; deleted it, rerun to download again"; }
}

[[ $# -gt 0 ]] || { usage >&2; exit 2; }
[[ "$WORKERS" =~ ^(auto|[1-9][0-9]*)$ ]] || die "TLC_WORKERS must be a number, not $WORKERS"
case "$1" in
  -h|--help) usage; exit 0 ;;
  --version) ensure_jar; java -cp "$JAR" tlc2.TLC -version 2>&1 | grep -m1 'TLC2 Version' || true; exit 0 ;;
esac

spec="$1"; shift
[[ -f "$spec" ]] || die "no spec at $spec"
dir="$(cd "$(dirname "$spec")" && pwd)"
name="$(basename "$spec" .tla)"
cfg="$dir/$name.cfg"
if [[ $# -gt 0 && "$1" == *.cfg ]]; then cfg="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"; shift; fi
[[ -f "$cfg" ]] || die "no config at $cfg"

ensure_jar
meta="$(mktemp -d)"
trap 'rm -rf "$meta"' EXIT
set +e
(cd "$dir" && java -XX:+UseParallelGC -cp "$JAR" tlc2.TLC -workers "$WORKERS" -metadir "$meta" -config "$cfg" "$@" "$name.tla")
code=$?
set -e
case "$code" in
  0) exit 0 ;;
  10|11|12|13|14) exit 1 ;;
  *) exit 2 ;;
esac
