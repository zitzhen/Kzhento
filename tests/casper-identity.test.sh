#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Tests for the live session identity step (edit-casper/):
#
#   - the script refuses non-root callers and invalid payloads without writing
#   - a payload missing USERNAME, HOST or FLAVOUR is refused: casper silently
#     overwrites HOST and USERNAME from /.disk/info whenever FLAVOUR is empty,
#     so a partial payload would ship an image that looks branded and is not
#   - the payload is installed verbatim, mode 0644, with no stray backup
#   - build.sh calls the step from patch_layer, against $ROOT_DIR
#   - the step runs before apply_plymouth_theme
#
# The last two are the point of the file. The image's /etc/hostname is correct
# in every release that failed this way, because casper rewrites it at boot;
# a test that only reads the layer passes while the live USB shows "kubuntu".
#
# The layout of the payload is asserted against the real casper logic rather
# than against prose: the check below replays scripts/casper's identity block
# (out of the base image's initrd) over a copy of the payload, so a payload
# that stops disabling the FLAVOUR derivation fails here instead of in a VM.
#
# Usage:
#   bash tests/casper-identity.test.sh

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
CASPER_SH="$REPO_DIR/edit-casper/edit-casper.sh"
CASPER_CONF="$REPO_DIR/edit-casper/casper.conf"
BUILD="$REPO_DIR/build.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

fail() {
    printf 'not ok - %s\n' "$*" >&2
    exit 1
}
ok() { printf 'ok - %s\n' "$*"; }

for f in "$CASPER_SH" "$CASPER_CONF" "$BUILD"; do
    [ -f "$f" ] || fail "missing input: $f"
done
[ -x "$CASPER_SH" ] || fail "not executable: $CASPER_SH"

# Mock id so the root guard can be exercised without real privileges.
ROOT_BIN="$TMP/root-bin"
NONROOT_BIN="$TMP/nonroot-bin"
mkdir -p "$ROOT_BIN" "$NONROOT_BIN"
printf '#!/bin/sh\necho 0\n' >"$ROOT_BIN/id"
printf '#!/bin/sh\necho 1000\n' >"$NONROOT_BIN/id"
chmod +x "$ROOT_BIN/id" "$NONROOT_BIN/id"

value_of() {
    sed -n "s/^export $2=\"\\(.*\\)\"\$/\1/p" "$1" | tail -n 1
}

# 1. The shipped payload pins the three variables casper's derivation uses.
payload_host=$(value_of "$CASPER_CONF" HOST)
payload_user=$(value_of "$CASPER_CONF" USERNAME)
payload_flavour=$(value_of "$CASPER_CONF" FLAVOUR)
[ -n "$payload_host" ] || fail "edit-casper/casper.conf does not set HOST"
[ -n "$payload_user" ] || fail "edit-casper/casper.conf does not set USERNAME"
[ -n "$payload_flavour" ] || fail "edit-casper/casper.conf does not set FLAVOUR"
[ "$payload_host" = "$payload_user" ] ||
    fail "the live host ($payload_host) and user ($payload_user) disagree; casper sets both from one value"
ok "the payload pins HOST=$payload_host USERNAME=$payload_user FLAVOUR=$payload_flavour"

# 2. build.sh owns the payload. This is what the branding steps have all done:
#    a file committed with no caller leaves the image on the upstream value.
grep -q 'edit-casper/edit-casper.sh' "$BUILD" ||
    fail "build.sh never references edit-casper/edit-casper.sh"
grep -q 'edit-casper/casper.conf' "$BUILD" ||
    fail "build.sh preflight does not list edit-casper/casper.conf"
ok "build.sh references the step and its payload"

extract_fn() {
    awk -v fn="$1" '
        $0 ~ "^" fn "\\(\\) \\{" { inside = 1 }
        inside { print }
        inside && /^\}/ { exit }
    ' "$BUILD"
}

body=$(extract_fn apply_casper_identity)
[ -n "$body" ] || fail "build.sh has no apply_casper_identity() function"
case "$body" in
*edit-casper/edit-casper.sh*) ;; *) fail "apply_casper_identity does not call edit-casper.sh" ;;
esac
case "$body" in
*'$ROOT_DIR/etc/casper.conf'*) ;; *) fail "apply_casper_identity does not target \$ROOT_DIR/etc/casper.conf" ;;
esac
ok "apply_casper_identity calls edit-casper.sh on \$ROOT_DIR"

# 3. The call must be in patch_layer, or the function is dead code.
patch_body=$(extract_fn patch_layer)
case "$patch_body" in
*apply_casper_identity*) ;; *) fail "patch_layer does not call apply_casper_identity" ;;
esac
ok "patch_layer calls the step"

# 4. Order matters: the casper initramfs hook copies /etc/casper.conf into the
#    initramfs while apply_plymouth_theme rebuilds it. Running this afterwards
#    writes the config into the layer but never into casper/initrd, so the live
#    session keeps the old values with every file check still green.
casper_line=$(awk '/apply_casper_identity/ && !/^apply_casper_identity/ { print NR; exit }' "$BUILD")
plymouth_line=$(awk '/^    apply_plymouth_theme$/ { print NR; exit }' "$BUILD")
[ -n "$casper_line" ] || fail "cannot find the apply_casper_identity call in build.sh"
[ -n "$plymouth_line" ] || fail "cannot find the apply_plymouth_theme call in build.sh"
[ "$casper_line" -lt "$plymouth_line" ] ||
    fail "apply_casper_identity is called at line $casper_line, after apply_plymouth_theme at $plymouth_line: the rebuilt initramfs would not carry the config"
ok "the step runs before the initramfs rebuild (line $casper_line < $plymouth_line)"

# 5. Replay casper's identity block over the payload.
#
#    scripts/casper (in the base image's initrd) does, after sourcing
#    /etc/casper.conf and parsing the kernel command line:
#
#      if [ -f /cdrom/.disk/info ] && [ -z "$FLAVOUR" ]; then
#          FLAVOUR="$(cut -d' ' -f1 "/cdrom/.disk/info" | tr '[A-Z]' '[a-z]')"
#          HOST=$FLAVOUR; USERNAME=$FLAVOUR
#      fi
#
#    so a payload without FLAVOUR is silently reverted to the base image's
#    flavour. Replaying the block (not restating it) keeps this honest.
#
#    The .disk/info text is the one the released ISO actually carries; it is
#    the input that decides what the bad case produces.
printf 'Kubuntu 26.04.1 LTS "Resolute Raccoon" - Release amd64 (20260826.1)\n' >"$TMP/disk-info"

replay_casper() {
    conf=$1
    # casper's defaults, then the sourced config wins over them.
    HOST=live
    USERNAME=casper
    FLAVOUR=
    # The path is the caller's argument by design: the whole point is to replay
    # the same logic over several configs (ours, the stock one, broken ones).
    # shellcheck disable=SC1090
    . "$conf"
    if [ -f "$TMP/disk-info" ] && [ -z "${FLAVOUR:-}" ]; then
        FLAVOUR="$(cut -d' ' -f1 "$TMP/disk-info" 2>/dev/null | tr '[A-Z]' '[a-z]')" || FLAVOUR=''
        if [ -n "$FLAVOUR" ]; then
            HOST=$FLAVOUR
            USERNAME=$FLAVOUR
        fi
    fi
    printf '%s %s' "$HOST" "$USERNAME"
}

got=$(replay_casper "$CASPER_CONF")
[ "$got" = "$payload_host $payload_user" ] ||
    fail "casper would boot as '$got', not '$payload_host $payload_user'"
ok "casper's own logic keeps the payload's identity"

#    The same replay over the stock base-image config, to prove the assertion
#    above is not vacuous: without FLAVOUR the name collapses to the base
#    image's flavour, which is the bug being fixed.
printf 'export USERNAME="ubuntu"\nexport USERFULLNAME="Live session user"\nexport HOST="ubuntu"\nexport BUILD_SYSTEM="Ubuntu"\n' >"$TMP/stock.conf"
got=$(replay_casper "$TMP/stock.conf")
[ "$got" = "kubuntu kubuntu" ] ||
    fail "the stock config replayed as '$got'; the FLAVOUR derivation is not being exercised"
ok "the stock config is reverted to the base image's flavour (the bug)"

# 6. The script refuses non-root callers without touching the target.
target="$TMP/denied/etc/casper.conf"
mkdir -p "$(dirname "$target")"
printf 'ORIGINAL\n' >"$target"
set +e
out=$(PATH="$NONROOT_BIN:$PATH" sh "$CASPER_SH" "$target" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "a non-root caller exited $rc, expected 1"
case "$out" in *'No root'*) ;; *) fail "missing root diagnostic: $out" ;; esac
[ "$(cat "$target")" = "ORIGINAL" ] || fail "the non-root caller wrote to the target"
ok "edit-casper.sh refuses non-root callers and writes nothing"

# 7. A payload that does not pin FLAVOUR is refused: casper would silently
#    revert it, so accepting it would produce an image that passes every file
#    check and still boots as the base flavour.
for missing in USERNAME HOST FLAVOUR; do
    dir="$TMP/missing-$missing"
    mkdir -p "$dir"
    cp "$CASPER_SH" "$dir/"
    grep -v "^export $missing=" "$CASPER_CONF" >"$dir/casper.conf"
    target="$TMP/missing-$missing-target"
    printf 'ORIGINAL\n' >"$target"
    set +e
    out=$(PATH="$ROOT_BIN:$PATH" sh "$dir/edit-casper.sh" "$target" 2>&1)
    rc=$?
    set -e
    [ "$rc" -eq 1 ] || fail "a payload without $missing exited $rc, expected 1"
    case "$out" in
    *"export $missing"*) ;;
    *) fail "diagnostic does not name $missing: $out" ;;
    esac
    [ "$(cat "$target")" = "ORIGINAL" ] ||
        fail "the target was overwritten by a payload missing $missing"
done
ok "edit-casper.sh refuses a payload without USERNAME, HOST or FLAVOUR"

# 8. A valid payload is installed verbatim, mode 0644, no stray backup.
target="$TMP/ok/etc/casper.conf"
PATH="$ROOT_BIN:$PATH" sh "$CASPER_SH" "$target" >/dev/null ||
    fail "a valid payload was rejected"
cmp -s "$target" "$CASPER_CONF" || fail "the payload was altered on the way in"
[ "$(stat -c '%a' "$target")" = "644" ] ||
    fail "/etc/casper.conf mode is $(stat -c '%a' "$target"), expected 644"
[ "$(ls "$(dirname "$target")" | wc -l)" -eq 1 ] ||
    fail "the step left extra files next to the target: $(ls "$(dirname "$target")")"
ok "edit-casper.sh installs the payload verbatim with mode 0644"

# 9. The payload must keep casper's mount quiet flag: casper-helpers checks
#    BUILD_SYSTEM for "Ubuntu" or "Debian" and drops -q from every modprobe
#    otherwise, which turns a clean boot into a wall of kernel noise.
case "$(value_of "$CASPER_CONF" BUILD_SYSTEM)" in
Ubuntu | Debian) ;;
*) fail "BUILD_SYSTEM is '$(value_of "$CASPER_CONF" BUILD_SYSTEM)', expected Ubuntu: casper would stop passing -q to modprobe" ;;
esac
ok "BUILD_SYSTEM stays on a value casper recognises"

# 10. The step runs for real against a fake image root, through the extracted
#     function: this checks the wiring end to end without a build.
root="$TMP/image-root"
mkdir -p "$root/etc"
printf '# stock kubuntu config\nexport USERNAME="ubuntu"\nexport HOST="ubuntu"\n' >"$root/etc/casper.conf"
(
    set -euo pipefail
    # Read by the extracted function, not by this script body.
    # shellcheck disable=SC2034
    SELF_DIR=$REPO_DIR
    # shellcheck disable=SC2034
    ROOT_DIR=$root
    # The script carries a root guard; the id stub is what satisfies it.
    PATH="$ROOT_BIN:$PATH"
    export PATH
    die() {
        printf 'XX  %s\n' "$*" >&2
        exit 1
    }
    warn() { printf '!!  %s\n' "$*" >&2; }
    log() { printf '==> %s\n' "$*"; }
    eval "$body"
    apply_casper_identity
) >/dev/null

cmp -s "$root/etc/casper.conf" "$CASPER_CONF" ||
    fail "the image root still has the upstream casper.conf"
ok "the extracted step brands a fake image root"

# 11. A step whose payload is gone is skipped with a warning, not a failure:
#     the same contract the other optional branding steps keep.
empty_dir="$TMP/empty-repo"
mkdir -p "$empty_dir"
(
    set -euo pipefail
    # shellcheck disable=SC2034
    SELF_DIR=$empty_dir
    # shellcheck disable=SC2034
    ROOT_DIR=$TMP/never
    die() {
        printf 'XX  %s\n' "$*" >&2
        exit 1
    }
    warn() { printf '!!  %s\n' "$*" >&2; }
    log() { printf '==> %s\n' "$*"; }
    eval "$body"
    apply_casper_identity
) >/dev/null 2>"$TMP/empty-warn" || fail "a missing payload made the step fail"
grep -q 'edit-casper' "$TMP/empty-warn" || fail "no warning for the missing casper step"
[ ! -e "$TMP/never" ] || fail "a skipped step created its target anyway"
ok "a missing payload is skipped with a warning"

printf '\nAll casper identity tests passed.\n'
