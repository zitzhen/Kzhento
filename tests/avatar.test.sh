#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Tests for edit-avatar/edit-avatar.sh, the step that replaces the stock Kubuntu
# profile picture with the Kzhento mark and takes the stock avatar out of the
# "Change avatar" gallery.
#
# What this guards, and why each part is a real failure mode:
#
#   - the root guard: the script writes under /etc and /usr/share, so it must not
#     run for an unprivileged caller (id is mocked, the target is a temp dir)
#   - a missing logo and a target that does not exist fail loudly instead of
#     reporting success
#   - /etc/skel/.face is replaced with the mark while its .face.icon symlink
#     survives: accountsservice's user template copies ${HOME}/.face, so a broken
#     or missing file there is the avatar of every account created afterwards
#   - every SDDM theme that ships faces/.face.icon gets the mark, and a theme
#     without one is skipped rather than created
#   - the gallery entry plasma/avatars/kzhento.png exists, because that directory
#     is what the KCM scans to fill the picker
#   - the stock kubuntu-bug.png is gone, kept as .zhento-orig, and a dpkg path
#     filter names exactly that file: removing the file alone lets any upgrade or
#     reinstall of kubuntu-settings-desktop put it back, while a filter for the
#     whole directory would empty the Konqi/photos artwork on the next unpack
#   - both kcm-about-distrorc copies are repointed away from the removed file:
#     kubuntu-settings-desktop spells LogoPath as that absolute path twice, and a
#     stale path renders the About page's logo blank
#   - a second run changes nothing and does not add a second .zhento-orig
#
# Nothing here needs root or the network: `id -u` is mocked and the logo comes
# from LOGO_DIR (default <repo>/logo); the suite skips when it is absent, like
# render.test.sh and edit-icons.test.sh, because the artwork is downloaded at
# build time rather than committed.
#
# Usage: bash tests/avatar.test.sh
#
# Environment:
#   LOGO_DIR   directory holding kzhento_transparent.png (default: <repo>/logo)

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$REPO_DIR/edit-avatar/edit-avatar.sh"
LOGO_DIR=${LOGO_DIR:-"$REPO_DIR/logo"}

fail() {
    printf 'not ok - %s\n' "$*" >&2
    exit 1
}
ok() { printf 'ok - %s\n' "$*"; }

[ -f "$SCRIPT" ] || fail "missing input: $SCRIPT"
[ -x "$SCRIPT" ] || fail "not executable: $SCRIPT"

if [ ! -f "$LOGO_DIR/kzhento_transparent.png" ]; then
    printf '..  no logo at %s; the artwork is downloaded, not committed\n' \
        "$LOGO_DIR/kzhento_transparent.png"
    printf '\navatar checks skipped\n'
    exit 0
fi

for c in python3 sh; do
    command -v "$c" >/dev/null 2>&1 || {
        printf '..  missing command: %s\n' "$c"
        exit 0
    }
done
python3 -c 'import PIL' 2>/dev/null || {
    printf '..  Pillow is not installed\n'
    exit 0
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Mock id so the root guard can be exercised without real privileges.
ROOT_BIN="$TMP/root-bin"
NONROOT_BIN="$TMP/nonroot-bin"
mkdir -p "$ROOT_BIN" "$NONROOT_BIN"
printf '#!/bin/sh\necho 0\n' >"$ROOT_BIN/id"
printf '#!/bin/sh\necho 1000\n' >"$NONROOT_BIN/id"
chmod +x "$ROOT_BIN/id" "$NONROOT_BIN/id"

# make_root <dir>: an image tree laid out the way a stock Kubuntu 26.04 is.
#
# The stock profile picture is a real file with a different colour from the
# mark (a red disc), so a check can tell "replaced" from "left alone" without
# comparing against the artwork it is replaced with. Its .face.icon is a symlink
# to it, exactly like the stock image. The two Kubuntu SDDM themes carry a
# faces/.face.icon; breeze has a faces/ directory of its own without one, which
# is the case that must be skipped rather than filled in.
make_root() {
    local root=$1
    mkdir -p "$root/etc/skel" \
        "$root/usr/share/sddm/themes/kubuntu/faces" \
        "$root/usr/share/sddm/themes/kubuntu-light/faces" \
        "$root/usr/share/sddm/themes/breeze/faces" \
        "$root/usr/share/plasma/avatars/photos" \
        "$root/etc/xdg" \
        "$root/usr/share/kubuntu-default-settings/kf5-settings"

    python3 - "$root" <<'PY'
import sys
from pathlib import Path

from PIL import Image, ImageDraw

root = Path(sys.argv[1])

def disc(path, colour):
    image = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
    ImageDraw.Draw(image).ellipse((0, 0, 511, 511), fill=colour)
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, format="PNG")

# The stock picture: a red disc, so it is obvious when it was not replaced.
disc(root / "etc/skel/.face", (255, 0, 0, 255))
(root / "etc/skel/.face.icon").symlink_to(".face")

for theme in ("kubuntu", "kubuntu-light"):
    disc(root / f"usr/share/sddm/themes/{theme}/faces/.face.icon", (255, 0, 0, 255))

# The gallery: the Kubuntu avatar that has to go, plus KDE's own artwork that
# has to stay.
disc(root / "usr/share/plasma/avatars/kubuntu-bug.png", (255, 0, 0, 255))
disc(root / "usr/share/plasma/avatars/Konqi.png", (0, 200, 0, 255))
disc(root / "usr/share/plasma/avatars/photos/Astronaut.png", (0, 200, 0, 255))
PY

    # Both copies of kcm-about-distrorc spell the About page's logo as the
    # gallery file being removed.
    printf '[General]\nLogoPath=/usr/share/plasma/avatars/kubuntu-bug.png\nName=Kubuntu\nVersion=26.04 LTS\nWebsite=https://www.kubuntu.org\n' \
        >"$root/etc/xdg/kcm-about-distrorc"
    printf '[General]\nLogoPath=/usr/share/plasma/avatars/kubuntu-bug.png\nName=Kubuntu\nVersion=26.04 LTS\nWebsite=https://www.kubuntu.org\n' \
        >"$root/usr/share/kubuntu-default-settings/kf5-settings/kcm-about-distrorc"
}

# png_size <file>: "<width>x<height>", without trusting the filename.
png_size() {
    python3 - "$1" <<'PY'
import sys
from PIL import Image
print("%dx%d" % Image.open(sys.argv[1]).size)
PY
}

# pixel <file> <x> <y>: "r g b a".
pixel() {
    python3 - "$1" "$2" "$3" <<'PY'
import sys
from PIL import Image
r, g, b, a = Image.open(sys.argv[1]).convert("RGBA").getpixel((int(sys.argv[2]), int(sys.argv[3])))
print(r, g, b, a)
PY
}

# tree_hash <dir>: a stable fingerprint of the whole tree, file contents and
# symlink targets included, so "changed nothing" can be asserted.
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

# 1. The root guard runs before anything is written.
make_root "$TMP/nonroot"
before=$(tree_hash "$TMP/nonroot")
set +e
out=$(PATH="$NONROOT_BIN:$PATH" sh "$SCRIPT" "$LOGO_DIR" "$TMP/nonroot" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "non-root call exited $rc, expected 1"
case "$out" in *'root is required'*) ;; *) fail "root guard missing: $out" ;; esac
[ "$before" = "$(tree_hash "$TMP/nonroot")" ] ||
    fail "the script wrote files as a non-root caller"
ok "refuses to run without root, without writing anything"

# 2. Missing inputs fail loudly, and a missing target is not created.
set +e
out=$(PATH="$ROOT_BIN:$PATH" sh "$SCRIPT" "$LOGO_DIR" "$TMP/does-not-exist" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "a missing target exited $rc, expected 1"
case "$out" in *'Target not found'*) ;; *) fail "missing target diagnostic absent: $out" ;; esac
[ ! -e "$TMP/does-not-exist" ] || fail "the script created the target it was told to use"
ok "rejects a target that does not exist"

bogus="$TMP/boguslogo"
mkdir -p "$bogus"
make_root "$TMP/nologo"
set +e
out=$(PATH="$ROOT_BIN:$PATH" sh "$SCRIPT" "$bogus" "$TMP/nologo" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "a missing logo exited $rc, expected 1"
case "$out" in *'Logo not found'*) ;; *) fail "missing logo diagnostic absent: $out" ;; esac
ok "rejects a missing logo"

# 3. A real run installs the mark and removes the stock avatar.
root="$TMP/image"
make_root "$root"
PATH="$ROOT_BIN:$PATH" sh "$SCRIPT" "$LOGO_DIR" "$root" >"$TMP/log" 2>&1 ||
    fail "installer failed: $(cat "$TMP/log")"
ok "installs into a stock-like tree"

# 3a. /etc/skel/.face: the mark, at the size accountsservice and Plasma expect.
face="$root/etc/skel/.face"
[ -f "$face" ] || fail "/etc/skel/.face is missing"
[ "$(png_size "$face")" = "512x512" ] ||
    fail "/etc/skel/.face is $(png_size "$face"), expected 512x512"
# The stock red disc is gone: a corner is transparent and the centre is blue.
[ "$(pixel "$face" 0 0)" = "0 0 0 0" ] ||
    fail "/etc/skel/.face still has an opaque corner: $(pixel "$face" 0 0)"
[ "$(pixel "$face" 256 256)" = "0 119 255 255" ] ||
    fail "/etc/skel/.face centre is $(pixel "$face" 256 256), not the brand blue"
ok "/etc/skel/.face is the Kzhento mark at 512x512"

# The stock picture is kept as a backup and the symlink still resolves to the
# new one: a .face.icon that dangles would leave the greeter with no face at all.
[ -f "$root/etc/skel/.face.zhento-orig" ] ||
    fail "/etc/skel/.face.zhento-orig was not kept"
[ -L "$root/etc/skel/.face.icon" ] ||
    fail "/etc/skel/.face.icon is no longer a symlink"
[ -f "$root/etc/skel/.face.icon" ] ||
    fail "/etc/skel/.face.icon dangles"
cmp -s "$root/etc/skel/.face.icon" "$face" ||
    fail "/etc/skel/.face.icon does not resolve to the installed mark"
ok "the stock picture is kept aside and .face.icon still resolves"

# 3b. Every SDDM theme that had a face got the mark; the one without is left
#     empty rather than filled in.
for theme in kubuntu kubuntu-light; do
    f="$root/usr/share/sddm/themes/$theme/faces/.face.icon"
    [ -f "$f" ] || fail "$theme is missing faces/.face.icon"
    [ "$(png_size "$f")" = "512x512" ] || fail "$theme face is $(png_size "$f")"
    [ "$(pixel "$f" 256 256)" = "0 119 255 255" ] ||
        fail "$theme face centre is $(pixel "$f" 256 256), not the brand blue"
    [ -f "$f.zhento-orig" ] || fail "$theme face was replaced without a backup"
done
[ ! -e "$root/usr/share/sddm/themes/breeze/faces/.face.icon" ] ||
    fail "a theme without a stock face gained one"
ok "every SDDM theme that shipped a face now draws the mark"

# 3c. The gallery entry the "Change avatar" picker scans for.
gallery="$root/usr/share/plasma/avatars/kzhento.png"
[ -f "$gallery" ] || fail "the gallery has no kzhento.png entry"
[ "$(png_size "$gallery")" = "512x512" ] || fail "the gallery entry is $(png_size "$gallery")"
ok "plasma/avatars carries a kzhento.png entry"

# 3d. The stock Kubuntu avatar is gone, backed up once, and KDE's own artwork
#     is untouched.
[ ! -e "$root/usr/share/plasma/avatars/kubuntu-bug.png" ] ||
    fail "the stock kubuntu-bug.png is still in the gallery"
[ -f "$root/usr/share/plasma/avatars/kubuntu-bug.png.zhento-orig" ] ||
    fail "the stock kubuntu-bug.png was removed without a backup"
[ -f "$root/usr/share/plasma/avatars/Konqi.png" ] ||
    fail "KDE's own Konqi avatar was removed"
[ -f "$root/usr/share/plasma/avatars/photos/Astronaut.png" ] ||
    fail "KDE's photo gallery was removed"
ok "the Kubuntu avatar is gone, KDE's own artwork is untouched"

# 3e. The dpkg path filter names that exact file and no directory.
filter="$root/etc/dpkg/dpkg.cfg.d/zhento-avatar"
[ -f "$filter" ] || fail "no dpkg path filter for the removed avatar"
grep -qx 'path-exclude=/usr/share/plasma/avatars/kubuntu-bug.png' "$filter" ||
    fail "the filter does not exclude the stock avatar file: $(cat "$filter")"
if grep -q 'path-exclude=/usr/share/plasma/avatars/\*\|path-exclude=/usr/share/plasma/avatars/$' "$filter"; then
    fail "the filter excludes the whole avatar directory, which would empty KDE's artwork"
fi
ok "a dpkg path filter keeps only that one file out on later unpacks"

# 3f. Neither kcm-about-distrorc copy still points at the removed file.
for rc in "$root/etc/xdg/kcm-about-distrorc" \
    "$root/usr/share/kubuntu-default-settings/kf5-settings/kcm-about-distrorc"; do
    [ -f "$rc" ] || fail "missing $rc"
    grep -qx 'LogoPath=start-here-kde' "$rc" ||
        fail "$rc does not point at the branded icon: $(cat "$rc")"
    [ -f "$rc.zhento-orig" ] || fail "$rc was rewritten without a backup"
done
ok "both About-page config copies point at start-here-kde"

# 4. A second run changes nothing: same bytes, same tree, no second backup.
before=$(tree_hash "$root")
PATH="$ROOT_BIN:$PATH" sh "$SCRIPT" "$LOGO_DIR" "$root" >"$TMP/log2" 2>&1 ||
    fail "the second run failed: $(cat "$TMP/log2")"
[ "$before" = "$(tree_hash "$root")" ] ||
    fail "a second run changed the tree (files: $(find "$root" -newer "$TMP/log" -type f | head -5))"
ok "a second run is a no-op (idempotent)"

# 5. A tree with no Plasma and no SDDM theme still yields the skel picture
#    instead of failing: the image may be minimal, and a working /etc/skel is
#    worth more than a hard error over an absent gallery.
minimal="$TMP/minimal"
mkdir -p "$minimal/etc/skel"
python3 - "$minimal/etc/skel/.face" <<'PY'
import sys
from PIL import Image, ImageDraw
image = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
ImageDraw.Draw(image).ellipse((0, 0, 511, 511), fill=(255, 0, 0, 255))
image.save(sys.argv[1], format="PNG")
PY
PATH="$ROOT_BIN:$PATH" sh "$SCRIPT" "$LOGO_DIR" "$minimal" >"$TMP/log3" 2>&1 ||
    fail "a minimal tree failed: $(cat "$TMP/log3")"
[ "$(pixel "$minimal/etc/skel/.face" 256 256)" = "0 119 255 255" ] ||
    fail "a minimal tree did not get the mark in /etc/skel/.face"
case "$(cat "$TMP/log3")" in
*'no SDDM theme'*) ;;
*) fail "a tree without SDDM themes did not report the skip: $(cat "$TMP/log3")" ;;
esac
ok "a tree with no Plasma and no SDDM themes is handled, not fatal"

printf '\navatar checks passed\n'
