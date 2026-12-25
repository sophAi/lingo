#!/usr/bin/env bash
set -euo pipefail

export LANG=C.UTF-8
# Sanitize environment so conda/anaconda toolchains or libraries cannot leak into the .deb build
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
unset PKG_CONFIG_PATH LD_LIBRARY_PATH CFLAGS CXXFLAGS LDFLAGS CPATH LIBRARY_PATH CONDA_PREFIX CONDA_DEFAULT_ENV || true

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${ROOT_DIR}/build-deb"
OUTPUT_DIR="${ROOT_DIR}/dist"
VERSION="${LINGO_DEB_VERSION:-}"
SKIP_TESTS=0
STRIP_BINARIES=1
CLEAN_BUILD=0

usage() {
    cat <<'EOF'
Usage: ./build_deb.sh [OPTIONS]

Build an installable Debian package (.deb) of Lingo for Linux Mint 27 (MATE / Ubuntu 26.04 resolute).

Options:
  --version <ver>      Override Debian package version (or set LINGO_DEB_VERSION)
  --output-dir <dir>   Output directory for the generated .deb (default: ./dist)
  --build-dir <dir>    Meson release build directory (default: ./build-deb)
  --skip-tests         Skip running 'meson test' before packaging
  --no-strip           Do not strip debug symbols from packaged ELF binaries
  --clean              Remove the build directory before configuring
  -h, --help           Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            [[ $# -ge 2 ]] || { echo "Error: --version requires an argument" >&2; exit 2; }
            VERSION="$2"
            shift 2
            ;;
        --output-dir)
            [[ $# -ge 2 ]] || { echo "Error: --output-dir requires an argument" >&2; exit 2; }
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --build-dir)
            [[ $# -ge 2 ]] || { echo "Error: --build-dir requires an argument" >&2; exit 2; }
            BUILD_DIR="$2"
            shift 2
            ;;
        --skip-tests)
            SKIP_TESTS=1
            shift
            ;;
        --no-strip)
            STRIP_BINARIES=0
            shift
            ;;
        --clean)
            CLEAN_BUILD=1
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

REQUIRED_TOOLS=(meson ninja valac dpkg-deb dpkg-shlibdeps dpkg-architecture strip gzip md5sum du awk)
for tool in "${REQUIRED_TOOLS[@]}"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "Error: required tool '$tool' not found in system PATH." >&2
        echo "Run ./scripts/install_deps.sh or install dpkg-dev / binutils / meson." >&2
        exit 1
    fi
done

DEB_ARCH="$(dpkg --print-architecture)"
MULTIARCH="$(dpkg-architecture -qDEB_HOST_MULTIARCH)"

MINT_VER="27"
SUITE_CODENAME="resolute"
DISTRO_LABEL="Linux Mint 27 (MATE / Ubuntu 26.04 resolute)"
if [[ -r /etc/os-release ]]; then
    IFS='|' read -r OS_ID OS_VER OS_UBUNTU_CODE < <(
        # shellcheck disable=SC1091
        . /etc/os-release
        printf '%s|%s|%s\n' "${ID:-}" "${VERSION_ID:-}" "${UBUNTU_CODENAME:-}"
    )
    if [[ "${OS_ID}" == "linuxmint" && -n "${OS_VER}" ]]; then
        MINT_VER="${OS_VER}"
        SUITE_CODENAME="${OS_UBUNTU_CODE:-resolute}"
        DISTRO_LABEL="Linux Mint ${MINT_VER} (MATE / Ubuntu ${SUITE_CODENAME})"
    fi
fi

if [[ -z "$VERSION" ]]; then
    DATE_STAMP="$(date -u +%Y%m%d)"
    if command -v git >/dev/null 2>&1 && git -C "$ROOT_DIR" rev-parse --short HEAD >/dev/null 2>&1; then
        GIT_SHA="$(git -C "$ROOT_DIR" rev-parse --short HEAD)"
        GIT_COUNT="$(git -C "$ROOT_DIR" rev-list --count HEAD)"
        VERSION="0.5.2+lingo.${GIT_COUNT}.${DATE_STAMP}.${GIT_SHA}-1mint${MINT_VER}"
    else
        VERSION="0.5.2+lingo.0.${DATE_STAMP}-1mint${MINT_VER}"
    fi
fi

echo "=== Building Lingo .deb ==="
echo "  Root dir   : ${ROOT_DIR}"
echo "  Build dir  : ${BUILD_DIR}"
echo "  Output dir : ${OUTPUT_DIR}"
echo "  Distro     : ${DISTRO_LABEL}"
echo "  Arch       : ${DEB_ARCH} (${MULTIARCH})"
echo "  Version    : ${VERSION}"

if [[ "$CLEAN_BUILD" -eq 1 && -d "$BUILD_DIR" ]]; then
    echo ">>> Cleaning ${BUILD_DIR}..."
    rm -rf "$BUILD_DIR"
fi

if [[ ! -f "${BUILD_DIR}/build.ninja" ]]; then
    echo ">>> Configuring Meson release build..."
    meson setup "$BUILD_DIR" "$ROOT_DIR" \
        --prefix=/usr \
        --libdir="lib/${MULTIARCH}" \
        --buildtype=release \
        -Dset-install-rpath=false \
        -Dsqlcipher=enabled \
        -Dplugin-notification-sound=enabled
else
    echo ">>> Updating Meson release build configuration..."
    meson configure "$BUILD_DIR" \
        --prefix=/usr \
        --libdir="lib/${MULTIARCH}" \
        --buildtype=release \
        -Dset-install-rpath=false \
        -Dsqlcipher=enabled \
        -Dplugin-notification-sound=enabled
fi

echo ">>> Compiling Lingo..."
meson compile -C "$BUILD_DIR"

if [[ "$SKIP_TESTS" -eq 0 ]]; then
    echo ">>> Running unit tests..."
    meson test -C "$BUILD_DIR" --print-errorlogs
else
    echo ">>> Skipping unit tests (--skip-tests)"
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/lingo-deb-XXXXXX")"
cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

PKG_DIR="${TMP_DIR}/pkg"
mkdir -p "$PKG_DIR"

echo ">>> Installing into staging tree..."
meson install -C "$BUILD_DIR" --destdir "$PKG_DIR" --no-rebuild

# Provide 'lingo' CLI alias pointing to 'dino'
ln -sf dino "${PKG_DIR}/usr/bin/lingo"

# Remove development headers, Vala VAPIs, and unversioned lib*.so dev symlinks
rm -rf "${PKG_DIR}/usr/include" "${PKG_DIR}/usr/share/vala"
LIBDIR="${PKG_DIR}/usr/lib/${MULTIARCH}"
find "$LIBDIR" -maxdepth 1 -type l -name 'lib*.so' -delete

# Strip ELF binaries and shared libraries (keep plugin .so intact) and normalize .so permissions to 0644
if [[ "$STRIP_BINARIES" -eq 1 ]]; then
    echo ">>> Stripping ELF binaries and shared libraries..."
    strip --strip-unneeded "${PKG_DIR}/usr/bin/dino"
    find "$LIBDIR" -maxdepth 1 -type f -name 'lib*.so.*' -exec strip --strip-unneeded {} +
    find "${LIBDIR}/dino/plugins" -maxdepth 1 -type f -name '*.so' -exec strip --strip-unneeded {} +
fi
find "$LIBDIR" -maxdepth 1 -type f -name 'lib*.so.*' -exec chmod 0644 {} +
find "${LIBDIR}/dino/plugins" -maxdepth 1 -type f -name '*.so' -exec chmod 0644 {} +

# Install Debian copyright and changelog metadata
DOC_DIR="${PKG_DIR}/usr/share/doc/lingo"
mkdir -p "$DOC_DIR"

cat > "${DOC_DIR}/copyright" <<'EOF'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: Lingo
Source: https://github.com/sophAi/lingo

Files: *
Copyright: 2016-2025 Dino contributors
           2025-2026 Lingo contributors
License: GPL-3.0+

Files: main/data/sounds/purple/*
Copyright: Pidgin / libpurple contributors
License: GPL-2.0+

Files: main/data/sounds/freedesktop/*
Copyright: freedesktop.org sound-theme-freedesktop contributors
License: GPL-2.0+

License: GPL-3.0+
 This program is free software: you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation, either version 3 of the License, or
 (at your option) any later version.
 .
 On Debian/Ubuntu/Linux Mint systems, the complete text of the GNU General
 Public License version 3 can be found in "/usr/share/common-licenses/GPL-3".

License: GPL-2.0+
 This program is free software: you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation, either version 2 of the License, or
 (at your option) any later version.
 .
 On Debian/Ubuntu/Linux Mint systems, the complete text of the GNU General
 Public License version 2 can be found in "/usr/share/common-licenses/GPL-2".
EOF

CHANGELOG_DATE="$(date -R)"
cat > "${TMP_DIR}/changelog.Debian" <<EOF
lingo (${VERSION}) ${SUITE_CODENAME}; urgency=medium

  * Custom Lingo build for ${DISTRO_LABEL}.
  * Includes single-buddy focused chatbox, switchable LINE-style bubble mode
    with read receipts and adjustable gray meta font size, independent buddy
    list/chatbox/input background color and opacity settings, unified emoji and
    custom sticker panel with preview sizes and optimizer, two-way XMPP <iq>
    sticker-ref bandwidth-saving sync (urn:lingo:sticker-ref:0) with MUC and
    offline local download skip, merged multi-select Insert button, call
    ringtone/ringback/busy sounds, notification popup position and monitor
    selection, SQLCipher encryption, XHTML5 logger, classic 3D Pidgin theme,
    MATE tray icon, X11 global hotkeys, XEP-0424 retraction, and backup/restore.

 -- Lingo Maintainers <lingo@users.noreply.github.com>  ${CHANGELOG_DATE}
EOF
gzip -9n -c "${TMP_DIR}/changelog.Debian" > "${DOC_DIR}/changelog.Debian.gz"

# Generate shared library dependencies via dpkg-shlibdeps
echo ">>> Computing runtime library dependencies (dpkg-shlibdeps)..."
mkdir -p "${TMP_DIR}/debian"
cat > "${TMP_DIR}/debian/control" <<'EOF'
Source: lingo
Section: net
Priority: optional
Maintainer: Lingo Maintainers <lingo@users.noreply.github.com>

Package: lingo
Architecture: any
Description: Lingo XMPP desktop client
EOF

cat > "${TMP_DIR}/debian/shlibs.local" <<'EOF'
libdino 0 lingo
libqlite 0 lingo
libxmpp-vala 0 lingo
libcrypto-vala 0 lingo
EOF

ELF_TARGETS=("${PKG_DIR}/usr/bin/dino")
while IFS= read -r -d '' f; do
    ELF_TARGETS+=("$f")
done < <(find "$LIBDIR" -maxdepth 1 -type f -name 'lib*.so.*' -print0)
while IFS= read -r -d '' f; do
    ELF_TARGETS+=("$f")
done < <(find "${LIBDIR}/dino/plugins" -maxdepth 1 -type f -name '*.so' -print0)

SHLIBS_OUTPUT="$(cd "$TMP_DIR" && dpkg-shlibdeps -O -l"${LIBDIR}" "${ELF_TARGETS[@]}")"
RAW_SHLIBS_DEPENDS="$(printf '%s\n' "$SHLIBS_OUTPUT" | sed -n 's/^shlibs:Depends=//p' | head -n1)"

# Strip self-dependency on 'lingo' if present
FILTERED_DEPS=""
IFS=',' read -r -a dep_parts <<< "$RAW_SHLIBS_DEPENDS"
for part in "${dep_parts[@]}"; do
    trimmed="$(echo "$part" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    [[ -z "$trimmed" ]] && continue
    pkg_name="${trimmed%%[[:space:](]*}"
    if [[ "$pkg_name" == "lingo" ]]; then
        continue
    fi
    if [[ -z "$FILTERED_DEPS" ]]; then
        FILTERED_DEPS="$trimmed"
    else
        FILTERED_DEPS="${FILTERED_DEPS}, ${trimmed}"
    fi
done

EXTRA_RUNTIME_DEPS="gstreamer1.0-nice, gstreamer1.0-plugins-good, gstreamer1.0-plugins-bad, gstreamer1.0-plugins-ugly, libglib2.0-bin"
if [[ -n "$FILTERED_DEPS" ]]; then
    FULL_DEPENDS="${FILTERED_DEPS}, ${EXTRA_RUNTIME_DEPS}"
else
    FULL_DEPENDS="${EXTRA_RUNTIME_DEPS}"
fi

# Generate DEBIAN control files
DEBIAN_DIR="${PKG_DIR}/DEBIAN"
mkdir -p "$DEBIAN_DIR"
INSTALLED_SIZE="$(du -sk "$PKG_DIR" | awk '{print $1}')"

cat > "${DEBIAN_DIR}/control" <<EOF
Package: lingo
Version: ${VERSION}
Section: net
Priority: optional
Architecture: ${DEB_ARCH}
Installed-Size: ${INSTALLED_SIZE}
Maintainer: Lingo Maintainers <lingo@users.noreply.github.com>
Homepage: https://github.com/sophAi/lingo
Depends: ${FULL_DEPENDS}
Recommends: pidgin-data, gnome-keyring | libsecret-tools
Conflicts: dino-im, dino-im-common
Replaces: dino-im, dino-im-common
Provides: dino-im
Description: Pidgin-inspired modern XMPP desktop client based on Dino
 Lingo is a customized Linux desktop XMPP instant messaging client built on
 Dino v0.5.1 (Vala + GTK4 + libadwaita) for ${DISTRO_LABEL}.
 .
 Features include classic 3D Pidgin-style dual windows, single-buddy focused
 chatbox, switchable LINE-style bubble mode with read receipts and adjustable
 meta font size, independent background color/opacity settings for buddy list,
 chatbox, and input box, unified emoji & custom sticker panel with preview size
 presets and optimizer, two-way XMPP <iq> sticker-ref sync (saving upload and
 download bandwidth for matching pack+filename), merged multi-select Insert
 button, MATE Panel tray icon, SQLCipher (AES-256) encrypted local database,
 OMEMO/OpenPGP/DTLS-SRTP encryption with OMEMO safe auto-fallback, XHTML5 daily
 logging with encrypted backup and merge restore, custom styled notification
 popups with position/monitor selection, X11 global hotkeys, XEP-0424 message
 retraction, animated GIF playback, and Pidgin/call ringtone sound alerts.
EOF

cat > "${DEBIAN_DIR}/shlibs" <<'EOF'
libdino 0 lingo
libqlite 0 lingo
libxmpp-vala 0 lingo
libcrypto-vala 0 lingo
EOF

cat > "${DEBIAN_DIR}/triggers" <<'EOF'
activate-noawait ldconfig
EOF

cat > "${DEBIAN_DIR}/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "configure" ]; then
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database -q /usr/share/applications || true
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
    fi
fi
exit 0
EOF
chmod 0755 "${DEBIAN_DIR}/postinst"

cat > "${DEBIAN_DIR}/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "remove" ] || [ "$1" = "purge" ]; then
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database -q /usr/share/applications || true
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
    fi
fi
exit 0
EOF
chmod 0755 "${DEBIAN_DIR}/postrm"

# Generate md5sums for all regular files outside DEBIAN/
(
    cd "$PKG_DIR"
    find . -path './DEBIAN' -prune -o -type f -print | LC_ALL=C sort | sed 's|^\./||' | xargs -r md5sum
) > "${DEBIAN_DIR}/md5sums"

# Ensure normalized permissions on DEBIAN metadata and doc files
chmod 0644 "${DEBIAN_DIR}/control" "${DEBIAN_DIR}/shlibs" "${DEBIAN_DIR}/triggers" "${DEBIAN_DIR}/md5sums"
chmod 0644 "${DOC_DIR}/copyright" "${DOC_DIR}/changelog.Debian.gz"

mkdir -p "$OUTPUT_DIR"
DEB_PATH="${OUTPUT_DIR}/lingo_${VERSION}_${DEB_ARCH}.deb"
rm -f "$DEB_PATH"

echo ">>> Packing ${DEB_PATH}..."
dpkg-deb --root-owner-group --build "$PKG_DIR" "$DEB_PATH"

DEB_SIZE="$(du -h "$DEB_PATH" | awk '{print $1}')"
echo ""
echo "=== Build Complete ==="
echo "  Package : ${DEB_PATH}"
echo "  Size    : ${DEB_SIZE}"
echo "  Install : sudo apt install ${DEB_PATH}"
