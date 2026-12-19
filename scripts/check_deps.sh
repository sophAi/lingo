#!/usr/bin/env bash
set -u

export LANG=C

TOOLS=(valac meson ninja gcc g++ pkg-config msgfmt sqlcipher)
PC_MODULES=(
  "gdk-pixbuf-2.0"
  "gee-0.8"
  "gio-2.0"
  "glib-2.0"
  "gmodule-2.0"
  "gnutls"
  "gpgme"
  "gstreamer-1.0"
  "gstreamer-app-1.0"
  "gstreamer-audio-1.0"
  "gstreamer-rtp-1.0"
  "gstreamer-video-1.0"
  "gtk4"
  "icu-uc"
  "libadwaita-1 >= 1.2"
  "libgcrypt"
  "libqrencode"
  "libsrtp2"
  "libomemo-c"
  "libsoup-3.0"
  "nice >= 0.1.15"
  "sqlite3 >= 3.24"
  "sqlcipher"
  "libsecret-1"
)
OPTIONAL_PC_MODULES=(
  "webrtc-audio-processing >= 0.2"
  "libcanberra"
  "x11"
)

APT_PACKAGES=(
  valac
  meson
  ninja-build
  gettext
  pkg-config
  libgdk-pixbuf-2.0-dev
  libgee-0.8-dev
  libglib2.0-dev
  libgnutls28-dev
  libgpgme-dev
  libgstreamer1.0-dev
  libgstreamer-plugins-base1.0-dev
  libgtk-4-dev
  libicu-dev
  libadwaita-1-dev
  libgcrypt20-dev
  libqrencode-dev
  libsrtp2-dev
  libomemo-c-dev
  libsoup-3.0-dev
  libnice-dev
  libsqlite3-dev
  libwebrtc-audio-processing-dev
  libcanberra-dev
  libsqlcipher-dev
  sqlcipher
  libsecret-1-dev
  libx11-dev
)

missing_count=0

echo "=== Lingo (Dino v0.5.1 + SQLCipher) Build Tools ==="
for tool in "${TOOLS[@]}"; do
  if path=$(command -v "$tool" 2>/dev/null); then
    printf "  [OK]      %-14s (%s)\n" "$tool" "$path"
  else
    printf "  [MISSING] %-14s\n" "$tool"
    missing_count=$((missing_count + 1))
  fi
done

echo ""
echo "=== Required pkg-config Modules ==="
for spec in "${PC_MODULES[@]}"; do
  mod="${spec%% *}"
  if pkg-config --exists "$spec" 2>/dev/null; then
    ver=$(pkg-config --modversion "$mod" 2>/dev/null || echo "ok")
    printf "  [OK]      %-28s (%s)\n" "$spec" "$ver"
  else
    printf "  [MISSING] %-28s\n" "$spec"
    missing_count=$((missing_count + 1))
  fi
done

echo ""
echo "=== Optional pkg-config Modules ==="
for spec in "${OPTIONAL_PC_MODULES[@]}"; do
  mod="${spec%% *}"
  if pkg-config --exists "$spec" 2>/dev/null; then
    ver=$(pkg-config --modversion "$mod" 2>/dev/null || echo "ok")
    printf "  [OK]      %-28s (%s)\n" "$spec" "$ver"
  else
    printf "  [WARN]    %-28s (optional)\n" "$spec"
  fi
done

echo ""
if [ "$missing_count" -eq 0 ]; then
  echo "All required tools and pkg-config dependencies are satisfied."
  exit 0
else
  echo "Missing $missing_count required tool(s)/module(s)."
  echo "Run ./scripts/install_deps.sh (or the command below) on Debian / Ubuntu 24.04 / Linux Mint 22.x:"
  echo ""
  echo "sudo apt update && sudo apt install -y \\"
  for i in "${!APT_PACKAGES[@]}"; do
    if [ "$i" -lt $(( ${#APT_PACKAGES[@]} - 1 )) ]; then
      echo "  ${APT_PACKAGES[$i]} \\"
    else
      echo "  ${APT_PACKAGES[$i]}"
    fi
  done
  exit 1
fi
