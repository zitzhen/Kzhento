#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only
#
# Replace the stock Kubuntu profile picture with the Kzhento mark, in every
# place the image draws one, and take the stock Kubuntu avatar out of the
# "Change avatar" gallery.
#
# The picture is not a setting: it is a public file that each new account
# inherits, so three copies have to change, not one.
#
#  - /etc/skel/.face is what a new account's home gets. accountsservice's user
#    template (accountsservice/user-templates/administrator) spells
#    Icon=${HOME}/.face, so every account created after this - the live user
#    that user-setup makes, and the one Calamares makes on install - copies this
#    file. A stock Kubuntu ships the same drawing as kubuntu-bug.png (the round
#    blue gear, re-encoded, so the two files are not byte-identical), which is
#    why the avatar is that emblem on a fresh image no matter what the account
#    is called. Its .face.icon is a symlink to it.
#
#  - /usr/share/sddm/themes/<theme>/faces/.face.icon is the greeter's own
#    fallback. sddm's UserModel prefers a per-user face ($HOME/.face.icon, then
#    <FacesDir>/<user>.face.icon, then AccountsService's icon file) and only
#    falls back to the theme's copy for the empty "type a username" row - but
#    the stock Kubuntu theme ships .face.icon there too, and leaving it means
#    the login screen keeps drawing the gear next to the username prompt.
#    Every theme that has one gets the mark: the image ships kubuntu and
#    kubuntu-light, and both are owned by kubuntu-settings-desktop.
#
#  - /usr/share/plasma/avatars/kzhento.png is new artwork for the gallery the
#    "Change avatar" button opens. plasma-workspace's users KCM builds that
#    gallery from every *.png and *.jpg under plasma/avatars, recursively
#    (kcms/users/src/kcm.cpp), so dropping one file in is the whole change; it
#    then also becomes the picture a user can pick back after changing it.
#
# The stock Kubuntu avatar is removed rather than only shadowed:
# plasma/avatars/kubuntu-bug.png is what /etc/skel/.face is a copy *of*, and
# the point of this step is that the Kubuntu emblem is no longer offered
# anywhere. Its path is a dpkg-owned file, so removal alone would come back on
# an upgrade or a reinstall - a dpkg path filter keeps it out on later unpacks,
# the same way the stock wallpapers are handled. The Konqi/photo gallery is
# KDE's own artwork, not Kubuntu's, and is left alone.
#
# /etc/skel/.face is a dpkg conffile: dpkg keeps a locally changed copy across
# upgrades, so it does not need the filter. Anything else at the removed paths
# (a local edit, a newer package) is kept as <name>.zhento-orig the first time,
# like every other step in this repository does with stock artwork.
#
# Usage:
#   sudo ./edit-avatar.sh <logo dir> <target root>
#
# Environment:
#   PYTHON   python3 interpreter with Pillow (default: auto-detect)

set -e

die() {
    printf 'XX  %s\n' "$*" >&2
    exit 1
}
log() { printf '==> %s\n' "$*"; }

case "${1:-}" in
-h | --help)
    sed -n '6,54p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac

# switch to script dir, so relative paths always work
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
cd "$SCRIPT_DIR" || exit 1

[ "$(id -u)" -eq 0 ] || die "root is required: sudo $0"

LOGO_DIR=${1:-}
root=${2:-/}
[ -n "$LOGO_DIR" ] || die "Usage: $0 <logo dir> <target root>"
[ -f "$LOGO_DIR/kzhento_transparent.png" ] || die "Logo not found: $LOGO_DIR/kzhento_transparent.png"
root=$(cd "$root" && pwd) || die "Target not found: $2"
root=${root%/}
[ "$root" = "/" ] && root=''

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

RENDER="$SCRIPT_DIR/../edit-plymouth/render.py"
[ -f "$RENDER" ] || die "render.py not found next to edit-avatar/"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

log "Rendering the K-Zhento mark"
"$PY_BIN" "$RENDER" "$LOGO_DIR" "$WORK" >/dev/null || die "Failed to render artwork"

# The avatar is the ringed mark on a disc of the brand blue, the way the stock
# Kubuntu picture is a disc too. Two reasons it is not the bare transparent
# mark: accountsservice hands whatever file is here to Plasma's circular avatar
# mask, and every consumer (the KCM's AvatarButton, the greeter, kickoff) draws
# it small - 16 to 48 px. The blue disc keeps the silhouette readable at those
# sizes, where the mark's thin ring would turn to a smudge on the light panel.
FACE_SIZE=512
# Share of the disc the mark covers. The stock picture leaves a margin around
# its gear, and a mark that touches the rim looks cropped once the circular
# mask is applied.
FACE_INSET=0.80

"$PY_BIN" - "$WORK" "$FACE_SIZE" "$FACE_INSET" <<'PY' || die "Failed to render the avatar"
import sys
from pathlib import Path

from PIL import Image, ImageDraw

work, size, inset_share = Path(sys.argv[1]), int(sys.argv[2]), float(sys.argv[3])

# The brand accent the logo is drawn in (render.py's ACCENT is the darker,
# boot-screen variant of the same blue; the desktop keeps the artwork's own).
BLUE = (0, 119, 255, 255)

mark = Image.open(work / "mark.png").convert("RGBA")

disc = Image.new("RGBA", (size, size), (0, 0, 0, 0))
ImageDraw.Draw(disc).ellipse((0, 0, size - 1, size - 1), fill=BLUE)

inner = int(size * inset_share)
white = Image.new("RGBA", (inner, inner), (255, 255, 255, 255))
white.putalpha(mark.resize((inner, inner), Image.LANCZOS).split()[3])
disc.alpha_composite(white, ((size - inner) // 2, (size - inner) // 2))

disc.save(work / "face.png")
PY
[ -s "$WORK/face.png" ] || die "The rendered avatar is empty"

# install_face <destination> <label>
#
# Writes the avatar over a stock picture, keeping the stock one as
# <name>.zhento-orig on the first run. Idempotent: a second run overwrites the
# same file with the same bytes and leaves the backup alone.
install_face() {
    dest=$1
    label=$2

    if [ -e "$dest" ] && [ ! -e "$dest.zhento-orig" ]; then
        cp -a "$dest" "$dest.zhento-orig"
    fi

    install -d -m 0755 "$(dirname "$dest")"
    install -m 0644 "$WORK/face.png" "$dest"
    log "  $label"
}

# The new account's picture. /etc/skel is a directory in the image even on a
# minimal tree, and the file is a conffile of kubuntu-settings-desktop, so this
# is a plain overwrite with the stock copy kept next to it.
SKEL="$root/etc/skel"
if [ -d "$SKEL" ]; then
    install_face "$SKEL/.face" "/etc/skel/.face"
    # The greeter and Plasma also look at $HOME/.face.icon. In the stock image
    # it is a symlink to .face, which is rewritten above; a real file there
    # would be a second copy that has to be replaced too.
    if [ -f "$SKEL/.face.icon" ] && [ ! -L "$SKEL/.face.icon" ]; then
        install_face "$SKEL/.face.icon" "/etc/skel/.face.icon"
    fi
else
    log "  no /etc/skel in the image, skipping the new-account picture"
fi

# The greeter's fallback picture, for every theme that ships one.
faces=0
for theme in "$root"/usr/share/sddm/themes/*; do
    [ -d "$theme/faces" ] || continue
    [ -e "$theme/faces/.face.icon" ] || [ -L "$theme/faces/.face.icon" ] || continue
    install_face "$theme/faces/.face.icon" "${theme#"$root"}/faces/.face.icon"
    faces=$((faces + 1))
done
[ "$faces" -gt 0 ] ||
    log "  no SDDM theme with a face in the image, skipping the greeter picture"

# The gallery entry: a new file, so nothing is backed up and the name is what
# the KCM lists it as. The directory is created when the image somehow has no
# plasma/avatars (a tree without Plasma), which is harmless: the KCM only reads
# directories that exist.
AVATARS="$root/usr/share/plasma/avatars"
if [ -d "$root/usr/share/plasma" ]; then
    install -d -m 0755 "$AVATARS"
    install -m 0644 "$WORK/face.png" "$AVATARS/kzhento.png"
    log "  /usr/share/plasma/avatars/kzhento.png"
fi

# Take the stock Kubuntu picture out of the gallery.
#
# The file is dpkg-owned (kubuntu-settings-desktop), so removing it is not
# enough on its own: a later upgrade or reinstall unpacks it again. The path
# filter below is the supported way to make that unpack skip the file - the
# package stays installed, since it is what carries the rest of the Kubuntu
# default settings. The filter names the single file, not the directory: the
# Konqi artwork and the photo gallery in the same directory are KDE's, and
# excluding the directory would empty it on the next unpack.
STOCK_AVATAR="$AVATARS/kubuntu-bug.png"
if [ -e "$STOCK_AVATAR" ]; then
    [ -e "$STOCK_AVATAR.zhento-orig" ] || cp -a "$STOCK_AVATAR" "$STOCK_AVATAR.zhento-orig"
    rm -f "$STOCK_AVATAR"
    log "  removed /usr/share/plasma/avatars/kubuntu-bug.png"
else
    log "  /usr/share/plasma/avatars/kubuntu-bug.png is not installed, nothing to remove"
fi

# The deletion must not leave a settings file pointing at the removed path.
# kubuntu-settings-desktop ships two copies of kcm-about-distrorc and both
# spell LogoPath as this very file. /etc/xdg is the one that wins - it comes
# first in XDG_CONFIG_DIRS and the kf5-settings copy says so in its own header -
# and edit-os-release/edit-about-system.sh already rewrites it to the icon name,
# so the About page is covered. The kf5-settings copy is rewritten here all the
# same, because a stale absolute path to a file that no longer exists is exactly
# the kind of dangling reference a later tool reads and renders as a blank logo.
#
# It is not a conffile, so an upgrade of kubuntu-settings-desktop restores the
# stock copy; /etc/xdg still takes precedence, which is why the deletion stays
# safe even then.
for rc in "$root/etc/xdg/kcm-about-distrorc" \
    "$root/usr/share/kubuntu-default-settings/kf5-settings/kcm-about-distrorc"; do
    [ -f "$rc" ] || continue
    if grep -q '^LogoPath=.*/kubuntu-bug\.png$' "$rc"; then
        [ -e "$rc.zhento-orig" ] || cp -a "$rc" "$rc.zhento-orig"
        sed 's|^LogoPath=.*/kubuntu-bug\.png$|LogoPath=start-here-kde|' "$rc" >"$rc.zhento-new"
        cat "$rc.zhento-new" >"$rc"
        rm -f "$rc.zhento-new"
        log "  ${rc#"$root"}: LogoPath now start-here-kde"
    fi
done

# Keep it out on every later unpack. The directory has to exist even when the
# target has no dpkg, so the file can be read as documentation of what was
# removed.
CFG="$root/etc/dpkg/dpkg.cfg.d"
install -d -m 0755 "$CFG"
{
    printf '# Kzhento: the stock Kubuntu profile picture is removed from this image.\n'
    printf '# A dpkg path filter is the supported way to keep the files of an\n'
    printf '# installed package off disk without removing the package itself\n'
    printf '# (kubuntu-settings-desktop is what carries the rest of the Kubuntu\n'
    printf '# defaults). Only this one file is excluded: the Konqi avatars and\n'
    printf '# the photo gallery next to it are KDE artwork and stay.\n'
    printf 'path-exclude=/usr/share/plasma/avatars/kubuntu-bug.png\n'
} >"$CFG/zhento-avatar"

log "Done: the profile picture is the Kzhento mark"
