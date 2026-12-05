#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Tests for edit-desktop-links/remove-kubuntu-desktop-links.sh, the step that
# takes the two stock Kubuntu desktop shortcuts off the image.
#
# What this guards, and why each part is a real failure mode:
#
#   - the root guard: the script writes under /etc and /usr/share, so it must
#     not run for an unprivileged caller (id is mocked, the target is a temp
#     dir)
#   - a target that does not exist fails loudly instead of reporting success
#   - /etc/skel/Desktop loses exactly the two stock symlinks. Every account
#     created later copies that directory, so a surviving link is a Kubuntu
#     icon on the desktop of the live session and of the installed system
#   - the two application-menu entries go too: the skel symlinks point at them,
#     and a dangling link draws as a broken icon rather than an empty desktop
#   - /usr/bin/kubuntu-restore-desktop-links and its menu entry are removed:
#     the tool's only job is to copy those symlinks back, and it exits 1 with
#     its own precondition message once they are gone, so leaving it installed
#     advertises a feature that can only fail
#   - the sibling entries in both directories survive: /etc/skel/Desktop and
#     /usr/share/applications hold other things the image keeps, and a filter
#     or an rm that takes a directory would empty them
#   - the dpkg path filter names the six individual files and no directory:
#     removing the files alone lets an upgrade or reinstall of
#     kubuntu-settings-desktop put them back
#   - an existing home directory is cleaned as well, but a real file with one
#     of those names is somebody's own launcher and is left alone
#   - the layout-script guard: Kubuntu's own addDesktopIconsFn block is
#     commented out, so it must not trip the check, while an active copy of the
#     same block is a failure (it would put the icons back on every new account)
#   - a second run changes nothing and keeps the first run's backups
#   - a minimal tree (no Desktop directory, no accounts) is handled, not fatal
#   - build.sh actually calls the step, against $ROOT_DIR, from patch_layer and
#     after the chroot: a payload without a caller is how the hostname steps
#     once shipped, and the chroot's apt work can unpack the package that owns
#     these files, so the removal and its path filter have to land after it
#
# No real system files are touched: `id -u` is mocked and every target is a
# temporary directory. build.sh is not sourced (it runs main on load); the
# functions are extracted by name so the test cannot drift from the
# implementation.
#
# Usage: bash tests/desktop-links.test.sh

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$REPO_DIR/edit-desktop-links/remove-kubuntu-desktop-links.sh"
BUILD="$REPO_DIR/build.sh"

LAUNCHERS="org.kfocus.web.howtos.desktop org.kubuntu.web.home.desktop"
RESTORE_ENTRY=org.kubuntu.restore-desktop-links.desktop
RESTORE_TOOL=kubuntu-restore-desktop-links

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

# Mock id so the root guard can be exercised without real privileges.
ROOT_BIN="$TMP/root-bin"
NONROOT_BIN="$TMP/nonroot-bin"
mkdir -p "$ROOT_BIN" "$NONROOT_BIN"
printf '#!/bin/sh\necho 0\n' >"$ROOT_BIN/id"
printf '#!/bin/sh\necho 1000\n' >"$NONROOT_BIN/id"
chmod +x "$ROOT_BIN/id" "$NONROOT_BIN/id"
AS_ROOT="PATH=$ROOT_BIN:$PATH"

layout_js() {
    cat <<'JS'
// They do not work, see notes in mainFn for more details.
//== BEGIN addDesktopIconsFn {
// function addDesktopIconsFn ( desktop_obj ) {
//   link_matrix  = [
//       { path: '/usr/share/applications/org.kubuntu.web.home.desktop',
//         x: x_px, y: y1_px
//       },
//       { path: '/usr/share/applications/org.kfocus.web.howtos.desktop',
//         x: x_px, y: y2_px
//       }
//     ];
// }
//== . END addDesktopIconsFn }
JS
}

# make_root <dir>: an image tree laid out the way a stock Kubuntu is, with the
# entries that have to stay next to the ones that have to go.
make_root() {
    local root=$1
    mkdir -p "$root/etc/skel/Desktop" "$root/usr/share/applications" \
        "$root/usr/bin" "$root/usr/share/plasma/look-and-feel/org.kubuntu.desktop/contents/layouts" \
        "$root/home/kzhento/Desktop" "$root/etc"

    # The real image links absolutely (/usr/share/applications/<name>). The
    # fixture uses the equivalent relative target so the links stay inside it:
    # an absolute one would resolve to the host's own file, and a test that
    # writes through it would edit the system it runs on.
    for name in $LAUNCHERS; do
        printf '[Desktop Entry]\nName=Kubuntu link\nType=Application\n' \
            >"$root/usr/share/applications/$name"
        ln -s "../../../usr/share/applications/$name" "$root/etc/skel/Desktop/$name"
        ln -s "../../../usr/share/applications/$name" "$root/home/kzhento/Desktop/$name"
    done

    # The restore tool and its menu entry: what recreates the symlinks.
    printf '#!/bin/bash\nexit 1\n' >"$root/usr/bin/$RESTORE_TOOL"
    chmod 0755 "$root/usr/bin/$RESTORE_TOOL"
    printf '[Desktop Entry]\nName=Restore desktop links\nExec=%s\n' "$RESTORE_TOOL" \
        >"$root/usr/share/applications/$RESTORE_ENTRY"

    # The neighbours that must survive: another Kubuntu entry, another KDE
    # entry, and a launcher the account made itself.
    printf '[Desktop Entry]\nName=Driver Manager\n' \
        >"$root/usr/share/applications/org.kubuntu.driver-manager.desktop"
    printf '[Desktop Entry]\nName=Dolphin\n' >"$root/usr/share/applications/org.kde.dolphin.desktop"
    printf '[Desktop Entry]\nName=My own link\n' >"$root/home/kzhento/Desktop/mine.desktop"

    layout_js >"$root/usr/share/plasma/look-and-feel/org.kubuntu.desktop/contents/layouts/org.kde.plasma.desktop-layout.js"

    printf 'root:x:0:0:root:/root:/bin/zsh\nkzhento:x:1000:1000:Kzhento:/home/kzhento:/bin/zsh\n' \
        >"$root/etc/passwd"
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
out=$(PATH="$NONROOT_BIN:$PATH" sh "$SCRIPT" "$TMP/nonroot" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "non-root call exited $rc, expected 1"
case "$out" in *'root is required'*) ;; *) fail "root guard missing: $out" ;; esac
[ "$before" = "$(tree_hash "$TMP/nonroot")" ] ||
    fail "the script wrote files as a non-root caller"
ok "refuses to run without root, without writing anything"

# 2. A target that does not exist is refused, and not created.
set +e
out=$(env "$AS_ROOT" sh "$SCRIPT" "$TMP/does-not-exist" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "a missing target exited $rc, expected 1"
case "$out" in *'Target not found'*) ;; *) fail "missing target diagnostic absent: $out" ;; esac
[ ! -e "$TMP/does-not-exist" ] || fail "the script created the target it was told to use"
ok "rejects a target that does not exist"

# 3. The real run against a stock-shaped tree.
root="$TMP/image"
make_root "$root"
out=$(env "$AS_ROOT" sh "$SCRIPT" "$root" 2>&1) || fail "the step failed: $out"

for name in $LAUNCHERS; do
    [ ! -e "$root/etc/skel/Desktop/$name" ] && [ ! -L "$root/etc/skel/Desktop/$name" ] ||
        fail "/etc/skel/Desktop/$name survived removal"
    [ ! -e "$root/usr/share/applications/$name" ] ||
        fail "/usr/share/applications/$name survived removal"
    [ -f "$root/usr/share/applications/$name.zhento-orig" ] ||
        fail "/usr/share/applications/$name was removed without a backup"
done
ok "the two desktop shortcuts and their menu entries are gone, with backups"

for name in $LAUNCHERS; do
    [ ! -e "$root/etc/skel/Desktop/$name.zhento-orig" ] ||
        fail "a backup was left in /etc/skel/Desktop, where it would show up as an icon"
done
ok "no backup file is left in /etc/skel/Desktop"

[ ! -e "$root/usr/bin/$RESTORE_TOOL" ] || fail "the restore tool survived"
[ ! -e "$root/usr/share/applications/$RESTORE_ENTRY" ] ||
    fail "the restore tool's menu entry survived"
[ -f "$root/usr/bin/$RESTORE_TOOL.zhento-orig" ] ||
    fail "the restore tool was removed without a backup"
ok "the restore tool and its menu entry are gone"

# 4. The neighbours are untouched: a directory-wide removal is the failure this
#    guards against.
for f in usr/share/applications/org.kubuntu.driver-manager.desktop \
    usr/share/applications/org.kde.dolphin.desktop \
    home/kzhento/Desktop/mine.desktop; do
    [ -f "$root/$f" ] || fail "an unrelated entry was removed: /$f"
done
[ -d "$root/etc/skel/Desktop" ] || fail "the Desktop directory itself was removed"
[ -d "$root/usr/share/applications" ] || fail "the applications directory itself was removed"
ok "the neighbouring entries and both directories survive"

# 5. An existing home is cleaned too, and only the symlinks there.
for name in $LAUNCHERS; do
    [ ! -L "$root/home/kzhento/Desktop/$name" ] ||
        fail "an existing home still has the $name symlink"
done
ok "an existing home directory is cleaned as well"

# 6. The dpkg path filter names the six files and no directory.
filter="$root/etc/dpkg/dpkg.cfg.d/zhento-desktop-links"
[ -f "$filter" ] || fail "no dpkg path filter for the removed shortcuts"
for name in $LAUNCHERS; do
    grep -qx "path-exclude=/etc/skel/Desktop/$name" "$filter" ||
        fail "the filter does not exclude /etc/skel/Desktop/$name: $(cat "$filter")"
    grep -qx "path-exclude=/usr/share/applications/$name" "$filter" ||
        fail "the filter does not exclude /usr/share/applications/$name"
done
grep -qx "path-exclude=/usr/share/applications/$RESTORE_ENTRY" "$filter" ||
    fail "the filter does not exclude the restore tool's menu entry"
grep -qx "path-exclude=/usr/bin/$RESTORE_TOOL" "$filter" ||
    fail "the filter does not exclude the restore tool"
if grep -Eq 'path-exclude=/etc/skel/Desktop/?$|path-exclude=/etc/skel/Desktop/\*|path-exclude=/usr/share/applications/?$|path-exclude=/usr/share/applications/\*' "$filter"; then
    fail "the filter excludes a whole directory, which would empty the entries beside the removed ones"
fi
grep -q 'kubuntu-settings-desktop' "$filter" || fail "the filter does not explain itself"
ok "the dpkg path filter names the six files and no directory"

# 7. A second run is a no-op: same tree, same backups.
before=$(tree_hash "$root")
env "$AS_ROOT" sh "$SCRIPT" "$root" >"$TMP/log2" 2>&1 ||
    fail "the second run failed: $(cat "$TMP/log2")"
[ "$before" = "$(tree_hash "$root")" ] || fail "a second run changed the tree"
ok "a second run is a no-op (idempotent)"

# 8. A real file where a launcher is expected is somebody's own: left alone,
#    and the step still succeeds.
own="$TMP/own-file"
make_root "$own"
for name in $LAUNCHERS; do
    rm -f "$own/etc/skel/Desktop/$name"
done
printf '[Desktop Entry]\nName=My own\n' >"$own/etc/skel/Desktop/org.kubuntu.web.home.desktop"
env "$AS_ROOT" sh "$SCRIPT" "$own" >"$TMP/log-own" 2>&1 ||
    fail "a regular file in /etc/skel/Desktop made the step fail: $(cat "$TMP/log-own")"
[ -f "$own/etc/skel/Desktop/org.kubuntu.web.home.desktop" ] ||
    fail "a user's own regular file was removed from /etc/skel/Desktop"
case "$(cat "$TMP/log-own")" in
*'is a regular file, leaving it alone'*) ;;
*) fail "the regular-file case was not reported: $(cat "$TMP/log-own")" ;;
esac
ok "a regular file with a stock launcher's name is kept"

# 9. The layout-script guard: the commented-out stock block is not a failure,
#    an active one is.
dead="$TMP/dead-layout"
make_root "$dead"
env "$AS_ROOT" sh "$SCRIPT" "$dead" >"$TMP/log-dead" 2>&1 ||
    fail "the commented-out layout block made the step fail: $(cat "$TMP/log-dead")"
ok "Kubuntu's commented-out addDesktopIconsFn block is not a failure"

live="$TMP/live-layout"
make_root "$live"
printf "function mainFn () {\n  addWidget('/usr/share/applications/org.kubuntu.web.home.desktop');\n}\n" \
    >"$live/usr/share/plasma/look-and-feel/org.kubuntu.desktop/contents/layouts/org.kde.plasma.desktop-layout.js"
set +e
out=$(env "$AS_ROOT" sh "$SCRIPT" "$live" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "an active desktop-icon layout block exited $rc, expected 1"
case "$out" in
*'still puts'*) ;;
*) fail "the layout guard gave no reason: $out" ;;
esac
ok "an active layout block that re-adds the shortcut is refused"

# 10. A minimal tree - no Desktop directory, no accounts - is handled, not
#     fatal: the image may not have kubuntu-settings-desktop at all.
minimal="$TMP/minimal"
mkdir -p "$minimal/usr/share/applications"
env "$AS_ROOT" sh "$SCRIPT" "$minimal" >"$TMP/log-minimal" 2>&1 ||
    fail "a minimal tree failed: $(cat "$TMP/log-minimal")"
case "$(cat "$TMP/log-minimal")" in
*'is not installed, nothing to remove'*) ;;
*) fail "a tree without the launchers did not report the skip: $(cat "$TMP/log-minimal")" ;;
esac
[ -f "$minimal/etc/dpkg/dpkg.cfg.d/zhento-desktop-links" ] ||
    fail "the filter is not installed on a minimal tree"
ok "a tree without the launchers is handled, not fatal"

# 11. build.sh calls the step, against $ROOT_DIR, and from patch_layer after
#     the chroot.
extract_fn() {
    awk -v fn="$1" '
        $0 ~ "^" fn "\\(\\) \\{" { inside = 1 }
        inside { print }
        inside && /^\}/ { exit }
    ' "$BUILD"
}

body=$(extract_fn apply_desktop_links)
[ -n "$body" ] || fail "build.sh has no apply_desktop_links() function"
case "$body" in
*edit-desktop-links/remove-kubuntu-desktop-links.sh*) ;;
*) fail "apply_desktop_links does not call the script" ;;
esac
case "$body" in
*'"$ROOT_DIR"'*) ;;
*) fail "apply_desktop_links does not target \$ROOT_DIR" ;;
esac
ok "apply_desktop_links calls the script on \$ROOT_DIR"

patch_body=$(extract_fn patch_layer)
case "$patch_body" in
*apply_desktop_links*) ;;
*) fail "patch_layer does not call apply_desktop_links" ;;
esac
ok "patch_layer calls the step"

# Order: after the chroot (its apt work can unpack kubuntu-settings-desktop
# again) and before the layer is repacked.
chroot_line=$(printf '%s\n' "$patch_body" | grep -n 'build.sh --apps-only' | head -1 | cut -d: -f1)
call_line=$(printf '%s\n' "$patch_body" | grep -n 'apply_desktop_links' | head -1 | cut -d: -f1)
[ -n "$chroot_line" ] || fail "patch_layer no longer runs the chroot step; re-check this ordering"
[ -n "$call_line" ] || fail "apply_desktop_links is not called from patch_layer"
[ "$call_line" -gt "$chroot_line" ] ||
    fail "apply_desktop_links runs before the chroot, so an apt unpack after it can restore the shortcuts"
ok "the step runs after the chroot"

# The preflight input list has to name it, or a fresh clone builds without the
# step and only the log's warning says so.
grep -q 'edit-desktop-links/remove-kubuntu-desktop-links.sh' "$BUILD" ||
    fail "build.sh does not reference the step in its preflight inputs"
ok "the preflight input list names the step"

printf '\ndesktop-links checks passed\n'
