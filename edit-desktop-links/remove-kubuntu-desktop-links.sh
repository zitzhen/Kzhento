#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only
#
# Remove Kubuntu's two stock desktop shortcuts - "Kubuntu Website" and "HOW-TO
# Guides" - from the image, together with the menu entries they point at and
# the tool that puts them back.
#
# Why this file: a fresh Kubuntu desktop draws exactly two launchers on the
# folder-view desktop, and both are Kubuntu's web links, not apps:
#
#   /etc/skel/Desktop/org.kubuntu.web.home.desktop   "Kubuntu Website"
#   /etc/skel/Desktop/org.kfocus.web.howtos.desktop  "HOW-TO Guides"
#
# They are dpkg symlinks into /usr/share/applications, shipped by
# kubuntu-settings-desktop, so every account created after the build inherits
# them (user-setup copies /etc/skel for the live user, Calamares for the
# installed one) and they show up on the desktop of a Kzhento image. Deleting
# only the symlinks is not enough: the same two entries are in the application
# menu, and a link whose target is gone draws as a broken icon rather than
# leaving a clean desktop. So the entries go too, which is what "no Kubuntu
# shortcuts" actually means.
#
# The third file is why the step cannot stop at the launchers:
# kubuntu-settings-desktop also ships
#
#   /usr/bin/kubuntu-restore-desktop-links
#   /usr/share/applications/org.kubuntu.restore-desktop-links.desktop
#
# a menu action whose only job is to copy the two /etc/skel/Desktop symlinks
# into the current user's desktop. With the symlinks removed it fails its own
# precondition ("... is not a symlink to a normal file!") and exits 1, so
# leaving it installed would trade two unwanted icons for a menu item that only
# ever errors. It is removed with its menu entry.
#
# The paths are dpkg-owned, so removal alone would come back on an upgrade or a
# reinstall - the same problem the stock wallpapers and the stock avatar have.
# /etc/dpkg/dpkg.cfg.d/zhento-desktop-links keeps them out of later unpacks;
# the package stays installed, because it is what carries the rest of the
# Kubuntu defaults. The filter names the individual files, not their
# directories: /etc/skel/Desktop and /usr/share/applications hold other entries
# the image keeps.
#
# Homes are cleaned too. The stock image ships no regular accounts, so this is
# normally a no-op - but an image that was built on top of a tree where one
# already existed (a real system, or a home copied from /etc/skel before this
# step ran) carries the links a second time. Only symlinks with these exact
# names are removed there; a real file with the same name is somebody's own
# launcher and is left in place.
#
# No .zhento-orig copy is kept for the desktop symlinks: a backup beside them
# in ~/Desktop would show up on the desktop as a plain file icon, which is the
# thing this step exists to remove. The menu entries and the tool do keep one,
# so what was taken out can still be read back from the image.
#
# Usage:
#   sudo ./remove-kubuntu-desktop-links.sh <target root>

set -e

die() {
    printf 'XX  %s\n' "$*" >&2
    exit 1
}
log() { printf '==> %s\n' "$*"; }

case "${1:-}" in
-h | --help)
    sed -n '6,58p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac

[ "$(id -u)" -eq 0 ] || die "root is required: sudo $0"

root=${1:-/}
root=$(cd "$root" && pwd) || die "Target not found: $1"
root=${root%/}
[ "$root" = "/" ] && root=''

# The stock launchers, by the file name both directories use.
LAUNCHERS="org.kfocus.web.howtos.desktop org.kubuntu.web.home.desktop"
# The tool that recreates the two symlinks above, and its menu entry.
RESTORE_TOOL=kubuntu-restore-desktop-links
RESTORE_ENTRY=org.kubuntu.restore-desktop-links.desktop

# keep_orig <file>: keep the stock file as <name>.zhento-orig on the first run,
# so a later diff can show what this step replaced. A second run leaves the
# backup alone.
keep_orig() {
    [ -e "$1.zhento-orig" ] || cp -a "$1" "$1.zhento-orig"
}

APPS="$root/usr/share/applications"
SKEL_DESKTOP="$root/etc/skel/Desktop"

log "Removing the stock Kubuntu desktop launchers"
for name in $LAUNCHERS; do
    entry="$APPS/$name"
    if [ ! -e "$entry" ]; then
        log "  /usr/share/applications/$name is not installed, nothing to remove"
        continue
    fi
    keep_orig "$entry"
    rm -f "$entry"
    log "  removed /usr/share/applications/$name"
done

# The desktop side. The directory itself stays: it belongs to the package, and
# an account created later expects ~/Desktop to exist.
for name in $LAUNCHERS; do
    link="$SKEL_DESKTOP/$name"
    if [ -L "$link" ]; then
        rm -f "$link"
        log "  removed /etc/skel/Desktop/$name"
    elif [ -e "$link" ]; then
        log "  /etc/skel/Desktop/$name is a regular file, leaving it alone"
    else
        log "  /etc/skel/Desktop/$name is not installed, nothing to remove"
    fi
done

# The restore tool: without the skel symlinks it can only fail, and its menu
# entry advertises a feature this image does not have.
for f in "$APPS/$RESTORE_ENTRY" "$root/usr/bin/$RESTORE_TOOL"; do
    if [ ! -e "$f" ]; then
        log "  ${f#"$root"} is not installed, nothing to remove"
        continue
    fi
    keep_orig "$f"
    rm -f "$f"
    log "  removed ${f#"$root"}"
done

# Homes that already exist in the tree: the two links were copied there from
# /etc/skel when the account was made. Reading /etc/passwd is what the other
# steps do too (edit-terminal), so an image with no accounts is a no-op.
if [ -f "$root/etc/passwd" ]; then
    while IFS=: read -r _ _ _ _ _ home _ || [ -n "$home" ]; do
        case "$home" in
        '' | / | /*/../* | /nonexistent) continue ;;
        esac
        desktop="$root$home/Desktop"
        [ -d "$desktop" ] || continue
        for name in $LAUNCHERS; do
            link="$desktop/$name"
            if [ -L "$link" ]; then
                rm -f "$link"
                log "  removed ${link#"$root"}"
            fi
        done
    done <"$root/etc/passwd"
fi

# Keep the files out on every later unpack of kubuntu-settings-desktop. The
# directory has to exist even when the target has no dpkg, so the file can be
# read by hand as documentation of what was removed.
CFG="$root/etc/dpkg/dpkg.cfg.d"
install -d -m 0755 "$CFG"
FILTER="$CFG/zhento-desktop-links"
{
    printf '# Kzhento: the stock Kubuntu desktop launchers are removed from this\n'
    printf '# image, with their menu entries and the tool that recreates the\n'
    printf '# symlinks. A dpkg path filter is the supported way to keep the files\n'
    printf '# of an installed package off disk without removing the package\n'
    printf '# itself (kubuntu-settings-desktop carries the rest of the Kubuntu\n'
    printf '# defaults). These are individual files, not directories:\n'
    printf '# /etc/skel/Desktop and /usr/share/applications still hold the other\n'
    printf '# entries the image ships.\n'
    printf '# Written by edit-desktop-links/remove-kubuntu-desktop-links.sh.\n'
    for name in $LAUNCHERS; do
        printf 'path-exclude=/etc/skel/Desktop/%s\n' "$name"
    done
    for name in $LAUNCHERS; do
        printf 'path-exclude=/usr/share/applications/%s\n' "$name"
    done
    printf 'path-exclude=/usr/share/applications/%s\n' "$RESTORE_ENTRY"
    printf 'path-exclude=/usr/bin/%s\n' "$RESTORE_TOOL"
} >"$FILTER"
chmod 0644 "$FILTER"
log "  installed the dpkg path filter: /etc/dpkg/dpkg.cfg.d/zhento-desktop-links"

# A launcher that is gone while something still names it is a desktop icon that
# cannot be opened. The application menu is built from the *.desktop files
# themselves, so the only place that can still spell these names is a
# look-and-feel layout script (Kubuntu's own has the block commented out; a
# theme that re-enables it would put the icons straight back on the desktop).
for js in "$root"/usr/share/plasma/look-and-feel/*/contents/layouts/*.js; do
    [ -f "$js" ] || continue
    for name in $LAUNCHERS; do
        if awk -v p="/usr/share/applications/$name" '
            { line = $0; sub(/^[ \t]+/, "", line) }
            line ~ /^(\/\/|#)/ { next }
            index(line, p) > 0 { found = 1 }
            END { exit !found }
        ' "$js"; then
            die "${js#"$root"} still puts /usr/share/applications/$name on the desktop"
        fi
    done
done

log "Done: the stock Kubuntu desktop launchers are gone"
