#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Tests for edit-motd/edit-motd.sh, the step that rebrands the SSH and console
# login welcome banner (MOTD, /etc/issue, /etc/issue.net) for KzhenTo without
# hardcoding a version number or altering /etc/lsb-release.
#
# Usage: bash tests/motd.test.sh

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$REPO_DIR/edit-motd/edit-motd.sh"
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

make_root() {
    local root=$1
    rm -rf "$root"
    mkdir -p "$root/etc/update-motd.d" "$root/etc/default" "$root/run"

    cat >"$root/etc/lsb-release" <<'EOF'
DISTRIB_ID=Ubuntu
DISTRIB_RELEASE=26.04
DISTRIB_CODENAME=resolute
DISTRIB_DESCRIPTION="Ubuntu 26.04.1 LTS"
EOF
    printf 'Ubuntu 26.04.1 LTS \\n \\l\n\n' >"$root/etc/issue"
    printf 'Ubuntu 26.04.1 LTS\n' >"$root/etc/issue.net"
    printf 'Welcome to Ubuntu 26.04.1 LTS (GNU/Linux 7.0.0 x86_64)\n' >"$root/run/motd.dynamic"

    cat >"$root/etc/update-motd.d/00-header" <<'EOF'
#!/bin/sh
printf "Welcome to Ubuntu 26.04.1 LTS\n"
EOF
    cat >"$root/etc/update-motd.d/10-help-text" <<'EOF'
#!/bin/sh
printf "\n * Documentation:  https://docs.ubuntu.com\n"
EOF
    cat >"$root/etc/update-motd.d/50-motd-news" <<'EOF'
#!/bin/sh
echo "Ubuntu news"
EOF
    cat >"$root/etc/update-motd.d/91-contract-ua-esm-status" <<'EOF'
#!/bin/sh
echo "Ubuntu Pro"
EOF
    cat >"$root/etc/update-motd.d/98-reboot-required" <<'EOF'
#!/bin/sh
exit 0
EOF
    chmod 0755 "$root/etc/update-motd.d/"*

    cat >"$root/etc/default/motd-news" <<'EOF'
# Enable the dynamic motd news service
ENABLED=1
URLS="https://motd.ubuntu.com"
EOF
}

tree_hash() {
    find "$1" | LC_ALL=C sort | while read -r p; do
        if [ -f "$p" ]; then
            printf 'F %s %s ' "$p" "$(stat -c '%a' "$p")"
            sha256sum <"$p" | cut -d' ' -f1
        elif [ -L "$p" ]; then
            printf 'L %s %s\n' "$p" "$(readlink "$p")"
        else
            printf 'D %s\n' "$p"
        fi
    done | sha256sum | cut -d' ' -f1
}

# 1. Root guard refuses non-root callers without writing anything.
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

# 2. Missing target root fails loudly.
set +e
out=$(env "$AS_ROOT" sh "$SCRIPT" "$TMP/does-not-exist" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "missing target exited $rc, expected 1"
case "$out" in *'Target not found'*) ;; *) fail "missing target diagnostic absent: $out" ;; esac
[ ! -e "$TMP/does-not-exist" ] || fail "the script created a missing target"
ok "missing target root fails loudly"

# 3. Real run on a stock-like Ubuntu root.
root="$TMP/image"
make_root "$root"
lsb_before=$(sha256sum <"$root/etc/lsb-release" | cut -d' ' -f1)

out=$(env "$AS_ROOT" sh "$SCRIPT" "$root" 2>&1) || fail "edit-motd.sh failed: $out"
ok "edit-motd.sh runs on a stock-like tree"

# 3a. 00-header is executable and prints KzhenTo without Ubuntu or a version.
header="$root/etc/update-motd.d/00-header"
[ -x "$header" ] || fail "00-header is not executable"
header_out=$(sh "$header")
case "$header_out" in
'Welcome to KzhenTo ('*')') ;;
*) fail "unexpected 00-header output: $header_out" ;;
esac
case "$header_out" in
*Ubuntu* | *Kubuntu* | *26.04* | *0.1.0*)
    fail "00-header leaked Ubuntu or a version number: $header_out"
    ;;
esac
ok "00-header prints Welcome to KzhenTo without a version number"

# 3b. 10-help-text is executable and prints KzhenTo links only.
help_sh="$root/etc/update-motd.d/10-help-text"
[ -x "$help_sh" ] || fail "10-help-text is not executable"
help_out=$(sh "$help_sh")
case "$help_out" in
*'https://zitzhen.cn/'*) ;;
*) fail "10-help-text missing website URL: $help_out" ;;
esac
case "$help_out" in
*'https://github.com/zitzhen/kzhenTo/issues'*) ;;
*) fail "10-help-text missing issues URL: $help_out" ;;
esac
case "$help_out" in
*ubuntu.com* | *canonical.com*)
    fail "10-help-text still contains Ubuntu/Canonical URLs: $help_out"
    ;;
esac
ok "10-help-text prints KzhenTo links without Ubuntu/Canonical URLs"

# 3c. Ubuntu news / Pro MOTD scripts are disabled; unrelated scripts stay executable.
[ ! -x "$root/etc/update-motd.d/50-motd-news" ] ||
    fail "50-motd-news is still executable"
[ ! -x "$root/etc/update-motd.d/91-contract-ua-esm-status" ] ||
    fail "91-contract-ua-esm-status is still executable"
[ -x "$root/etc/update-motd.d/98-reboot-required" ] ||
    fail "unrelated 98-reboot-required lost its executable bit"
grep -qx 'ENABLED=0' "$root/etc/default/motd-news" ||
    fail "/etc/default/motd-news does not set ENABLED=0"
[ -z "$(find "$root/etc/update-motd.d" -name '*.zhento-orig' -o -name '*.bak.*')" ] ||
    fail "stray backup files left in /etc/update-motd.d"
ok "Ubuntu news and Pro MOTD scripts are disabled; unrelated scripts stay intact"

# 3d. /etc/issue and /etc/issue.net are branded without a version; /etc/lsb-release is untouched.
[ "$(cat "$root/etc/issue")" = 'KzhenTo \n \l' ] ||
    fail "unexpected /etc/issue: $(cat "$root/etc/issue")"
[ "$(cat "$root/etc/issue.net")" = 'KzhenTo' ] ||
    fail "unexpected /etc/issue.net: $(cat "$root/etc/issue.net")"
[ ! -e "$root/run/motd.dynamic" ] ||
    fail "stale /run/motd.dynamic was not removed"
[ "$lsb_before" = "$(sha256sum <"$root/etc/lsb-release" | cut -d' ' -f1)" ] ||
    fail "/etc/lsb-release was modified"
ok "/etc/issue and /etc/issue.net say KzhenTo; /etc/lsb-release stays untouched"

# 4. Idempotency: a second run changes nothing.
before=$(tree_hash "$root")
env "$AS_ROOT" sh "$SCRIPT" "$root" >"$TMP/log2" 2>&1 ||
    fail "second run failed: $(cat "$TMP/log2")"
[ "$before" = "$(tree_hash "$root")" ] || fail "second run changed the tree"
ok "a second run is a no-op (idempotent)"

# 5. build.sh wiring: preflight input, apply_motd() targeting $ROOT_DIR,
#    and called from patch_layer() after the chroot.
extract_fn() {
    awk -v fn="$1" '
        $0 ~ "^" fn "\\(\\) \\{" { inside = 1 }
        inside { print }
        inside && /^\}/ { exit }
    ' "$BUILD"
}

body=$(extract_fn apply_motd)
[ -n "$body" ] || fail "build.sh has no apply_motd() function"
case "$body" in
*edit-motd/edit-motd.sh*) ;;
*) fail "apply_motd does not call edit-motd/edit-motd.sh" ;;
esac
case "$body" in
*'"$ROOT_DIR"'*) ;;
*) fail "apply_motd does not target \$ROOT_DIR" ;;
esac
ok "apply_motd calls edit-motd/edit-motd.sh on \$ROOT_DIR"

patch_body=$(extract_fn patch_layer)
chroot_line=$(printf '%s\n' "$patch_body" | grep -n 'build.sh --apps-only' | head -1 | cut -d: -f1)
motd_line=$(printf '%s\n' "$patch_body" | grep -n 'apply_motd' | head -1 | cut -d: -f1)
[ -n "$chroot_line" ] || fail "patch_layer no longer runs the chroot step"
[ -n "$motd_line" ] || fail "patch_layer does not call apply_motd"
[ "$motd_line" -gt "$chroot_line" ] ||
    fail "apply_motd runs before the chroot"
ok "patch_layer calls apply_motd after the chroot"

grep -q 'edit-motd/edit-motd.sh' "$BUILD" ||
    fail "build.sh does not list edit-motd/edit-motd.sh in its preflight inputs"
ok "build.sh preflight list includes edit-motd/edit-motd.sh"

printf '\nmotd checks passed\n'
