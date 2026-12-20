#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Audit the branded surfaces of a release ISO without booting it.
#
# verify-artifact.sh is the build gate: it runs in the same job that produced
# the image, so it only ever sees a fresh build. This script answers the other
# question - "what does the ISO we are about to ship actually show?" - and it
# works on a download, long after the build tree is gone. Every surface that
# build.sh brands is reported as branded or stock, so a release cut from a
# checkout that predates a branding step is caught before it is published.
#
# Usage:
#   bash tests/release-iso-probe.sh <iso>
#   bash tests/release-iso-probe.sh <dir>     # dir holding filesystem.squashfs
#                                             # (or casper/) and initrd
#
# Environment:
#   KEEP_WORK  1 to keep the extracted layer and initramfs for inspection
#
# The image layer has to be unpacked from the ISO to be searched, so the work
# directory needs about 6G. Nothing here needs root, and the ISO is only read.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)

# shellcheck source=tests/lib/welcome-pages.sh
. "$REPO_DIR/tests/lib/welcome-pages.sh"

TARGET=${1:-}
[ -n "$TARGET" ] || {
    printf 'Usage: bash tests/release-iso-probe.sh <iso | extracted dir>\n' >&2
    exit 2
}
[ -e "$TARGET" ] || {
    printf 'XX  not found: %s\n' "$TARGET" >&2
    exit 2
}

for c in unsquashfs awk sed grep; do
    command -v "$c" >/dev/null 2>&1 || {
        printf 'XX  missing command: %s\n' "$c" >&2
        exit 2
    }
done

WORK=$(mktemp -d)
cleanup() {
    if [ "${KEEP_WORK:-0}" = "1" ]; then
        printf '\n..  kept extracted files in %s\n' "$WORK"
    else
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

fail=0
branded() { printf 'ok  %s\n' "$*"; }
stock() {
    printf 'XX  %s\n' "$*"
    fail=$((fail + 1))
}
note() { printf '..  %s\n' "$*"; }

# ---------------------------------------------------------------------------
# Locate the image layer and the initramfs: either in an already-extracted
# directory, or inside the ISO.
# ---------------------------------------------------------------------------
if [ -d "$TARGET" ]; then
    SFS=""
    for candidate in "$TARGET/filesystem.squashfs" "$TARGET/casper/filesystem.squashfs"; do
        [ -f "$candidate" ] && SFS=$candidate && break
    done
    [ -n "$SFS" ] || {
        printf 'XX  no filesystem.squashfs under %s\n' "$TARGET" >&2
        exit 2
    }
    INITRD="$TARGET/initrd"
    [ -f "$INITRD" ] || INITRD="$TARGET/casper/initrd"
    [ -f "$INITRD" ] || {
        printf 'XX  no casper/initrd under %s\n' "$TARGET" >&2
        exit 2
    }
else
    command -v xorriso >/dev/null 2>&1 || {
        printf 'XX  xorriso is needed to read an ISO\n' >&2
        exit 2
    }
    ISO=$TARGET
    note "extracting the image layer from $(basename "$ISO")"

    # Layered ISOs name the default layer in casper/install-sources.yaml; the
    # classic layout has one casper/filesystem.squashfs.
    layer=filesystem.squashfs
    if xorriso -osirrox on -indev "$ISO" -extract /casper/install-sources.yaml \
        "$WORK/install-sources.yaml" >/dev/null 2>&1 && [ -s "$WORK/install-sources.yaml" ]; then
        layer=$(awk '
            /^- default: true/  { def = 1; next }
            /^- default: false/ { def = 0; next }
            def && /^  path: /  { sub(/^  path: /, ""); print; exit }
        ' "$WORK/install-sources.yaml")
        [ -n "$layer" ] || {
            printf 'XX  cannot read the default layer from casper/install-sources.yaml\n' >&2
            exit 2
        }
    fi

    xorriso -osirrox on:auto_chmod_on -indev "$ISO" \
        -extract "/casper/$layer" "$WORK/$layer" >/dev/null 2>&1 || {
        printf 'XX  cannot extract /casper/%s from the ISO\n' "$layer" >&2
        exit 2
    }
    xorriso -osirrox on:auto_chmod_on -indev "$ISO" \
        -extract /casper/initrd "$WORK/initrd" >/dev/null 2>&1 || {
        printf 'XX  cannot extract /casper/initrd from the ISO\n' >&2
        exit 2
    }
    SFS="$WORK/$layer"
    INITRD="$WORK/initrd"
fi

image() { unsquashfs -cat "$SFS" "$1" 2>/dev/null; }

# Listing one path also prints its leading directories, so the mode and target
# of an entry are read from the line whose name is exactly that path.
entry() {
    unsquashfs -lls "$SFS" "$1" 2>/dev/null |
        sed -n 's/^\([^ ]*\) [^ ]* *[0-9]* [0-9-]* [0-9:]* squashfs-root\(.*\)$/\1 \2/p' |
        awk -v p="/${1#/}" '$2 == p { print; exit }'
}

# -cat follows symlinks and fails on directories, which is enough to tell an
# installed file from a missing one.
present() { unsquashfs -cat "$SFS" "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------------------------
# Boot splash: the theme is only on screen once it is baked into the initramfs,
# so the initramfs is what gets checked, not just the image's theme directory.
# ---------------------------------------------------------------------------
printf '== boot splash (initramfs + image)\n'

INITRD_DIR="$WORK/initramfs"
mkdir -p "$INITRD_DIR"
if command -v unmkinitramfs >/dev/null 2>&1; then
    unmkinitramfs "$INITRD" "$INITRD_DIR" >/dev/null 2>&1 || true
else
    (cd "$INITRD_DIR" && zstd -dc "$INITRD" | cpio -idm --quiet) >/dev/null 2>&1 || true
fi
# unmkinitramfs puts the main archive in main/ on some versions and at the top
# on others; the plymouth themes are in whichever directory has them.
for nested in "$INITRD_DIR" "$INITRD_DIR"/main "$INITRD_DIR"/*/; do
    [ -d "$nested/usr/share/plymouth" ] && INITRD_DIR=${nested%/} && break
done

if [ -d "$INITRD_DIR/usr/share/plymouth/themes/minimal" ]; then
    branded "initramfs carries the Kzhento theme"
else
    stock "initramfs has no Kzhento theme (boot still draws a stock one)"
fi

if present usr/share/plymouth/themes/minimal/minimal.plymouth; then
    branded "image carries /usr/share/plymouth/themes/minimal"
else
    stock "image has no /usr/share/plymouth/themes/minimal"
fi

alt=$(entry etc/alternatives/default.plymouth)
case "$alt" in
*'->'*minimal*) branded "default.plymouth -> Kzhento theme (${alt##*-> })" ;;
*'->'*) stock "default.plymouth -> ${alt##*-> }" ;;
*) stock "default.plymouth is missing or not a symlink" ;;
esac

# The stock spinner theme's watermark.png is a dpkg symlink into
# /usr/share/pixmaps; a stock image keeps it, a branded one replaces it.
mode=$(entry usr/share/plymouth/themes/spinner/watermark.png | awk '{ print $1 }')
case "$mode" in
-*) branded "spinner/watermark.png is a regular file" ;;
l*) stock "spinner/watermark.png is still the dpkg symlink into /usr/share/pixmaps" ;;
*) note "spinner/watermark.png not listed (theme may be absent)" ;;
esac

# ---------------------------------------------------------------------------
# The other branded surfaces, each written by its own build step.
# ---------------------------------------------------------------------------
printf '== wordmark, welcome center, about page, login shell, hostname\n'

if present usr/share/pixmaps/ubuntu-logo-text-dark.png.zhento-orig; then
    branded "/usr/share/pixmaps wordmark replaced (upstream kept as .zhento-orig)"
else
    stock "/usr/share/pixmaps wordmark not replaced (no .zhento-orig backup)"
fi

if present usr/share/backgrounds/kzhento/kzhento.png; then
    branded "Kzhento logo installed under /usr/share/backgrounds/kzhento"
else
    stock "/usr/share/backgrounds/kzhento is missing"
fi

for lang in en zh_CN; do
    if image "/usr/share/locale/$lang/LC_MESSAGES/kubuntu-notification-helper.mo" |
        LC_ALL=C grep -aq 'K-Zhento'; then
        branded "welcome center catalogue branded: $lang"
    else
        stock "welcome center catalogue not branded: $lang"
    fi
done

# The Welcome Center's first page is QML with the vendor text written into it;
# the notification catalogue above does not cover it.
welcome_page=usr/share/plasma/plasma-welcome/extra-pages/01-Kubuntu.qml
if image "/$welcome_page" 2>/dev/null | grep -q 'Welcome to K-Zhento'; then
    branded "welcome center page is K-Zhento"
else
    stock "welcome center page is not K-Zhento (or plasma-welcome is absent)"
fi

# plasma-welcome loads every regular file in extra-pages as a page, with no name
# filter and no extension check (App::distroPages() lists QDir::Files; Qt parses
# a file by its content). A rebuild that leaves the stock backup or the wordmark
# beside the page therefore ships a tour with the stock Kubuntu page one click
# after ours, or an error page. Only 01-Kubuntu.qml may be there; anything else
# this repository installs belongs in kzhento/.
welcome_dir=usr/share/plasma/plasma-welcome/extra-pages
welcome_entries=$(enumerate_welcome_pages "$SFS" "$welcome_dir")
welcome_count=$(printf '%s\n' "$welcome_entries" | grep -c . || true)
if [ "$welcome_count" -eq 1 ]; then
    branded "welcome center has exactly one page in extra-pages"
else
    stock "welcome center has $welcome_count entries in extra-pages where plasma-welcome loads a page: $(printf '%s' "$welcome_entries" | tr '\n' ' ')"
fi

# It draws a wordmark, so the page is only right if the PNG is in the image.
if present usr/share/plasma/plasma-welcome/extra-pages/kzhento/kzhento-logo.png; then
    branded "welcome center wordmark installed under extra-pages/kzhento/"
else
    stock "welcome center wordmark missing from extra-pages/kzhento/"
fi

about=$(image /etc/xdg/kcm-about-distrorc || true)
if printf '%s\n' "$about" | grep -qx 'Name=K-Zhento'; then
    branded "about page name is K-Zhento"
else
    stock "about page name is not K-Zhento"
fi
if printf '%s\n' "$about" | grep -qx 'LogoPath=start-here-kde'; then
    branded "about page logo is start-here-kde"
else
    stock "about page logo is not start-here-kde"
fi

# The name in the rc file only helps if the icon exists in the image: the page
# draws it through QIcon::fromTheme, so a missing icon means a missing logo (or,
# worse, the KDE one, if the theme still ships its own start-here-kde).
if present usr/share/icons/hicolor/128x128/places/start-here-kde.png; then
    branded "about page icon installed: hicolor 128x128/start-here-kde.png"
else
    stock "about page icon missing: no hicolor 128x128/places/start-here-kde.png"
fi
# Breeze's stock artwork for that name is an SVG. A bitmap next to it is
# ambiguous: whichever the loader prefers wins, so the SVG has to be gone.
if present usr/share/icons/breeze/places/64/start-here-kde.svg; then
    stock "breeze still ships the stock start-here-kde.svg next to the Kzhento PNG"
elif present usr/share/icons/breeze/places/64/start-here-kde.png; then
    branded "breeze start-here-kde is the Kzhento PNG (stock SVG removed)"
else
    stock "breeze has no start-here-kde at all"
fi

# The taskbar launcher (kickoff) is a separate icon name, start-here-kubuntu:
# the Kubuntu default panel writes it, so the round Kubuntu emblem kept showing
# there even after the About page was branded. Its stock artwork lives at
# 16 px in Breeze; the kickoff button draws that size, so the 16 px PNG is what
# resolves. The stock SVG is kept only as .zhento-orig, and the linked copies in
# hicolor/scalable/places are gone (hicolor/scalable is not in the declared
# directories, so a surviving link would keep the name resolvable to the old
# SVG or dangle).
if present usr/share/icons/breeze/places/16/start-here-kubuntu.png; then
    branded "taskbar icon installed: breeze 16/start-here-kubuntu.png"
else
    stock "taskbar icon missing: no breeze/places/16/start-here-kubuntu.png"
fi
if present usr/share/icons/breeze/places/16/start-here-kubuntu.svg ||
    present usr/share/icons/breeze/places/16/start-here-kubuntu.svgz; then
    stock "breeze/places/16 still ships the stock start-here-kubuntu SVG"
elif present usr/share/icons/breeze/places/16/start-here-kubuntu.svg.zhento-orig; then
    branded "stock start-here-kubuntu.svg kept only as .zhento-orig"
else
    stock "breeze/places/16 has no start-here-kubuntu at all"
fi
if present usr/share/icons/hicolor/scalable/places/start-here-kubuntu.svg ||
    present usr/share/icons/hicolor/scalable/places/start-here-kubuntu.svgz; then
    stock "hicolor/scalable/places still links the stock start-here-kubuntu artwork"
else
    branded "hicolor/scalable/places carries no start-here-kubuntu link"
fi

# The profile picture. accountsservice's user template copies ${HOME}/.face, so
# /etc/skel/.face is the avatar of every account created after the image is
# built, and the stock copy is the KuBuntu gear. The greeter draws the theme's
# own faces/.face.icon for its blank username row, and the "Change avatar"
# picker lists every PNG under plasma/avatars - including the stock Kubuntu one,
# which this image removes and keeps out with a dpkg path filter.
# Presence alone says nothing: a stock Kubuntu has /etc/skel/.face too, and it
# is the same gear drawing as the gallery's kubuntu-bug.png (re-encoded, so
# comparing the two files byte for byte would never match). What is checked
# instead is that the inherited picture is the *same file* as the gallery entry
# this step installs: both are written from one rendered PNG, so a build that
# changed one and not the other - or left /etc/skel alone - is visible here.
if ! present etc/skel/.face; then
    stock "new accounts inherit no /etc/skel/.face"
elif ! present usr/share/plasma/avatars/kzhento.png; then
    stock "the inherited profile picture was not installed: no kzhento.png to compare it with"
elif [ "$(image etc/skel/.face | sha256sum)" = "$(image usr/share/plasma/avatars/kzhento.png | sha256sum)" ]; then
    branded "new accounts inherit the Kzhento profile picture"
else
    stock "the inherited profile picture is not the installed Kzhento mark"
fi
if present usr/share/plasma/avatars/kzhento.png; then
    branded "avatar gallery carries kzhento.png"
else
    stock "avatar gallery has no kzhento.png entry"
fi
if present usr/share/plasma/avatars/kubuntu-bug.png; then
    stock "the stock Kubuntu avatar is still in the gallery"
else
    branded "stock Kubuntu avatar removed from the gallery"
fi
if image etc/dpkg/dpkg.cfg.d/zhento-avatar 2>/dev/null |
    grep -qx 'path-exclude=/usr/share/plasma/avatars/kubuntu-bug.png'; then
    branded "dpkg path filter keeps the stock avatar out on later unpacks"
else
    stock "no dpkg path filter for the stock Kubuntu avatar"
fi

osrel=$(image /etc/os-release || true)
logo=$(printf '%s\n' "$osrel" | sed -n 's/^LOGO=//p')
if [ "$logo" = "start-here-kde" ]; then
    branded "/etc/os-release LOGO=start-here-kde"
else
    stock "/etc/os-release LOGO=${logo:-<unset>}"
fi

root_shell=$(image /etc/passwd 2>/dev/null | awk -F: '$3 == 0 { print $7 }' || true)
if [ "$root_shell" = "/bin/zsh" ]; then
    branded "root login shell is /bin/zsh"
else
    stock "root login shell is ${root_shell:-<unknown>}"
fi

if image /etc/default/useradd | grep -qx 'SHELL=/bin/zsh'; then
    branded "/etc/default/useradd gives new accounts /bin/zsh"
else
    stock "/etc/default/useradd does not default to /bin/zsh"
fi

# The stock image ships "localhost.localdomain" as its hostname and an empty
# /etc/hosts, so both are reported: a hosts file with no 127.0.1.1 entry is a
# live system whose sudo cannot resolve its own name.
image_hostname=$(image /etc/hostname 2>/dev/null | sed -n '1p' | tr -d '\r' || true)
if [ "$image_hostname" = "kzhento" ]; then
    branded "/etc/hostname is kzhento"
else
    stock "/etc/hostname is ${image_hostname:-<empty>} (expected kzhento)"
fi

if image /etc/hosts 2>/dev/null | grep -qx '127.0.1.1 kzhento'; then
    branded "/etc/hosts maps 127.0.1.1 to kzhento"
else
    stock "/etc/hosts has no '127.0.1.1 kzhento' entry"
fi

# ---------------------------------------------------------------------------
# Wallpaper: the stock Kubuntu kpackages are out, the default is an installed
# one, and the dpkg path filter keeps them out on later unpacks.
# ---------------------------------------------------------------------------
printf '== wallpapers\n'

# unsquashfs -cat fails on a directory, so this asks whether the kpackage is
# still unpacked rather than whether the path is listed.
if present usr/share/wallpapers/Kubuntu/metadata.json; then
    stock "the stock Kubuntu wallpaper is still installed"
elif present usr/share/wallpapers/KubuntuBlack/metadata.json; then
    stock "the stock Kubuntu Black wallpaper is still installed"
elif present usr/share/wallpapers/KubuntuLight/metadata.json; then
    stock "the stock Kubuntu Light wallpaper is still installed"
else
    branded "the stock Kubuntu wallpapers are removed"
fi

filter=$(image /etc/dpkg/dpkg.cfg.d/zhento-wallpapers || true)
if printf '%s\n' "$filter" | grep -qx 'path-exclude=/usr/share/wallpapers/Kubuntu/\*'; then
    branded "dpkg skips the removed wallpaper directories on unpack"
else
    stock "no dpkg path filter for the removed wallpapers: an upgrade puts them back"
fi

# The default has to name a kpackage that is installed. Comparing the name
# against the stock three is not enough: a default that points at nothing is
# also a black desktop.
lf=$(image /usr/share/plasma/look-and-feel/org.kubuntu.desktop/contents/defaults || true)
default_name=$(printf '%s\n' "$lf" | sed -n 's/^Image=//p')
case "$default_name" in
"")
    stock "the Kubuntu look-and-feel defaults has no wallpaper name"
    ;;
Kubuntu | KubuntuBlack | KubuntuLight)
    stock "the default wallpaper is the removed stock one: $default_name"
    ;;
*)
    if present "usr/share/wallpapers/$default_name/metadata.json"; then
        branded "the default wallpaper is an installed kpackage ($default_name)"
    else
        stock "the default wallpaper is not installed: /usr/share/wallpapers/$default_name"
    fi
    ;;
esac

lock=$(image /usr/share/kubuntu-default-settings/kf5-settings/kscreenlockerrc || true)
lock_name=$(printf '%s\n' "$lock" | sed -n 's#^Image=file:///usr/share/wallpapers/##p')
lock_name=${lock_name%%/*}
case "$lock_name" in
"") note "no lock screen wallpaper configured" ;;
Kubuntu | KubuntuBlack | KubuntuLight)
    stock "the lock screen still draws the removed stock wallpaper"
    ;;
*) branded "the lock screen does not name a removed wallpaper" ;;
esac

# ---------------------------------------------------------------------------
# Login screen (SDDM): upstream Breeze theme selected, background image points
# at an installed wallpaper inside the image, and the stock Kubuntu SDDM themes
# are removed and excluded from dpkg unpacks.
# ---------------------------------------------------------------------------
printf '== login screen (SDDM)\n'

sddm_conf=$(image /etc/sddm.conf.d/kde_settings.conf || true)
if printf '%s\n' "$sddm_conf" | grep -qx 'Current=breeze'; then
    branded "SDDM selects the breeze theme"
else
    stock "SDDM does not select Current=breeze in /etc/sddm.conf.d/kde_settings.conf"
fi

sddm_user=$(image /usr/share/sddm/themes/breeze/theme.conf.user || true)
sddm_bg=$(printf '%s\n' "$sddm_user" | sed -n 's/^background=//p' | tail -n 1)
if ! printf '%s\n' "$sddm_user" | grep -qx 'type=image'; then
    stock "breeze/theme.conf.user does not set type=image"
elif [ -z "$sddm_bg" ]; then
    stock "breeze/theme.conf.user has no background= entry"
else
    case "$sddm_bg" in
    /usr/share/wallpapers/Kubuntu/* | /usr/share/wallpapers/KubuntuBlack/* | /usr/share/wallpapers/KubuntuLight/*)
        stock "SDDM background still points at a removed Kubuntu wallpaper: $sddm_bg"
        ;;
    /*)
        if present "$sddm_bg"; then
            branded "SDDM background resolves inside the image ($sddm_bg)"
        else
            stock "SDDM background image is missing from the image: $sddm_bg"
        fi
        ;;
    *)
        stock "SDDM background is not an absolute path: $sddm_bg"
        ;;
    esac
fi

if present usr/share/sddm/themes/kubuntu/theme.conf ||
    present usr/share/sddm/themes/kubuntu/metadata.desktop ||
    present usr/share/sddm/themes/kubuntu-light/theme.conf ||
    present usr/share/sddm/themes/kubuntu-light/metadata.desktop; then
    stock "the stock Kubuntu SDDM themes are still installed"
else
    branded "the stock Kubuntu SDDM themes are removed"
fi

sddm_filter=$(image /etc/dpkg/dpkg.cfg.d/zhento-sddm || true)
if printf '%s\n' "$sddm_filter" | grep -qx 'path-exclude=/usr/share/sddm/themes/kubuntu/\*' &&
    printf '%s\n' "$sddm_filter" | grep -qx 'path-exclude=/usr/share/sddm/themes/kubuntu-light/\*'; then
    branded "dpkg path filter keeps the removed SDDM themes out on later unpacks"
else
    stock "no dpkg path filter for the removed SDDM themes"
fi

# ---------------------------------------------------------------------------
# Desktop shortcuts: a stock Kubuntu draws two web links on a fresh desktop,
# from symlinks in /etc/skel/Desktop. Every account created after the build
# copies that directory, so a survivor is an icon on the desktop of the live
# session and of the installed system - and because the links point at their
# application-menu entries, "removed" has to mean the launchers, the menu
# entries, and the tool that recreates the symlinks (which fails its own
# precondition once they are gone).
# ---------------------------------------------------------------------------
printf '== desktop shortcuts\n'

# The skel entries are symlinks with absolute targets, and "unsquashfs -cat"
# fails to resolve those, so presence is read from the listing instead: `entry`
# prints the mode and the name, whatever the entry is.
links=0
entries=0
for n in org.kfocus.web.howtos.desktop org.kubuntu.web.home.desktop; do
    if [ -n "$(entry "etc/skel/Desktop/$n")" ]; then links=$((links + 1)); fi
    if present "usr/share/applications/$n"; then entries=$((entries + 1)); fi
done
if [ "$links" -eq 0 ] && [ "$entries" -eq 0 ]; then
    branded "the stock Kubuntu desktop shortcuts are removed"
else
    stock "the stock Kubuntu desktop shortcuts are still installed ($links desktop link(s), $entries menu entry/entries)"
fi
if present usr/bin/kubuntu-restore-desktop-links ||
    present usr/share/applications/org.kubuntu.restore-desktop-links.desktop; then
    stock "the restore-desktop-links tool is still installed; it fails once the shortcuts are gone"
else
    branded "the restore-desktop-links tool and its menu entry are removed"
fi
if image etc/dpkg/dpkg.cfg.d/zhento-desktop-links 2>/dev/null |
    grep -qx 'path-exclude=/etc/skel/Desktop/org.kubuntu.web.home.desktop'; then
    branded "dpkg path filter keeps the removed shortcuts out on later unpacks"
else
    stock "no dpkg path filter for the removed desktop shortcuts: an upgrade puts them back"
fi
# The entries beside the removed ones have to survive: a step that took a whole
# directory would leave an application menu with one entry in it.
if present usr/share/applications/org.kubuntu.driver-manager.desktop; then
    branded "the application menu keeps the entries beside the removed ones"
else
    stock "the desktop-shortcut step emptied /usr/share/applications"
fi

# ---------------------------------------------------------------------------
printf '\n'
if [ "$fail" -eq 0 ]; then
    printf 'All branded surfaces are in place.\n'
    exit 0
fi
printf '%d branded surface(s) still carry stock artwork:\n' "$fail"
printf 'the ISO was cut from a checkout that predates those branding steps;\n'
printf 'rebuild with build.sh to pick them up.\n'
exit 1
