#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only
#
# Replace the "Welcome Center" first page with K-Zhento's own.
#
# Why this file: plasma-welcome shows a first-login tour whose first page is
# /usr/share/plasma/plasma-welcome/extra-pages/01-Kubuntu.qml. That page is not
# translated content - its heading, its body text and both of its images (the
# Kubuntu wordmark and a Donate badge linking to kubuntu.org) are written into
# the QML itself, and no gettext catalogue can override them, because upstream
# ships no plasma-welcome catalogue for the untranslated source language.
# Overwriting the file is therefore the only way to change what it says.
#
# ../edit-notification.sh already brands the notification that opens this
# window; this step is what brands the window itself.
#
# Usage:
#   sudo ./edit-welcome.sh <target root>
#
# Everything this step adds goes into extra-pages/kzhento/, never next to the
# page: plasma-welcome enumerates *every* regular file in extra-pages and loads
# each one as a page (App::distroPages() lists QDir::Files with no name filter,
# and Qt picks the parser by content, not by extension). A backup written as a
# sibling therefore comes back as a second page - the stock Kubuntu tour - one
# click after ours, and a PNG written as a sibling comes back as an error page.
# The stock page is kept as kzhento/01-Kubuntu.qml.zhento-orig, so the change
# can be undone and a plasma-welcome upgrade can be diffed against it.

set -e

die() {
    printf 'XX  %s\n' "$*" >&2
    exit 1
}
log() { printf '==> %s\n' "$*"; }

case "${1:-}" in
-h | --help)
    sed -n '6,29p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
cd "$SCRIPT_DIR" || exit 1

[ "$(id -u)" -eq 0 ] || die "root is required: sudo $0"

root=${1:-/}
root=$(cd "$root" && pwd) || die "Target not found: $1"
root=${root%/}
[ "$root" = "/" ] && root=''

PAGE="$SCRIPT_DIR/plasma-welcome/01-Kzhento.qml"
[ -f "$PAGE" ] || die "Page payload not found: $PAGE"

PAGES="$root/usr/share/plasma/plasma-welcome/extra-pages"
STOCK="$PAGES/01-Kubuntu.qml"

# Everything this step writes that is not a page lives in this subdirectory.
# plasma-welcome lists QDir::Files entries (directories excluded) and loads each
# as a page, so a file here is seen and a file one level down is not.
EXTRA="$PAGES/kzhento"
BACKUP="$EXTRA/01-Kubuntu.qml.zhento-orig"
LOGO="$EXTRA/kzhento-logo.png"

if [ ! -d "$PAGES" ]; then
    # plasma-welcome is not installed on every Kubuntu flavour; without it there
    # is no first-login tour to brand, so this is a skip, not a failure.
    log "No plasma-welcome in the target ($PAGES); skipping the Welcome Center page"
    exit 0
fi

# The images the page and its replacement use are rendered from the logo, so
# Pillow is needed even though this script writes no PNG itself. The artwork is
# rendered by ../edit-plymouth/render.py, the single definition of it.
PY_BIN=${PYTHON:-}
if [ -z "$PY_BIN" ]; then
    for c in python3 /usr/bin/python3; do
        if "$c" -c 'import PIL' >/dev/null 2>&1; then
            PY_BIN=$c
            break
        fi
    done
fi
[ -n "$PY_BIN" ] || die "Pillow is required (apt-get install python3-pil) or set PYTHON="

LOGO_DIR=${LOGO_DIR:-"$SCRIPT_DIR/../logo"}
[ -f "$LOGO_DIR/kzhento_transparent.png" ] ||
    die "Logo not found: $LOGO_DIR/kzhento_transparent.png (run edit-logo/edit-logo.sh first)"

RENDER=$(cd "$SCRIPT_DIR/../edit-plymouth" 2>/dev/null && pwd)/render.py
[ -f "$RENDER" ] || die "render.py not found next to edit-plymouth/"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

log "Rendering the K-Zhento wordmark for the page"
"$PY_BIN" "$RENDER" "$LOGO_DIR" "$WORK" >/dev/null || die "Failed to render artwork"

mkdir -p "$EXTRA"

# Older builds of this step wrote the backup and the wordmark next to the page,
# where plasma-welcome picked both of them up. Move those out of the way before
# installing, so re-running this on such an image (and not only a fresh build)
# repairs it.
for legacy in "$PAGES/01-Kubuntu.qml.zhento-orig" "$PAGES/kzhento-logo.png"; do
    [ -e "$legacy" ] || continue
    case "$legacy" in
    *.zhento-orig)
        if [ ! -e "$BACKUP" ]; then
            mv "$legacy" "$BACKUP"
            log "  moved a stray $legacy out of the page directory"
        else
            rm -f "$legacy"
            log "  removed a stale $legacy (the backup is already in kzhento/)"
        fi
        ;;
    *)
        rm -f "$legacy"
        log "  removed a stray $legacy from the page directory"
        ;;
    esac
done

# Keep the stock page once, before the first overwrite. A second run must not
# replace the backup with our own page.
if [ -f "$STOCK" ] && [ ! -e "$BACKUP" ]; then
    cp -a "$STOCK" "$BACKUP"
    log "  kept the stock page as $BACKUP"
fi

log "Installing the K-Zhento Welcome Center page"
install -m 0644 "$WORK/logo.png" "$LOGO"
install -m 0644 "$PAGE" "$STOCK"

# The page is replaced at the stock name because that is the page
# plasma-welcome has always shown first; nothing else is written beside it.
[ -f "$STOCK" ] || die "The page was not installed: $STOCK"
grep -q 'K-Zhento' "$STOCK" || die "The installed page does not mention K-Zhento"

# A file beside the page is a page. The backup and the wordmark above are the
# only files this step creates, and both live in kzhento/, so finding one of
# them here again means this script wrote to the wrong place: fail rather than
# ship a tour with an extra entry in it. Entries that are not ours are left
# alone - another flavour may legitimately ship pages of its own.
stray=$(find "$PAGES" -mindepth 1 -maxdepth 1 ! -type d \
    \( -name 'kzhento*' -o -name '*.zhento-orig' \) | head -n 1)
[ -z "$stray" ] ||
    die "$stray is in the page directory, where plasma-welcome would load it as a page; it belongs in $EXTRA"

log "Done: the Welcome Center first page is K-Zhento's"
