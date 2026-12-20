#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Tests for tests/release-iso-probe.sh.
#
# The probe is the only thing that reports what a shipped ISO shows, so its two
# answers matter equally: a branded image must come out clean, and a stock one
# must be reported surface by surface. Both are checked against a fixture built
# here, because the real image is 5G and cannot live in CI. The fixture also
# pins the two things the probe gets wrong most easily: reading an entry's mode
# from a listing that starts with directories (which made a regular file look
# like a symlink), and expecting the Kzhento theme in the image when it is the
# initramfs that actually draws the boot screen.
#
# Usage: bash tests/release-iso-probe.test.sh

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
HOSTNAME_PAYLOAD="$REPO_DIR/edit-hostname/hostname"
PAYLOAD_NAME=$(sed -n '1p' "$HOSTNAME_PAYLOAD" | tr -d '\r\n')
PROBE="$REPO_DIR/tests/release-iso-probe.sh"

for c in mksquashfs cpio gzip unsquashfs awk sed grep; do
    command -v "$c" >/dev/null 2>&1 || {
        printf 'skip - missing command: %s\n' "$c" >&2
        exit 0
    }
done
[ -f "$PROBE" ] || {
    printf 'XX  missing probe: %s\n' "$PROBE" >&2
    exit 1
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

fail() {
    printf 'not ok - %s\n' "$*" >&2
    exit 1
}
ok() { printf 'ok - %s\n' "$*"; }

# make_image <dir> <stock|branded>: a root tree holding every surface the probe
# looks at. The stock variant keeps the upstream artwork, the branded one has
# each step's output.
make_image() {
    local root=$1 kind=$2
    rm -rf "$root"
    mkdir -p "$root"/usr/share/plymouth/themes/{spinner,minimal} \
        "$root"/usr/share/pixmaps \
        "$root"/usr/share/locale/en/LC_MESSAGES \
        "$root"/usr/share/locale/zh_CN/LC_MESSAGES \
        "$root"/etc/alternatives "$root"/etc/xdg "$root"/etc/default "$root"/etc
    # A PNG header is enough: the probe asks which file is there, not what it
    # draws.
    printf '\211PNG\r\n\032\n' >"$root/usr/share/plymouth/themes/spinner/throbber-0001.png"
    printf '\211PNG\r\n\032\n' >"$root/usr/share/pixmaps/ubuntu-logo-text-dark.png"
    printf 'root:x:0:0:root:/root:%s\n' "$([ "$kind" = branded ] && echo /bin/zsh || echo /bin/bash)" \
        >"$root/etc/passwd"
    printf 'SHELL=%s\n' "$([ "$kind" = branded ] && echo /bin/zsh || echo /bin/sh)" \
        >"$root/etc/default/useradd"
    # The stock image names "localhost.localdomain" and ships an empty
    # /etc/hosts; the branded one has both steps' output. The name is read from
    # the repository payload rather than hard-coded, so renaming the host does
    # not silently desynchronise the fixture from the probe's expectation.
    if [ "$kind" = branded ]; then
        cp "$HOSTNAME_PAYLOAD" "$root/etc/hostname"
        cp "$REPO_DIR/edit-hosts/hosts" "$root/etc/hosts"
    else
        printf 'localhost.localdomain\n' >"$root/etc/hostname"
        : >"$root/etc/hosts"
    fi

    if [ "$kind" = branded ]; then
        mkdir -p "$root/usr/share/plymouth/themes/minimal"
        printf '[Plymouth Theme]\nName=Kzhento\n' \
            >"$root/usr/share/plymouth/themes/minimal/minimal.plymouth"
        # The stock watermark is a symlink; the probe has to see a regular file
        # here even though the listing also prints the leading directories.
        printf '\211PNG\r\n\032\n' >"$root/usr/share/plymouth/themes/spinner/watermark.png"
        printf '\211PNG\r\n\032\n' >"$root/usr/share/pixmaps/ubuntu-logo-text-dark.png.zhento-orig"
        mkdir -p "$root/usr/share/backgrounds/kzhento"
        printf '\211PNG\r\n\032\n' >"$root/usr/share/backgrounds/kzhento/kzhento.png"
        for lang in en zh_CN; do
            printf 'K-Zhento' >"$root/usr/share/locale/$lang/LC_MESSAGES/kubuntu-notification-helper.mo"
        done
        # The page is the only loadable entry in extra-pages; the stock backup
        # and the wordmark sit in kzhento/, a subdirectory, because
        # plasma-welcome loads every file in extra-pages as a page.
        mkdir -p "$root/usr/share/plasma/plasma-welcome/extra-pages/kzhento"
        printf 'GenericPage {\n    heading: i18nc("@info:window", "Welcome to K-Zhento | Friendly Computing")\n}\n' \
            >"$root/usr/share/plasma/plasma-welcome/extra-pages/01-Kubuntu.qml"
        printf 'GenericPage {\n    heading: i18nc("@info:window", "Welcome to Kubuntu | Friendly Computing")\n}\n' \
            >"$root/usr/share/plasma/plasma-welcome/extra-pages/kzhento/01-Kubuntu.qml.zhento-orig"
        printf '\211PNG\r\n\032\n' \
            >"$root/usr/share/plasma/plasma-welcome/extra-pages/kzhento/kzhento-logo.png"
        printf '[General]\nName=K-Zhento\nLogoPath=start-here-kde\n' >"$root/etc/xdg/kcm-about-distrorc"
        printf 'PRETTY_NAME="KzhenTo 0.1.0"\nLOGO=start-here-kde\n' >"$root/etc/os-release"
        mkdir -p "$root/usr/share/icons/hicolor/128x128/places" \
            "$root/usr/share/icons/breeze/places/64"
        printf '\211PNG\r\n\032\n' >"$root/usr/share/icons/hicolor/128x128/places/start-here-kde.png"
        printf '\211PNG\r\n\032\n' >"$root/usr/share/icons/breeze/places/64/start-here-kde.png"
        printf '<svg/>' >"$root/usr/share/icons/breeze/places/64/start-here-kde.svg.zhento-orig"
        # The taskbar launcher name: its 16 px PNG is installed in Breeze, the
        # stock SVG survives only as .zhento-orig, and the linked flexible-size
        # copies are gone (hicolor/scalable is not a declared size directory, so
        # a surviving link would keep the name resolvable to the old SVG).
        mkdir -p "$root/usr/share/icons/breeze/places/16" "$root/usr/share/icons/hicolor/scalable/places"
        printf '\211PNG\r\n\032\n' >"$root/usr/share/icons/breeze/places/16/start-here-kubuntu.png"
        printf '<svg/>' >"$root/usr/share/icons/breeze/places/16/start-here-kubuntu.svg.zhento-orig"
        ln -s ../usr/share/plymouth/themes/minimal/minimal.plymouth \
            "$root/etc/alternatives/default.plymouth"
        # Wallpaper: the stock kpackages are gone, an installed one is the
        # default, and the dpkg filter keeps the stock ones out of later unpacks.
        mkdir -p "$root/usr/share/wallpapers/Patak" \
            "$root/usr/share/plasma/look-and-feel/org.kubuntu.desktop/contents" \
            "$root/usr/share/kubuntu-default-settings/kf5-settings" "$root/etc/dpkg/dpkg.cfg.d"
        printf '{}' >"$root/usr/share/wallpapers/Patak/metadata.json"
        printf 'path-exclude=/usr/share/wallpapers/Kubuntu/*\npath-exclude=/usr/share/wallpapers/KubuntuBlack/*\npath-exclude=/usr/share/wallpapers/KubuntuLight/*\n' \
            >"$root/etc/dpkg/dpkg.cfg.d/zhento-wallpapers"
        printf '[Wallpaper]\nImage=Patak\n' \
            >"$root/usr/share/plasma/look-and-feel/org.kubuntu.desktop/contents/defaults"
        printf '[Greeter][Wallpaper][org.kde.image][General]\nDynamicMode=0\nImage=file:///usr/share/wallpapers/Patak\nPreviewImage=file:///usr/share/wallpapers/Patak\n' \
            >"$root/usr/share/kubuntu-default-settings/kf5-settings/kscreenlockerrc"
        # Profile picture: the mark replaces the inherited /etc/skel/.face,
        # the gallery gains the new entry, the stock Kubuntu avatar is gone and
        # a path filter keeps it out of later unpacks.
        mkdir -p "$root/etc/skel" "$root/usr/share/plasma/avatars"
        printf '\211PNG\r\n\032\n' >"$root/etc/skel/.face"
        printf '\211PNG\r\n\032\n' >"$root/usr/share/plasma/avatars/kzhento.png"
        printf 'path-exclude=/usr/share/plasma/avatars/kubuntu-bug.png\n' \
            >"$root/etc/dpkg/dpkg.cfg.d/zhento-avatar"
        # Login screen (SDDM): breeze is selected with Path's wallpaper image,
        # and the stock Kubuntu themes are gone and excluded by dpkg.
        mkdir -p "$root/etc/sddm.conf.d" \
            "$root/usr/share/sddm/themes/breeze" \
            "$root/usr/share/wallpapers/Path/contents/images"
        printf '[Theme]\nCurrent=breeze\n' >"$root/etc/sddm.conf.d/kde_settings.conf"
        printf '\377\330\377\340' >"$root/usr/share/wallpapers/Path/contents/images/5120x2880.jpg"
        printf '[General]\ntype=image\nbackground=/usr/share/wallpapers/Path/contents/images/5120x2880.jpg\n' \
            >"$root/usr/share/sddm/themes/breeze/theme.conf.user"
        printf 'path-exclude=/usr/share/sddm/themes/kubuntu/*\npath-exclude=/usr/share/sddm/themes/kubuntu-light/*\n' \
            >"$root/etc/dpkg/dpkg.cfg.d/zhento-sddm"
        # Desktop shortcuts: the two skel symlinks, their menu entries and the
        # tool that recreates them are gone, the entries beside them stay, and a
        # path filter keeps the removed files out of later unpacks.
        mkdir -p "$root/etc/skel/Desktop" "$root/usr/share/applications" "$root/usr/bin"
        printf '[Desktop Entry]\nName=Driver Manager\n' \
            >"$root/usr/share/applications/org.kubuntu.driver-manager.desktop"
        for p in /etc/skel/Desktop/org.kfocus.web.howtos.desktop \
            /etc/skel/Desktop/org.kubuntu.web.home.desktop \
            /usr/share/applications/org.kfocus.web.howtos.desktop \
            /usr/share/applications/org.kubuntu.web.home.desktop \
            /usr/share/applications/org.kubuntu.restore-desktop-links.desktop \
            /usr/bin/kubuntu-restore-desktop-links; do
            printf 'path-exclude=%s\n' "$p" \
                >>"$root/etc/dpkg/dpkg.cfg.d/zhento-desktop-links"
        done
    else
        ln -s ../../../pixmaps/ubuntu-logo-text-dark.png \
            "$root/usr/share/plymouth/themes/spinner/watermark.png"
        for lang in en zh_CN; do
            printf 'Kubuntu' >"$root/usr/share/locale/$lang/LC_MESSAGES/kubuntu-notification-helper.mo"
        done
        mkdir -p "$root/usr/share/plasma/plasma-welcome/extra-pages"
        printf 'GenericPage {\n    heading: i18nc("@info:window", "Welcome to Kubuntu | Friendly Computing")\n}\n' \
            >"$root/usr/share/plasma/plasma-welcome/extra-pages/01-Kubuntu.qml"
        printf '[General]\nName=Kubuntu\nLogoPath=/usr/share/plasma/avatars/kubuntu-bug.png\n' \
            >"$root/etc/xdg/kcm-about-distrorc"
        # A stock image ships the Kubuntu gear as the profile picture: it is
        # both what /etc/skel/.face is a copy of and an entry in the picker.
        mkdir -p "$root/etc/skel" "$root/usr/share/plasma/avatars"
        printf '\211PNG\r\n\032\n' >"$root/etc/skel/.face"
        printf '\211PNG\r\n\032\n' >"$root/usr/share/plasma/avatars/kubuntu-bug.png"
        # A stock image draws the two Kubuntu web links on every new desktop
        # (absolute symlinks into /usr/share/applications), and ships the tool
        # that recreates them.
        mkdir -p "$root/etc/skel/Desktop" "$root/usr/share/applications" "$root/usr/bin"
        for n in org.kfocus.web.howtos.desktop org.kubuntu.web.home.desktop; do
            printf '[Desktop Entry]\nName=Kubuntu link\n' \
                >"$root/usr/share/applications/$n"
            ln -s "/usr/share/applications/$n" "$root/etc/skel/Desktop/$n"
        done
        printf '#!/bin/bash\nexit 1\n' >"$root/usr/bin/kubuntu-restore-desktop-links"
        printf '[Desktop Entry]\nName=Restore desktop links\n' \
            >"$root/usr/share/applications/org.kubuntu.restore-desktop-links.desktop"
        printf '[Desktop Entry]\nName=Driver Manager\n' \
            >"$root/usr/share/applications/org.kubuntu.driver-manager.desktop"
        printf 'PRETTY_NAME="Kubuntu 26.04.1 LTS"\nLOGO=ubuntu-logo\n' >"$root/etc/os-release"
        # The stock image names the icon but does not install it: the KDE
        # artwork lives in the theme as an SVG.
        mkdir -p "$root/usr/share/icons/breeze/places/64"
        printf '<svg/>' >"$root/usr/share/icons/breeze/places/64/start-here-kde.svg"
        # The stock taskbar artwork: an SVG (and its gzip copy) at 16 px in
        # Breeze, plus the flexible-size linked copies the image's build step
        # removes.
        mkdir -p "$root/usr/share/icons/breeze/places/16" "$root/usr/share/icons/hicolor/scalable/places"
        printf '<svg/>' >"$root/usr/share/icons/breeze/places/16/start-here-kubuntu.svg"
        printf '<svg/>' >"$root/usr/share/icons/breeze/places/16/start-here-kubuntu.svgz"
        ln -s ../../../breeze/places/16/start-here-kubuntu.svg \
            "$root/usr/share/icons/hicolor/scalable/places/start-here-kubuntu.svg"
        ln -s ../../../breeze/places/16/start-here-kubuntu.svgz \
            "$root/usr/share/icons/hicolor/scalable/places/start-here-kubuntu.svgz"
        ln -s /usr/share/plymouth/themes/kubuntu-logo/kubuntu-logo.plymouth \
            "$root/etc/alternatives/default.plymouth"
        # A stock image still carries the Kubuntu wallpapers and draws them.
        for w in Kubuntu KubuntuBlack KubuntuLight; do
            mkdir -p "$root/usr/share/wallpapers/$w"
            printf '{}' >"$root/usr/share/wallpapers/$w/metadata.json"
        done
        mkdir -p "$root/usr/share/plasma/look-and-feel/org.kubuntu.desktop/contents" \
            "$root/usr/share/kubuntu-default-settings/kf5-settings"
        printf '[Wallpaper]\nImage=Kubuntu\n' \
            >"$root/usr/share/plasma/look-and-feel/org.kubuntu.desktop/contents/defaults"
        printf '[Greeter][Wallpaper][org.kde.image][General]\nDynamicMode=1\nImage=file:///usr/share/wallpapers/Kubuntu/#day-night\n' \
            >"$root/usr/share/kubuntu-default-settings/kf5-settings/kscreenlockerrc"
        # A stock image ships the Kubuntu SDDM themes and has no Breeze override.
        for t in kubuntu kubuntu-light; do
            mkdir -p "$root/usr/share/sddm/themes/$t"
            printf '[General]\ntype=image\nbackground=background.png\n' \
                >"$root/usr/share/sddm/themes/$t/theme.conf"
        done
    fi
}

# make_initrd <dir> <stock|branded>: only the plymouth theme is relevant, and
# it is what proves the boot screen was rebuilt rather than just installed.
make_initrd() {
    local out=$1 kind=$2 stage="$TMP/stage-initrd-$3"
    rm -rf "$stage"
    mkdir -p "$stage/usr/share/plymouth/themes/kubuntu-logo"
    printf '[Plymouth Theme]\nName=Kubuntu Logo\n' \
        >"$stage/usr/share/plymouth/themes/kubuntu-logo/kubuntu-logo.plymouth"
    if [ "$kind" = branded ]; then
        mkdir -p "$stage/usr/share/plymouth/themes/minimal"
        printf '[Plymouth Theme]\nName=Kzhento\n' \
            >"$stage/usr/share/plymouth/themes/minimal/minimal.plymouth"
    fi
    (cd "$stage" && find . | cpio -o -H newc --quiet | gzip -9) >"$out"
}

# package <dir>: a fixture directory the probe accepts, holding the layer and
# the initramfs next to each other.
package() {
    local dir=$1 kind=$2
    rm -rf "$dir"
    mkdir -p "$dir"
    make_image "$TMP/root-$kind" "$kind"
    mksquashfs "$TMP/root-$kind" "$dir/filesystem.squashfs" \
        -noappend -no-progress -quiet -comp gzip >/dev/null
    make_initrd "$dir/initrd" "$kind" "$kind"
}

# --- branded image: nothing to report ------------------------------------
package "$TMP/branded" branded
if out=$(bash "$PROBE" "$TMP/branded" 2>&1); then
    ok "a branded image passes"
else
    printf '%s\n' "$out" >&2
    fail "a branded image was reported as stock"
fi
case "$out" in
*"spinner/watermark.png is a regular file"*) ok "a regular-file watermark is not mistaken for a symlink" ;;
*) printf '%s\n' "$out" >&2 && fail "the watermark check did not read the regular file" ;;
esac

# --- stock image: every surface reported, non-zero exit ------------------
package "$TMP/stock" stock
status=0
out=$(bash "$PROBE" "$TMP/stock" 2>&1) || status=$?
[ "$status" -ne 0 ] || {
    printf '%s\n' "$out" >&2
    fail "a stock image exited 0"
}
ok "a stock image exits non-zero"

for expected in \
    "initramfs has no Kzhento theme" \
    "image has no /usr/share/plymouth/themes/minimal" \
    "default.plymouth -> /usr/share/plymouth/themes/kubuntu-logo/kubuntu-logo.plymouth" \
    "spinner/watermark.png is still the dpkg symlink" \
    "wordmark not replaced" \
    "/usr/share/backgrounds/kzhento is missing" \
    "welcome center catalogue not branded: en" \
    "welcome center catalogue not branded: zh_CN" \
    "welcome center page is not K-Zhento" \
    "welcome center wordmark missing from extra-pages/kzhento/" \
    "about page name is not K-Zhento" \
    "about page icon missing: no hicolor 128x128/places/start-here-kde.png" \
    "breeze still ships the stock start-here-kde.svg next to the Kzhento PNG" \
    "taskbar icon missing: no breeze/places/16/start-here-kubuntu.png" \
    "breeze/places/16 still ships the stock start-here-kubuntu SVG" \
    "hicolor/scalable/places still links the stock start-here-kubuntu artwork" \
    "/etc/os-release LOGO=ubuntu-logo" \
    "root login shell is /bin/bash" \
    "/etc/default/useradd does not default to /bin/zsh" \
    "/etc/hostname is localhost.localdomain (expected $PAYLOAD_NAME)" \
    "/etc/hosts has no '127.0.1.1 $PAYLOAD_NAME' entry" \
    "the stock Kubuntu wallpaper is still installed" \
    "no dpkg path filter for the removed wallpapers" \
    "the default wallpaper is the removed stock one: Kubuntu" \
    "the inherited profile picture was not installed: no kzhento.png to compare it with" \
    "avatar gallery has no kzhento.png entry" \
    "the stock Kubuntu avatar is still in the gallery" \
    "no dpkg path filter for the stock Kubuntu avatar" \
    "the stock Kubuntu desktop shortcuts are still installed" \
    "the restore-desktop-links tool is still installed" \
    "no dpkg path filter for the removed desktop shortcuts" \
    "SDDM does not select Current=breeze" \
    "breeze/theme.conf.user does not set type=image" \
    "the stock Kubuntu SDDM themes are still installed" \
    "no dpkg path filter for the removed SDDM themes" \
    "the lock screen still draws the removed stock wallpaper"; do
    case "$out" in
    *"$expected"*) ;;
    *)
        printf '%s\n' "$out" >&2
        fail "the stock image did not report: $expected"
        ;;
    esac
done
ok "every stock surface is named in the report"

# --- a build that installed the gallery entry but not /etc/skel ---
# The two are written from one rendered PNG by the same step, so a build where
# only one of them changed is a half-applied step, not a customised image.
package "$TMP/skel-split" branded
mkdir -p "$TMP/root-face" "$TMP/skel-split-x"
# Re-pack with a source file that differs from the gallery entry.
rm -rf "$TMP/root-skel-split"
mkdir -p "$TMP/root-skel-split"
unsquashfs -q -d "$TMP/root-skel-split" "$TMP/skel-split/filesystem.squashfs" >/dev/null 2>&1 ||
    fail "cannot unpack the fixture layer"
printf '\211PNG\r\n\032\n\000\001\002\003' >"$TMP/root-skel-split/etc/skel/.face"
rm -f "$TMP/skel-split/filesystem.squashfs"
mksquashfs "$TMP/root-skel-split" "$TMP/skel-split/filesystem.squashfs" \
    -noappend -no-progress -quiet -comp gzip >/dev/null
status=0
out=$(bash "$PROBE" "$TMP/skel-split" 2>&1) || status=$?
[ "$status" -ne 0 ] || fail "an image whose /etc/skel was not updated exited 0"
case "$out" in
*"the inherited profile picture is not the installed Kzhento mark"*) ok "an /etc/skel that was not updated is reported" ;;
*)
    printf '%s\n' "$out" >&2
    fail "an /etc/skel that was not updated was not reported"
    ;;
esac

# --- initramfs is what decides the boot screen --------------------------
# A theme in the image without one in the initramfs still boots stock artwork,
# which is the exact state a half-finished build leaves behind.
package "$TMP/half" branded
make_initrd "$TMP/half/initrd" stock half
status=0
out=$(bash "$PROBE" "$TMP/half" 2>&1) || status=$?
[ "$status" -ne 0 ] || fail "an image whose initramfs was never rebuilt exited 0"
case "$out" in
*"initramfs has no Kzhento theme"*) ok "a theme that never reached the initramfs is reported" ;;
*)
    printf '%s\n' "$out" >&2
    fail "the initramfs check passed for stock artwork"
    ;;
esac

# --- extra-pages: a file beside the page is a page ----------------------
# This is the defect the fix exists for: the stock backup and the wordmark were
# written next to 01-Kubuntu.qml, where plasma-welcome loads them as two more
# entries in the tour. The page itself is still rebranded, so every other
# welcome-center check passes - only the count sees it.
package "$TMP/strays" branded
printf 'GenericPage {\n    heading: "Welcome to Kubuntu | Friendly Computing"\n}\n' \
    >"$TMP/root-branded/usr/share/plasma/plasma-welcome/extra-pages/01-Kubuntu.qml.zhento-orig"
printf '\211PNG\r\n\032\n' \
    >"$TMP/root-branded/usr/share/plasma/plasma-welcome/extra-pages/kzhento-logo.png"
rm -f "$TMP/strays/filesystem.squashfs"
mksquashfs "$TMP/root-branded" "$TMP/strays/filesystem.squashfs" \
    -noappend -no-progress -quiet -comp gzip >/dev/null
status=0
out=$(bash "$PROBE" "$TMP/strays" 2>&1) || status=$?
[ "$status" -ne 0 ] || {
    printf '%s\n' "$out" >&2
    fail "an image with strays beside the page exited 0"
}
case "$out" in
*"welcome center has 3 entries in extra-pages"*) ok "strays beside the page are reported as extra tour entries" ;;
*)
    printf '%s\n' "$out" >&2
    fail "the extra-pages check did not count the strays"
    ;;
esac

# --- usage --------------------------------------------------------------
status=0
bash "$PROBE" >/dev/null 2>&1 || status=$?
[ "$status" -eq 2 ] || fail "no argument did not exit 2"
status=0
bash "$PROBE" "$TMP/does-not-exist" >/dev/null 2>&1 || status=$?
[ "$status" -eq 2 ] || fail "a missing target did not exit 2"
ok "usage errors exit 2"

printf '\nAll release ISO probe checks passed\n'
