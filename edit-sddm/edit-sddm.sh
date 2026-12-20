#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only
#
# Rebrand the SDDM login screen: switch to the upstream Breeze theme, point its
# background at an installed wallpaper kpackage (default: Path, Risto
# Saukonpää / 林道), and remove the stock Kubuntu SDDM themes.
#
# Why this file: the desktop/lock-screen wallpaper steps (edit-wallpaper/) do
# not touch the display manager. Kubuntu ships its own SDDM themes ("kubuntu"
# and "kubuntu-light", owned by kubuntu-settings-desktop) with the Kubuntu gear
# backdrop baked into them, so even after /usr/share/wallpapers/Kubuntu* are
# removed the login screen keeps drawing the blurred blue gear.
#
# Three things have to happen together, without forking any upstream .deb:
#
#   1. Select the upstream "breeze" theme in /etc/sddm.conf.d/kde_settings.conf
#      ([Theme] Current=breeze), and repoint any other /etc/sddm.conf* entry
#      that explicitly names the removed "kubuntu" / "kubuntu-light" themes.
#      Writing to kde_settings.conf rather than a z-prefixed lock file keeps
#      KDE's "Login Screen (SDDM)" System Settings module working for the user
#      after installation, while still overriding /usr/lib/sddm/sddm.conf.d/.
#   2. Set Breeze's background via /usr/share/sddm/themes/breeze/theme.conf.user
#      (type=image, background=<concrete image file inside the wallpaper
#      kpackage>). SDDM loads theme.conf.user on top of theme.conf; it is not
#      owned by sddm-theme-breeze, so package upgrades never overwrite it, and
#      it is the same file System Settings writes when a user changes the login
#      background later. Unlike Plasma's desktop wallpaper, Breeze's QML Image
#      element needs a concrete image file path, not a kpackage directory URL.
#   3. Remove /usr/share/sddm/themes/kubuntu and kubuntu-light and install a
#      dpkg path filter (/etc/dpkg/dpkg.cfg.d/zhento-sddm) excluding their
#      contents ("/*"). kubuntu-settings-desktop stays installed (other defaults
#      depend on it), future upgrades unpack only empty directories (which have
#      no metadata.desktop, so SDDM and System Settings ignore them), and the
#      Kubuntu themes and their gear previews disappear from the login picker.
#
# Usage:
#   sudo ./edit-sddm.sh <target root>
#
# Environment:
#   SDDM_WALLPAPER   installed wallpaper kpackage for the login background
#                    (default: Path)

set -e

die() {
    printf 'XX  %s\n' "$*" >&2
    exit 1
}
log() { printf '==> %s\n' "$*"; }

case "${1:-}" in
-h | --help)
    sed -n '6,44p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac

[ "$(id -u)" -eq 0 ] || die "root is required: sudo $0"

root=${1:-/}
root=$(cd "$root" && pwd) || die "Target not found: $1"
root=${root%/}
[ "$root" = "/" ] && root=''

NAME=${SDDM_WALLPAPER:-Path}

# The name ends up in filesystem paths and INI values, so restrict it to what a
# wallpaper kpackage directory may be called.
case "$NAME" in
'' | *[!A-Za-z0-9_-]*) die "Not a valid wallpaper name: $NAME" ;;
esac

WALLPAPERS="$root/usr/share/wallpapers"
PKG="$WALLPAPERS/$NAME"
[ -d "$PKG" ] || die "Wallpaper not installed in the target: $PKG"
[ -f "$PKG/metadata.json" ] || die "Not a wallpaper kpackage (no metadata.json): $PKG"

# Pick the highest-resolution image inside the kpackage. Plasma wallpapers ship
# <W>x<H>.<ext> files under contents/images/; fall back to contents/ for
# single-file layouts.
SEARCH_DIR="$PKG/contents/images"
[ -d "$SEARCH_DIR" ] || SEARCH_DIR="$PKG/contents"
SELECTED=$(find "$SEARCH_DIR" -type f \
    \( -name '*.png' -o -name '*.jpg' -o -name '*.jpeg' -o -name '*.webp' -o -name '*.svg' -o -name '*.svgz' \) \
    2>/dev/null | LC_ALL=C sort | awk '
    {
        path = $0
        base = path
        sub(/^.*\//, "", base)
        area = 0
        if (base ~ /^[0-9]+x[0-9]+\./) {
            dim = base
            sub(/\..*$/, "", dim)
            x = index(dim, "x")
            w = substr(dim, 1, x - 1) + 0
            h = substr(dim, x + 1) + 0
            area = w * h
        }
        if (NR == 1 || area > best_area) {
            best_area = area
            best = path
        }
    }
    END { if (best != "") print best }
')
[ -n "$SELECTED" ] && [ -s "$SELECTED" ] ||
    die "Wallpaper has no usable image files: $SEARCH_DIR"

# Convert to the absolute path inside the target image (never leak $root).
BG_PATH=${SELECTED#"$root"}
case "$BG_PATH" in
/usr/share/wallpapers/"$NAME"/*) ;;
*) die "Unexpected wallpaper image path: $BG_PATH" ;;
esac

# The upstream Breeze SDDM theme must be present before we switch to it;
# selecting a theme that is not installed leaves SDDM on its built-in fallback.
BREEZE="$root/usr/share/sddm/themes/breeze"
[ -d "$BREEZE" ] || die "SDDM breeze theme not installed in the target: $BREEZE"
if [ ! -f "$BREEZE/theme.conf" ] && [ ! -f "$BREEZE/metadata.desktop" ]; then
    die "SDDM breeze theme looks incomplete (no theme.conf or metadata.desktop): $BREEZE"
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# keep_orig <file>: keep the stock file as <name>.zhento-orig on the first run.
keep_orig() {
    [ -e "$1.zhento-orig" ] || cp -a "$1" "$1.zhento-orig"
}

# set_ini_key <in> <out> <section> <key> <value>: set key=value under [section]
# while keeping all other sections and keys intact. POSIX awk (mawk/gawk safe).
set_ini_key() {
    in_file=$1
    out_file=$2
    section=$3
    key=$4
    val=$5

    awk -v target_sec="$section" -v target_key="$key" -v target_val="$val" '
    BEGIN {
        in_sec = 0
        found_sec = 0
        wrote = 0
        prev_blank = 0
    }
    /^\[[^]]+\][[:space:]]*$/ {
        if (in_sec && !wrote) {
            print target_key "=" target_val
            wrote = 1
        }
        line = $0
        sub(/^[[:space:]]*\[/, "", line)
        sub(/\][[:space:]]*$/, "", line)
        if (line == target_sec) {
            in_sec = 1
            found_sec = 1
        } else {
            in_sec = 0
        }
        print
        prev_blank = 0
        next
    }
    {
        if (in_sec) {
            k = $0
            sub(/^[[:space:]]*/, "", k)
            if (index(k, "=") > 0) {
                lhs = substr(k, 1, index(k, "=") - 1)
                sub(/[[:space:]]*$/, "", lhs)
                if (lhs == target_key) {
                    if (!wrote) {
                        print target_key "=" target_val
                        wrote = 1
                        prev_blank = 0
                    }
                    next
                }
            }
        }
        print
        prev_blank = ($0 ~ /^[[:space:]]*$/)
    }
    END {
        if (in_sec && !wrote) {
            print target_key "=" target_val
        } else if (!found_sec) {
            if (NR > 0 && !prev_blank) {
                print ""
            }
            print "[" target_sec "]"
            print target_key "=" target_val
        }
    }
    ' "$in_file" >"$out_file"
}

# write_if_changed <staged> <dest>: install <staged> to <dest> with 0644,
# backing up a pre-existing <dest> as .zhento-orig once if its content changes.
write_if_changed() {
    staged=$1
    dest=$2

    if [ -f "$dest" ]; then
        if cmp -s "$staged" "$dest"; then
            return 0
        fi
        keep_orig "$dest"
    fi
    install -d -m 0755 "$(dirname "$dest")"
    install -m 0644 "$staged" "$dest"
}

# read_theme_current <file>: print the last [Theme] Current= value in <file>.
read_theme_current() {
    awk '
    /^\[[^]]+\][[:space:]]*$/ {
        line = $0
        sub(/^[[:space:]]*\[/, "", line)
        sub(/\][[:space:]]*$/, "", line)
        in_sec = (line == "Theme")
        next
    }
    in_sec {
        k = $0
        sub(/^[[:space:]]*/, "", k)
        if (index(k, "=") > 0) {
            lhs = substr(k, 1, index(k, "=") - 1)
            sub(/[[:space:]]*$/, "", lhs)
            if (lhs == "Current") {
                rhs = substr(k, index(k, "=") + 1)
                sub(/^[[:space:]]*/, "", rhs)
                sub(/[[:space:]]*$/, "", rhs)
                val = rhs
            }
        }
    }
    END { if (val != "") print val }
    ' "$1"
}

# ---------------------------------------------------------------------------
# 1. Configure Breeze's background via theme.conf.user
# ---------------------------------------------------------------------------
log "Setting the SDDM Breeze background to $NAME ($BG_PATH)"
THEME_USER="$BREEZE/theme.conf.user"
if [ -f "$THEME_USER" ]; then
    cp "$THEME_USER" "$WORK/theme.0"
else
    : >"$WORK/theme.0"
fi
set_ini_key "$WORK/theme.0" "$WORK/theme.1" General type image
set_ini_key "$WORK/theme.1" "$WORK/theme.2" General background "$BG_PATH"
write_if_changed "$WORK/theme.2" "$THEME_USER"
log "  /usr/share/sddm/themes/breeze/theme.conf.user"

# ---------------------------------------------------------------------------
# 2. Switch SDDM's active theme to breeze
# ---------------------------------------------------------------------------
log "Setting the SDDM theme to breeze"
SDDM_CONF_DIR="$root/etc/sddm.conf.d"
install -d -m 0755 "$SDDM_CONF_DIR"
KDE_SETTINGS="$SDDM_CONF_DIR/kde_settings.conf"
if [ -f "$KDE_SETTINGS" ]; then
    cp "$KDE_SETTINGS" "$WORK/kde.0"
else
    : >"$WORK/kde.0"
fi
set_ini_key "$WORK/kde.0" "$WORK/kde.1" Theme Current breeze
write_if_changed "$WORK/kde.1" "$KDE_SETTINGS"
log "  /etc/sddm.conf.d/kde_settings.conf"

# Repoint any other /etc/sddm.conf* file that explicitly selects one of the
# removed Kubuntu themes. A drop-in sorting after kde_settings.conf (such as
# kubuntu_settings.conf) or a legacy /etc/sddm.conf would otherwise win over
# kde_settings.conf and point SDDM at a theme that is about to be removed.
for conf in "$SDDM_CONF_DIR"/*.conf "$root/etc/sddm.conf"; do
    [ -f "$conf" ] || continue
    [ "$conf" = "$KDE_SETTINGS" ] && continue
    cur=$(read_theme_current "$conf")
    case "$cur" in
    kubuntu | kubuntu-light)
        set_ini_key "$conf" "$WORK/other.conf" Theme Current breeze
        write_if_changed "$WORK/other.conf" "$conf"
        log "  repointed ${conf#"$root"} (was Current=$cur)"
        ;;
    esac
done

# ---------------------------------------------------------------------------
# 3. Remove the stock Kubuntu SDDM themes and keep them out on dpkg unpacks
# ---------------------------------------------------------------------------
STOCK_THEMES="kubuntu kubuntu-light"
log "Removing the stock Kubuntu SDDM themes"
for t in $STOCK_THEMES; do
    dir="$root/usr/share/sddm/themes/$t"
    if [ ! -d "$dir" ]; then
        log "  $t is not installed, nothing to remove"
        continue
    fi
    rm -rf "$dir"
    log "  removed /usr/share/sddm/themes/$t"
done

# Keep the removed themes out on every later unpack of kubuntu-settings-desktop.
# The "/*" suffix matters: excluding the directory itself makes dpkg fail on
# the next unpack, while excluding its contents leaves an empty directory that
# has no metadata.desktop and is ignored by SDDM and System Settings.
CFG="$root/etc/dpkg/dpkg.cfg.d"
install -d -m 0755 "$CFG"
FILTER="$CFG/zhento-sddm"
{
    printf '# Kzhento: the stock Kubuntu SDDM themes are removed from this image.\n'
    printf '# A dpkg path filter is the supported way to keep the files of an\n'
    printf '# installed package off disk without removing the package itself\n'
    printf '# (kubuntu-settings-desktop carries the rest of the Kubuntu defaults).\n'
    printf '# The "/*" suffix keeps the empty directory so dpkg unpacks succeed;\n'
    printf '# without metadata.desktop, SDDM and System Settings ignore it.\n'
    printf '# Written by edit-sddm/edit-sddm.sh.\n'
    for t in $STOCK_THEMES; do
        printf 'path-exclude=/usr/share/sddm/themes/%s/*\n' "$t"
    done
} >"$WORK/zhento-sddm"
if [ ! -f "$FILTER" ] || ! cmp -s "$WORK/zhento-sddm" "$FILTER"; then
    install -m 0644 "$WORK/zhento-sddm" "$FILTER"
fi
log "  installed the dpkg path filter: /etc/dpkg/dpkg.cfg.d/zhento-sddm"

# ---------------------------------------------------------------------------
# 4. Self-check: verify the configured theme and background resolve in $root
# ---------------------------------------------------------------------------
[ -f "$root$BG_PATH" ] ||
    die "Configured SDDM background does not exist in the target: $BG_PATH"
[ "$(read_theme_current "$KDE_SETTINGS")" = "breeze" ] ||
    die "/etc/sddm.conf.d/kde_settings.conf does not select Current=breeze"
for conf in "$SDDM_CONF_DIR"/*.conf "$root/etc/sddm.conf"; do
    [ -f "$conf" ] || continue
    cur=$(read_theme_current "$conf")
    case "$cur" in
    kubuntu | kubuntu-light)
        die "${conf#"$root"} still selects a removed SDDM theme: $cur"
        ;;
    esac
done

log "Done: SDDM uses breeze with $NAME ($BG_PATH) and the Kubuntu themes are gone"
