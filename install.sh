#!/bin/sh
# hemo installer — Linux x86_64 (x86-64-v3) and macOS arm64.
# Installs Blood 0.0.22 (SHA-256 verified), builds hemo from source and installs it.
set -eu

REPO="${HEMO_REPO:-HendryAvila/hemo}"
REF="${HEMO_REF:-main}"
BLOOD_VERSION="${BLOOD_VERSION:-0.0.22}"
PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX/bin"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/hemo"

say() { printf '%s\n' "$*" >&2; }
fail() { say "error: $*"; exit 1; }

os=$(uname -s 2>/dev/null || echo unknown)
arch=$(uname -m 2>/dev/null || echo unknown)
case "$os-$arch" in
  Linux-x86_64) host=linux-x86_64 ;;
  Darwin-arm64) host=macos-arm64 ;;
  *) fail "plataforma no soportada: $os $arch (hemo compila en Linux x86_64 y macOS arm64)" ;;
esac

command -v curl >/dev/null 2>&1 || fail "falta curl"
command -v tar >/dev/null 2>&1 || fail "falta tar"
if ! command -v clang >/dev/null 2>&1 && ! command -v cc >/dev/null 2>&1; then
  say "aviso: no veo clang/cc; Blood necesita Clang 16+ (macOS: xcode-select --install)"
fi

find_blood() {
  if [ -n "${BLOOD_BIN:-}" ] && [ -x "$BLOOD_BIN" ]; then printf '%s' "$BLOOD_BIN"; return 0; fi
  if [ -x "$DATA_DIR/blood-$BLOOD_VERSION/blood" ]; then printf '%s' "$DATA_DIR/blood-$BLOOD_VERSION/blood"; return 0; fi
  if command -v blood >/dev/null 2>&1; then command -v blood; return 0; fi
  return 1
}

if ! BLOOD=$(find_blood); then
  say "→ instalando Blood $BLOOD_VERSION ($host) en $DATA_DIR/blood-$BLOOD_VERSION"
  mkdir -p "$DATA_DIR"
  tmp=$(mktemp -d "$DATA_DIR/.blood.XXXXXX")
  archive="blood-$BLOOD_VERSION-$host.tar.gz"
  base="https://github.com/anomalyco/blood/releases/download/v$BLOOD_VERSION"
  curl -fsSL "$base/$archive" -o "$tmp/$archive" || fail "no se pudo descargar $archive"
  curl -fsSL "$base/SHA256SUMS.txt" -o "$tmp/SHA256SUMS.txt" || fail "no se pudo descargar SHA256SUMS.txt"
  ( cd "$tmp" && grep "  $archive\$" SHA256SUMS.txt > archive.sha256 && \
      { sha256sum -c archive.sha256 >/dev/null 2>&1 || shasum -a 256 -c archive.sha256 >/dev/null; } ) \
    || fail "checksum inválido del toolchain de Blood"
  mkdir -p "$tmp/out"
  tar -xzf "$tmp/$archive" -C "$tmp/out" || fail "no se pudo extraer el toolchain"
  [ -x "$tmp/out/blood" ] && [ -d "$tmp/out/std-store" ] || fail "contenido inesperado del archivo de Blood"
  rm -rf "$DATA_DIR/blood-$BLOOD_VERSION"
  mv "$tmp/out" "$DATA_DIR/blood-$BLOOD_VERSION"
  rm -rf "$tmp"
  BLOOD="$DATA_DIR/blood-$BLOOD_VERSION/blood"
fi
say "→ Blood: $("$BLOOD" --version 2>/dev/null || echo "$BLOOD")"

rm -rf "$DATA_DIR/src"
mkdir -p "$DATA_DIR/src"

# If the script runs inside a checkout of the hemo repository (git clone), use it
# instead of downloading a second copy.
local_src=""
if [ -f "./workspace.blood" ] && [ -f "./app/cli/main.blood" ]; then local_src="$PWD"; fi
if [ -z "$local_src" ] && [ -n "${0:-}" ] && [ "$0" != "sh" ] && [ "$0" != "-sh" ] && [ -f "$0" ]; then
  here=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd || true)
  if [ -n "$here" ] && [ -f "$here/workspace.blood" ]; then local_src="$here"; fi
fi

if [ -n "$local_src" ]; then
  say "→ usando el checkout local: $local_src"
  mkdir -p "$DATA_DIR/src/repo"
  tar -C "$local_src" --exclude .git --exclude .blood --exclude target -cf - . | tar -C "$DATA_DIR/src/repo" -xf - \
    || fail "no se pudo copiar el checkout local"
else
  say "→ descargando hemo ($REF)"
  curl -fsSL "https://github.com/$REPO/archive/refs/heads/$REF.tar.gz" -o "$DATA_DIR/src/src.tar.gz" \
    || fail "no se pudo descargar el código de $REPO"
  tar -xzf "$DATA_DIR/src/src.tar.gz" -C "$DATA_DIR/src" || fail "no se pudo extraer el código"
  rm -f "$DATA_DIR/src/src.tar.gz"
  first=$(find "$DATA_DIR/src" -mindepth 1 -maxdepth 1 -type d | head -n 1)
  [ -n "$first" ] || fail "no se encontró el directorio del código"
  mv "$first" "$DATA_DIR/src/repo"
fi

if [ -f "$DATA_DIR/src/repo/package.lock" ] && grep -q "url:" "$DATA_DIR/src/repo/package.lock" 2>/dev/null; then
  say "→ resolviendo dependencias de Blood (pkg fetch)"
  ( cd "$DATA_DIR/src/repo" && "$BLOOD" pkg fetch ) \
    || fail "no se pudieron descargar las dependencias de Blood (revisa la red)"
fi

say "→ compilando hemo (1–3 min la primera vez)"
( cd "$DATA_DIR/src/repo" && "$BLOOD" build --release hemo.cli.main -o "$DATA_DIR/src/hemo" ) \
  || fail "falló la compilación (¿clang 16+ instalado?)"

mkdir -p "$BIN_DIR"
install -m 755 "$DATA_DIR/src/hemo" "$BIN_DIR/hemo"
say "✓ hemo instalado en $BIN_DIR/hemo"
case ":${PATH:-}:" in
  *":$BIN_DIR:"*) ;;
  *) say "  añade $BIN_DIR a tu PATH:  export PATH=\"$BIN_DIR:\$PATH\"" ;;
esac
say "  export OPENCODE_GO_API_KEY=...   # o --base-url http://127.0.0.1:11434/v1 con Ollama"
say "  hemo                            # abre la TUI"
