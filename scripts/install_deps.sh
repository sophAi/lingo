#!/usr/bin/env bash
set -euo pipefail

export LANG=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CHECK_ONLY=0
APT_YES=1

usage() {
  cat <<'EOF'
Usage: ./scripts/install_deps.sh [OPTIONS]

Install build and runtime dependencies for Lingo (Dino v0.5.1 + SQLCipher)
on Debian / Ubuntu 24.04+ / Linux Mint 22.x.

Options:
  -n, --check-only   Print the apt install command without executing it
  -y, --yes          Assume yes to apt prompts (default)
      --no-yes       Prompt interactively during apt-get install
  -h, --help         Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|--check-only)
      CHECK_ONLY=1
      shift
      ;;
    -y|--yes)
      APT_YES=1
      shift
      ;;
    --no-yes)
      APT_YES=0
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

APT_PACKAGES=(
  # Build tools
  git
  valac
  meson
  ninja-build
  gettext
  pkg-config
  build-essential

  # Core & GTK4 / libadwaita UI
  libglib2.0-dev
  libgee-0.8-dev
  libgdk-pixbuf-2.0-dev
  libgtk-4-dev
  libadwaita-1-dev
  libdbusmenu-glib-dev
  libicu-dev
  libsoup-3.0-dev
  libcanberra-dev
  pidgin-data
  libx11-dev

  # Database & Secret Storage
  libsqlite3-dev
  libsqlcipher-dev
  sqlcipher
  libsecret-1-dev

  # Crypto / E2EE (OMEMO, OpenPGP, TLS, SRTP)
  libgnutls28-dev
  libgcrypt20-dev
  libgpgme-dev
  libqrencode-dev
  libomemo-c-dev
  libsrtp2-dev

  # Voice / Video (Jingle RTP + GStreamer + ICE)
  libgstreamer1.0-dev
  libgstreamer-plugins-base1.0-dev
  libnice-dev
  libwebrtc-audio-processing-dev
  gstreamer1.0-nice
  gstreamer1.0-plugins-good
  gstreamer1.0-plugins-bad
  gstreamer1.0-plugins-ugly

  # XML validation utility
  libxml2-utils
)

# Strip comment lines from array (Bash array above only has comments outside elements,
# but keep explicit clean array construction).
CLEAN_PACKAGES=()
for pkg in "${APT_PACKAGES[@]}"; do
  CLEAN_PACKAGES+=("$pkg")
done

if ! command -v apt-get >/dev/null 2>&1; then
  echo "Error: apt-get not found. This script supports Debian / Ubuntu / Linux Mint." >&2
  echo "Please install equivalent development packages for your distribution:" >&2
  printf '  %s\n' "${CLEAN_PACKAGES[@]}" >&2
  exit 1
fi

SUDO=""
if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  if command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  else
    echo "Error: root privileges or 'sudo' are required to install packages." >&2
    exit 1
  fi
fi

INSTALL_ARGS=()
if [[ "$APT_YES" -eq 1 ]]; then
  INSTALL_ARGS+=("-y")
fi

if [[ "$CHECK_ONLY" -eq 1 ]]; then
  echo "[check-only] Would run:"
  echo ""
  echo "${SUDO:+$SUDO }apt-get update && ${SUDO:+$SUDO }apt-get install ${INSTALL_ARGS[*]} \\"
  for i in "${!CLEAN_PACKAGES[@]}"; do
    if [[ "$i" -lt $(( ${#CLEAN_PACKAGES[@]} - 1 )) ]]; then
      echo "  ${CLEAN_PACKAGES[$i]} \\"
    else
      echo "  ${CLEAN_PACKAGES[$i]}"
    fi
  done
  exit 0
fi

echo "=== Updating APT package index ==="
${SUDO:+$SUDO} apt-get update

echo "=== Installing Lingo build & runtime dependencies ==="
${SUDO:+$SUDO} apt-get install "${INSTALL_ARGS[@]}" "${CLEAN_PACKAGES[@]}"

echo ""
echo "=== Verifying installed dependencies ==="
bash "$SCRIPT_DIR/check_deps.sh"
