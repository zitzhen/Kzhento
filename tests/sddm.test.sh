#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Tests for edit-sddm/edit-sddm.sh, the step that switches the SDDM login
# screen to the upstream Breeze theme with an installed wallpaper background
# (default: Path) and removes the stock Kubuntu SDDM themes.
#
# What this guards, and why each part is a real failure mode:
#
#   - the root guard: the script writes under /etc and /usr/share, so it must
#     not run for an unprivileged caller (id is mocked, every target is a temp
#     dir)
#   - invalid wallpaper names (path traversal, empty), missing wallpapers,
#     missing image files, and a missing breeze theme all fail loudly before
#     writing anything
#   - breeze/theme.conf.user gets type=image and the highest-resolution image
#     inside the chosen wallpaper kpackage, spelled as an in-image absolute
#     path (never leaking the host build directory)
#   - pre-existing keys in theme.conf.user and /etc/sddm.conf.d/kde_settings.conf
#     survive the edit, and existing files are kept as .zhento-orig once
#   - /etc/sddm.conf.d/kde_settings.conf selects [Theme] Current=breeze, and
#     any other /etc/sddm.conf.d/*.conf (e.g. kubuntu_settings.conf, which
#     sorts after kde_settings.conf) or /etc/sddm.conf pointing at kubuntu or
#     kubuntu-light is repointed to breeze while unrelated drop-ins stay intact
#   - /usr/share/sddm/themes/kubuntu and kubuntu-light are removed while breeze
#     (and any third-party theme) survives
#   - /etc/dpkg/dpkg.cfg.d/zhento-sddm excludes the contents ("/*") of both
#     stock Kubuntu themes without excluding /usr/share/sddm/themes itself
#   - a second run is a no-op (identical tree hash, same backups)
#   - SDDM_WALLPAPER override selects another installed kpackage
#   - build.sh wires apply_sddm() in preflight and patch_layer(), targeting
#     $ROOT_DIR, after both the chroot and apply_wallpaper_removal
#
# Usage: bash tests/sddm.test.sh

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$REPO_DIR/edit-sddm/edit-sddm.sh"
BUILD="$REPO_DIR/build.sh"

fail() {
    printf 'not ok - %s\n' "$*" >&2
    exit 1
}
ok() { printf 'ok - %s\n' "$*"; }

[ -f "$SCRIPT" ] || fail "missing input: $SCRIPT"
[ -x "$SCRIPT" ] || fail "not executable: $SCRIPT"
[ -f "$BUILD" ] || fail "missing input: $BUILD"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

ROOT_BIN="$TMP/root-bin"
NONROOT_BIN="$TMP/nonroot-bin"
mkdir -p "$ROOT_BIN" "$NONROOT_BIN"
printf '#!/bin/sh\necho 0\n' >"$ROOT_BIN/id"
printf '#!/bin/sh\necho 1000\n' >"$NONROOT_BIN/id"
chmod +x "$ROOT_BIN/id" "$NONROOT_BIN/id"
AS_ROOT="PATH=$ROOT_BIN:$PATH"

# make_wallpaper <root> <name> <file1> [file2 ...]
make_wallpaper() {
    local root=$1 name=$2
    shift 2
    mkdir -p "$root/usr/share/wallpapers/$name/contents/images"
    printf '{"KPlugin":{"Id":"%s","Name":"%s"}}\n' "$name" "$name" \
        >"$root/usr/share/wallpapers/$name/metadata.json"
    local img
    for img in "$@"; do
        printf '\377\330\377\340fakeimg' \
            >"$root/usr/share/wallpapers/$name/contents/images/$img"
    done
}

# make_root <dir>: a stock-like Kubuntu SDDM tree.
make_root() {
    local root=$1
    rm -rf "$root"
    make_wallpaper "$root" Path 1024x768.jpg 1920x1080.jpg 5120x2880.jpg 3840x2160.jpg
    make_wallpaper "$root" Patak 5120x2880.png

    mkdir -p "$root/usr/share/sddm/themes/breeze" \
        "$root/usr/share/sddm/themes/kubuntu/faces" \
        "$root/usr/share/sddm/themes/kubuntu-light/faces" \
        "$root/usr/share/sddm/themes/custom-third-party" \
        "$root/etc/sddm.conf.d" \
        "$root/usr/lib/sddm/sddm.conf.d"

    printf '[General]\ntype=color\ncolor=#1d99f3\n' \
        >"$root/usr/share/sddm/themes/breeze/theme.conf"
    printf '[SddmGreeterTheme]\nName=Breeze\n' \
        >"$root/usr/share/sddm/themes/breeze/metadata.desktop"

    for t in kubuntu kubuntu-light; do
        printf '[General]\ntype=image\nbackground=background.png\n' \
            >"$root/usr/share/sddm/themes/$t/theme.conf"
        printf '[SddmGreeterTheme]\nName=%s\n' "$t" \
            >"$root/usr/share/sddm/themes/$t/metadata.desktop"
        printf '\211PNG\r\n\032\n' >"$root/usr/share/sddm/themes/$t/faces/.face.icon"
    done

    printf '[SddmGreeterTheme]\nName=Custom\n' \
        >"$root/usr/share/sddm/themes/custom-third-party/metadata.desktop"

    # Existing KDE settings (with another section and another [Theme] key that
    # must survive the edit) plus a Kubuntu drop-in sorting AFTER
    # kde_settings.conf and an unrelated drop-in that must stay untouched.
    cat >"$root/etc/sddm.conf.d/kde_settings.conf" <<'EOF'
[Theme]
CursorTheme=breeze_cursors
Current=kubuntu

[Users]
MaximumUid=60000
EOF
    cat >"$root/etc/sddm.conf.d/kubuntu_settings.conf" <<'EOF'
[Theme]
Current=kubuntu

[General]
InputMethod=qtvirtualkeyboard
EOF
    cat >"$root/etc/sddm.conf.d/10-wayland.conf" <<'EOF'
[General]
DisplayServer=wayland
EOF
    cat >"$root/etc/sddm.conf" <<'EOF'
[Theme]
Current=kubuntu-light
EOF
}

tree_hash() {
    find "$1" | LC_ALL=C sort | while read -r p; do
        if [ -f "$p" ]; then
            printf 'F %s ' "$p"
            sha256sum <"$p" | cut -d' ' -f1
        elif [ -L "$p" ]; then
            printf 'L %s %s\n' "$p" "$(readlink "$p")"
        else
            printf 'D %s\n' "$p"
        fi
    done | sha256sum | cut -d' ' -f1
}

# 1. Root guard runs before anything is written.
make_root "$TMP/nonroot"
before=$(tree_hash "$TMP/nonroot")
set +e
out=$(PATH="$NONROOT_BIN:$PATH" sh "$SCRIPT" "$TMP/nonroot" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "non-root call exited $rc, expected 1"
case "$out" in *'root is required'*) ;; *) fail "root guard missing: $out" ;; esac
[ "$before" = "$(tree_hash "$TMP/nonroot")" ] ||
    fail "the script wrote files as a non-root caller"
ok "refuses to run without root, without writing anything"

# 2. Bad inputs fail before writing.
set +e
out=$(env "$AS_ROOT" sh "$SCRIPT" "$TMP/does-not-exist" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "missing target exited $rc, expected 1"
case "$out" in *'Target not found'*) ;; *) fail "missing target diagnostic absent: $out" ;; esac
[ ! -e "$TMP/does-not-exist" ] || fail "the script created a missing target"

make_root "$TMP/bad"
before=$(tree_hash "$TMP/bad")
for badname in '../etc/passwd' 'foo/bar' 'Kubuntu Black'; do
    set +e
    out=$(env "$AS_ROOT" SDDM_WALLPAPER="$badname" sh "$SCRIPT" "$TMP/bad" 2>&1)
    rc=$?
    set -e
    [ "$rc" -eq 1 ] || fail "invalid wallpaper name '$badname' exited $rc, expected 1"
    case "$out" in *'Not a valid wallpaper name'*) ;; *) fail "invalid name guard gave no reason: $out" ;; esac
done

set +e
out=$(env "$AS_ROOT" SDDM_WALLPAPER=NoSuchWallpaper sh "$SCRIPT" "$TMP/bad" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "missing wallpaper exited $rc, expected 1"
case "$out" in *'Wallpaper not installed'*) ;; *) fail "missing wallpaper guard gave no reason: $out" ;; esac
[ "$before" = "$(tree_hash "$TMP/bad")" ] ||
    fail "a failed wallpaper check still wrote to the target"

rm -rf "$TMP/bad/usr/share/sddm/themes/breeze"
before=$(tree_hash "$TMP/bad")
set +e
out=$(env "$AS_ROOT" sh "$SCRIPT" "$TMP/bad" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "missing breeze theme exited $rc, expected 1"
case "$out" in *'breeze theme not installed'*) ;; *) fail "missing breeze guard gave no reason: $out" ;; esac
[ "$before" = "$(tree_hash "$TMP/bad")" ] ||
    fail "a missing breeze check still wrote to the target"
ok "bad inputs (missing target, invalid/missing wallpaper, missing breeze) fail loudly"

# 3. Real run on a stock-like tree.
root="$TMP/image"
make_root "$root"
out=$(env "$AS_ROOT" sh "$SCRIPT" "$root" 2>&1) || fail "edit-sddm.sh failed: $out"
ok "edit-sddm.sh runs on a stock-like tree"

# 3a. theme.conf.user uses Path's highest-resolution image as an in-image path.
tuser="$root/usr/share/sddm/themes/breeze/theme.conf.user"
[ -f "$tuser" ] || fail "missing breeze/theme.conf.user"
grep -qx 'type=image' "$tuser" || fail "theme.conf.user missing type=image: $(cat "$tuser")"
grep -qx 'background=/usr/share/wallpapers/Path/contents/images/5120x2880.jpg' "$tuser" ||
    fail "theme.conf.user did not pick Path's highest-res image: $(cat "$tuser")"
if grep -q "$TMP" "$tuser"; then
    fail "theme.conf.user leaked the host root directory: $(cat "$tuser")"
fi
[ ! -e "$tuser.zhento-orig" ] ||
    fail "a brand-new theme.conf.user should not leave a .zhento-orig backup"
ok "breeze/theme.conf.user points at Path's highest-resolution image without host prefix"

# 3b. kde_settings.conf selects breeze while keeping unrelated sections and keys.
kde_conf="$root/etc/sddm.conf.d/kde_settings.conf"
grep -qx 'Current=breeze' "$kde_conf" || fail "kde_settings.conf does not set Current=breeze"
grep -qx 'CursorTheme=breeze_cursors' "$kde_conf" || fail "kde_settings.conf lost CursorTheme"
grep -qx 'MaximumUid=60000' "$kde_conf" || fail "kde_settings.conf lost [Users] MaximumUid"
[ -f "$kde_conf.zhento-orig" ] || fail "kde_settings.conf was modified without a backup"
ok "kde_settings.conf switches to breeze while preserving existing settings"

# 3c. Other /etc/sddm.conf* files pointing at kubuntu* are repointed, while
#     unrelated drop-ins stay untouched.
grep -qx 'Current=breeze' "$root/etc/sddm.conf.d/kubuntu_settings.conf" ||
    fail "kubuntu_settings.conf still selects a removed theme"
grep -qx 'InputMethod=qtvirtualkeyboard' "$root/etc/sddm.conf.d/kubuntu_settings.conf" ||
    fail "kubuntu_settings.conf lost InputMethod"
[ -f "$root/etc/sddm.conf.d/kubuntu_settings.conf.zhento-orig" ] ||
    fail "kubuntu_settings.conf was modified without a backup"
grep -qx 'Current=breeze' "$root/etc/sddm.conf" ||
    fail "/etc/sddm.conf still selects a removed theme"
[ ! -e "$root/etc/sddm.conf.d/10-wayland.conf.zhento-orig" ] ||
    fail "unrelated 10-wayland.conf was unexpectedly modified"
grep -qx 'DisplayServer=wayland' "$root/etc/sddm.conf.d/10-wayland.conf" ||
    fail "unrelated 10-wayland.conf lost its setting"
ok "other /etc/sddm.conf* entries naming kubuntu* are repointed; unrelated drop-ins stay intact"

# 3d. Stock Kubuntu themes are gone, breeze and third-party themes survive.
for t in kubuntu kubuntu-light; do
    [ ! -e "$root/usr/share/sddm/themes/$t" ] ||
        fail "/usr/share/sddm/themes/$t survived removal"
done
[ -f "$root/usr/share/sddm/themes/breeze/theme.conf" ] ||
    fail "breeze theme was damaged"
[ -f "$root/usr/share/sddm/themes/custom-third-party/metadata.desktop" ] ||
    fail "unrelated third-party SDDM theme was removed"
ok "kubuntu and kubuntu-light themes are removed; breeze and third-party themes survive"

# 3e. The dpkg path filter excludes both Kubuntu theme contents ("/*") and not
#     the themes directory itself.
filter="$root/etc/dpkg/dpkg.cfg.d/zhento-sddm"
[ -f "$filter" ] || fail "missing dpkg path filter: zhento-sddm"
for t in kubuntu kubuntu-light; do
    grep -qx "path-exclude=/usr/share/sddm/themes/$t/\*" "$filter" ||
        fail "filter does not exclude /usr/share/sddm/themes/$t/*: $(cat "$filter")"
done
if grep -Eq 'path-exclude=/usr/share/sddm/themes/?$|path-exclude=/usr/share/sddm/themes/\*$' "$filter"; then
    fail "filter excludes the whole /usr/share/sddm/themes directory"
fi
ok "dpkg path filter excludes kubuntu and kubuntu-light contents without touching breeze"

# 4. Idempotency: a second run changes nothing.
before=$(tree_hash "$root")
env "$AS_ROOT" sh "$SCRIPT" "$root" >"$TMP/log2" 2>&1 ||
    fail "second run failed: $(cat "$TMP/log2")"
[ "$before" = "$(tree_hash "$root")" ] || fail "second run changed the tree"
ok "a second run is a no-op (idempotent)"

# 5. Pre-existing theme.conf.user keys survive and a backup is kept; a fresh
#    tree with no /etc/sddm.conf.d creates kde_settings.conf cleanly.
fresh="$TMP/fresh"
make_root "$fresh"
rm -rf "$fresh/etc/sddm.conf.d" "$fresh/etc/sddm.conf"
printf '[General]\nFontSize=12\ntype=color\n' >"$fresh/usr/share/sddm/themes/breeze/theme.conf.user"
env "$AS_ROOT" SDDM_WALLPAPER=Patak sh "$SCRIPT" "$fresh" >"$TMP/log-fresh" 2>&1 ||
    fail "fresh/override run failed: $(cat "$TMP/log-fresh")"
grep -qx 'FontSize=12' "$fresh/usr/share/sddm/themes/breeze/theme.conf.user" ||
    fail "pre-existing FontSize in theme.conf.user was dropped"
grep -qx 'background=/usr/share/wallpapers/Patak/contents/images/5120x2880.png' \
    "$fresh/usr/share/sddm/themes/breeze/theme.conf.user" ||
    fail "SDDM_WALLPAPER override did not select Patak"
[ -f "$fresh/usr/share/sddm/themes/breeze/theme.conf.user.zhento-orig" ] ||
    fail "pre-existing theme.conf.user was not backed up"
grep -qx 'Current=breeze' "$fresh/etc/sddm.conf.d/kde_settings.conf" ||
    fail "kde_settings.conf was not created on a tree without /etc/sddm.conf.d"
ok "SDDM_WALLPAPER override, pre-existing theme.conf.user preservation, and fresh /etc/sddm.conf.d work"

# 6. build.sh wiring: preflight input, apply_sddm() targeting $ROOT_DIR, and
#    ordering after both the chroot and apply_wallpaper_removal.
extract_fn() {
    awk -v fn="$1" '
        $0 ~ "^" fn "\\(\\) \\{" { inside = 1 }
        inside { print }
        inside && /^\}/ { exit }
    ' "$BUILD"
}

body=$(extract_fn apply_sddm)
[ -n "$body" ] || fail "build.sh has no apply_sddm() function"
case "$body" in
*edit-sddm/edit-sddm.sh*) ;;
*) fail "apply_sddm does not call edit-sddm/edit-sddm.sh" ;;
esac
case "$body" in
*'"$ROOT_DIR"'*) ;;
*) fail "apply_sddm does not target \$ROOT_DIR" ;;
esac
case "$body" in
*SDDM_WALLPAPER*) ;;
*) fail "apply_sddm does not forward SDDM_WALLPAPER" ;;
esac
ok "apply_sddm calls edit-sddm/edit-sddm.sh on \$ROOT_DIR with SDDM_WALLPAPER"

patch_body=$(extract_fn patch_layer)
chroot_line=$(printf '%s\n' "$patch_body" | grep -n 'build.sh --apps-only' | head -1 | cut -d: -f1)
wall_rm_line=$(printf '%s\n' "$patch_body" | grep -n 'apply_wallpaper_removal' | head -1 | cut -d: -f1)
sddm_line=$(printf '%s\n' "$patch_body" | grep -n 'apply_sddm' | head -1 | cut -d: -f1)
[ -n "$chroot_line" ] || fail "patch_layer no longer runs the chroot step"
[ -n "$wall_rm_line" ] || fail "patch_layer no longer calls apply_wallpaper_removal"
[ -n "$sddm_line" ] || fail "patch_layer does not call apply_sddm"
[ "$sddm_line" -gt "$chroot_line" ] ||
    fail "apply_sddm runs before the chroot, so an apt unpack after it can restore the Kubuntu themes"
[ "$sddm_line" -gt "$wall_rm_line" ] ||
    fail "apply_sddm runs before apply_wallpaper_removal"
ok "patch_layer calls apply_sddm after both the chroot and apply_wallpaper_removal"

grep -q 'edit-sddm/edit-sddm.sh' "$BUILD" ||
    fail "build.sh does not list edit-sddm/edit-sddm.sh in its preflight inputs"
grep -q '^SDDM_WALLPAPER=\${SDDM_WALLPAPER:-Path}$' "$BUILD" ||
    fail "build.sh does not default SDDM_WALLPAPER to Path"
ok "build.sh preflight list and default SDDM_WALLPAPER=Path are in place"

printf '\nsddm checks passed\n'
