#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Tests for the hostname and /etc/hosts steps:
#
#   - both scripts refuse non-root callers without writing anything
#   - edit-hostname.sh validates the name against DNS label rules and refuses
#     an invalid payload instead of writing it into the image
#   - edit-hosts.sh refuses an empty payload, which would leave the target
#     without its localhost entries
#   - both write the repository payload to an explicit target, with a trailing
#     newline and without a stray backup file
#   - build.sh actually calls both steps, against $ROOT_DIR, from patch_layer
#
# The last one is the reason this file exists: the two payloads were committed
# without a caller, so a build silently kept the upstream values. Asserting the
# scripts in isolation would have passed the whole time.
#
# No real system files are touched: `id -u` is mocked and every target is a
# temporary directory. build.sh is not sourced (it runs main on load); the two
# functions are extracted by name so the test cannot drift from the
# implementation.
#
# Usage:
#   bash tests/hostname.test.sh

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
HOSTNAME_SH="$REPO_DIR/edit-hostname/edit-hostname.sh"
HOSTNAME_FILE="$REPO_DIR/edit-hostname/hostname"
HOSTS_SH="$REPO_DIR/edit-hosts/edit-hosts.sh"
HOSTS_FILE="$REPO_DIR/edit-hosts/hosts"
BUILD="$REPO_DIR/build.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

fail() {
    printf 'not ok - %s\n' "$*" >&2
    exit 1
}
ok() { printf 'ok - %s\n' "$*"; }

for f in "$HOSTNAME_SH" "$HOSTNAME_FILE" "$HOSTS_SH" "$HOSTS_FILE" "$BUILD"; do
    [ -f "$f" ] || fail "missing input: $f"
done
for f in "$HOSTNAME_SH" "$HOSTS_SH"; do
    [ -x "$f" ] || fail "not executable: $f"
done

# Mock id so the root guard can be exercised without real privileges.
ROOT_BIN="$TMP/root-bin"
NONROOT_BIN="$TMP/nonroot-bin"
mkdir -p "$ROOT_BIN" "$NONROOT_BIN"
printf '#!/bin/sh\necho 0\n' >"$ROOT_BIN/id"
printf '#!/bin/sh\necho 1000\n' >"$NONROOT_BIN/id"
chmod +x "$ROOT_BIN/id" "$NONROOT_BIN/id"

# The scripts read their payload from their own directory, so a payload variant
# is tested by running a copy of the script beside the payload it should read.
make_payload_dir() {
    local dir=$1 script=$2 name=$3
    mkdir -p "$dir"
    cp "$script" "$dir/"
    if [ -n "$name" ]; then
        printf '%s' "$name" >"$dir/hostname"
    fi
}

# 1. Non-root callers are rejected by both scripts without writing anything.
for script in "$HOSTNAME_SH" "$HOSTS_SH"; do
    target="$TMP/nonroot-$(basename "$script" .sh)/target"
    mkdir -p "$(dirname "$target")"
    printf 'KEEP\n' >"$target"
    set +e
    out=$(PATH="$NONROOT_BIN:$PATH" sh "$script" "$target" 2>&1)
    rc=$?
    set -e
    [ "$rc" -eq 1 ] || fail "$(basename "$script") as non-root exited $rc, expected 1"
    case "$out" in *'No root! exit!'*) ;; *) fail "root guard missing in $script: $out" ;; esac
    [ "$(cat "$target")" = "KEEP" ] || fail "$script overwrote its target as non-root"
done
ok "both scripts refuse non-root callers and write nothing"

# 2. The two payloads agree: whatever host /etc/hostname names must be the one
#    /etc/hosts resolves on 127.0.1.1. Renaming one without the other leaves a
#    live system that cannot resolve its own name, which is the bug this pair
#    exists to avoid.
payload_name=$(sed -n '1p' "$HOSTNAME_FILE" | tr -d '\r\n')
[ -n "$payload_name" ] || fail "edit-hostname/hostname is empty"
grep -qx "127.0.1.1 $payload_name" "$HOSTS_FILE" ||
    fail "edit-hosts/hosts has no '127.0.1.1 $payload_name' entry for the shipped hostname"
grep -qx '127.0.0.1 localhost' "$HOSTS_FILE" ||
    fail "edit-hosts/hosts has no 127.0.0.1 localhost entry"
ok "the payloads name the same host ($payload_name)"

# 3. A valid hostname is written with exactly one trailing newline, and no
#    backup file is left behind for a file the image never had.
target="$TMP/ok/etc/hostname"
PATH="$ROOT_BIN:$PATH" sh "$HOSTNAME_SH" "$target" >/dev/null
[ "$(cat "$target")" = "$payload_name" ] || fail "target does not hold the payload name"
[ "$(wc -c <"$target")" -eq 8 ] || fail "target is not 'kzhento\\n' ($(wc -c <"$target") bytes)"
[ -z "$(find "$TMP/ok" -name '*.bak.*')" ] || fail "a backup file was created"
ok "edit-hostname.sh writes the name with one trailing newline"

# 4. Invalid payloads are refused, and the target keeps its previous content.
#    Each case is a copy of the script beside the payload under test.
invalid_names="
-hyphen
trailing-
double--hyphen
under_score
dot.separated
space name
"
n=0
while IFS= read -r name; do
    [ -n "$name" ] || continue
    n=$((n + 1))
    dir="$TMP/invalid-$n"
    make_payload_dir "$dir" "$HOSTNAME_SH" "$name"
    target="$TMP/invalid-$n/etc/hostname"
    mkdir -p "$(dirname "$target")"
    printf 'ORIGINAL\n' >"$target"
    set +e
    out=$(PATH="$ROOT_BIN:$PATH" sh "$dir/edit-hostname.sh" "$target" 2>&1)
    rc=$?
    set -e
    [ "$rc" -eq 1 ] || fail "hostname '$name' exited $rc, expected 1"
    case "$out" in *'Invalid hostname'*) ;; *) fail "diagnostic missing for '$name': $out" ;; esac
    [ "$(cat "$target")" = "ORIGINAL" ] || fail "target was overwritten with '$name'"
done <<EOF
$invalid_names
EOF
ok "edit-hostname.sh refuses invalid names without touching the target"

# 5. Valid DNS labels that contain a hyphen are accepted: the first version of
#    the check rejected every name with a hyphen in it, not just a leading,
#    trailing or doubled one.
for name in my-host a-b-c kzhento; do
    dir="$TMP/valid-$name"
    make_payload_dir "$dir" "$HOSTNAME_SH" "$name"
    target="$dir/etc/hostname"
    PATH="$ROOT_BIN:$PATH" sh "$dir/edit-hostname.sh" "$target" >/dev/null ||
        fail "valid hostname '$name' was rejected"
    [ "$(cat "$target")" = "$name" ] || fail "target does not hold '$name'"
done
ok "edit-hostname.sh accepts names with single inner hyphens"

# 6. A missing or empty payload fails fast instead of emptying the target.
dir="$TMP/no-payload"
mkdir -p "$dir"
cp "$HOSTNAME_SH" "$dir/"
target="$TMP/no-payload-target"
printf 'ORIGINAL\n' >"$target"
set +e
out=$(PATH="$ROOT_BIN:$PATH" sh "$dir/edit-hostname.sh" "$target" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "a missing hostname payload exited $rc, expected 1"
case "$out" in *'hostname not found'*) ;; *) fail "missing-payload diagnostic missing: $out" ;; esac
[ "$(cat "$target")" = "ORIGINAL" ] || fail "target was overwritten without a payload"
ok "edit-hostname.sh fails fast when the payload is missing"

# 7. /etc/hosts is written verbatim, with a trailing newline and its localhost
#    entries intact.
target="$TMP/hosts/etc/hosts"
PATH="$ROOT_BIN:$PATH" sh "$HOSTS_SH" "$target" >/dev/null
cmp -s "$target" "$HOSTS_FILE" || fail "/etc/hosts payload was altered on the way in"
grep -qx '127.0.0.1 localhost' "$target" || fail "the localhost entry is missing"
grep -qx '127.0.1.1 kzhento' "$target" || fail "the 127.0.1.1 entry is missing"
[ "$(tail -c1 "$target" | od -An -c | tr -d ' ')" = '\n' ] ||
    fail "/etc/hosts has no trailing newline"
ok "edit-hosts.sh installs the payload verbatim"

# 8. An empty payload is refused: overwriting with it would leave the image
#    without localhost resolution.
dir="$TMP/empty-hosts"
mkdir -p "$dir"
cp "$HOSTS_SH" "$dir/"
: >"$dir/hosts"
target="$TMP/empty-hosts-target"
printf 'ORIGINAL\n' >"$target"
set +e
out=$(PATH="$ROOT_BIN:$PATH" sh "$dir/edit-hosts.sh" "$target" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "an empty hosts payload exited $rc, expected 1"
case "$out" in *'hosts is empty'*) ;; *) fail "empty-payload diagnostic missing: $out" ;; esac
[ "$(cat "$target")" = "ORIGINAL" ] || fail "target was emptied by an empty payload"
ok "edit-hosts.sh refuses an empty payload"

# 9. build.sh runs both steps, against $ROOT_DIR, inside patch_layer.
#    This is the regression the file is named for: without a caller the image
#    keeps the upstream values and every script test above still passes.
extract_fn() {
    awk -v fn="$1" '
        $0 ~ "^" fn "\\(\\) \\{" { inside = 1 }
        inside { print }
        inside && /^\}/ { exit }
    ' "$BUILD"
}

for fn in apply_hostname apply_hosts; do
    body=$(extract_fn "$fn")
    [ -n "$body" ] || fail "build.sh has no $fn() function"
done

hostname_body=$(extract_fn apply_hostname)
hosts_body=$(extract_fn apply_hosts)
case "$hostname_body" in
*edit-hostname/edit-hostname.sh*) ;; *) fail "apply_hostname does not call edit-hostname.sh" ;;
esac
case "$hostname_body" in
*'$ROOT_DIR/etc/hostname'*) ;; *) fail "apply_hostname does not target \$ROOT_DIR/etc/hostname" ;;
esac
case "$hosts_body" in
*edit-hosts/edit-hosts.sh*) ;; *) fail "apply_hosts does not call edit-hosts.sh" ;;
esac
case "$hosts_body" in
*'$ROOT_DIR/etc/hosts'*) ;; *) fail "apply_hosts does not target \$ROOT_DIR/etc/hosts" ;;
esac
ok "apply_hostname and apply_hosts call their scripts on \$ROOT_DIR"

# Both steps must be called from patch_layer, or the functions are dead code
# again. The calls are read from the body of patch_layer itself.
patch_body=$(extract_fn patch_layer)
case "$patch_body" in
*apply_hostname*) ;; *) fail "patch_layer does not call apply_hostname" ;;
esac
case "$patch_body" in
*apply_hosts*) ;; *) fail "patch_layer does not call apply_hosts" ;;
esac
ok "patch_layer calls both steps"

# 10. The steps run for real against a fake image root, through the extracted
#     functions: this checks the wiring end to end without a build.
root="$TMP/image-root"
mkdir -p "$root/etc"
printf 'localhost.localdomain\n' >"$root/etc/hostname"
: >"$root/etc/hosts"
(
    set -euo pipefail
    # Read by the extracted functions, not by this script body.
    # shellcheck disable=SC2034
    SELF_DIR=$REPO_DIR
    # shellcheck disable=SC2034
    ROOT_DIR=$root
    # The scripts carry a root guard; the id stub is what satisfies it.
    PATH="$ROOT_BIN:$PATH"
    export PATH
    die() {
        printf 'XX  %s\n' "$*" >&2
        exit 1
    }
    warn() { printf '!!  %s\n' "$*" >&2; }
    log() { printf '==> %s\n' "$*"; }
    eval "$hostname_body"
    eval "$hosts_body"
    apply_hostname
    apply_hosts
) >/dev/null

[ "$(cat "$root/etc/hostname")" = "$payload_name" ] ||
    fail "the image root still has the upstream hostname: $(cat "$root/etc/hostname")"
cmp -s "$root/etc/hosts" "$HOSTS_FILE" || fail "the image root's /etc/hosts was not replaced"
ok "the extracted steps brand a fake image root"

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
    eval "$hostname_body"
    eval "$hosts_body"
    apply_hostname
    apply_hosts
) >/dev/null 2>"$TMP/empty-warn" || fail "a missing payload made the step fail"
grep -q 'edit-hostname' "$TMP/empty-warn" || fail "no warning for the missing hostname step"
grep -q 'edit-hosts' "$TMP/empty-warn" || fail "no warning for the missing hosts step"
[ ! -e "$TMP/never" ] || fail "a skipped step created its target anyway"
ok "a missing payload is skipped with a warning"

printf '\nAll hostname tests passed.\n'
