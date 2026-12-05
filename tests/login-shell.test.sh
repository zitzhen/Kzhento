#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Tests for the login-shell defaults in edit-login-shell/:
#
#   - /etc/adduser.conf gets DSHELL=/bin/zsh appended, with the stock file's
#     own settings untouched, and re-running does not grow a duplicate
#   - an existing effective DSHELL= is rewritten in place, a commented-out
#     "#DSHELL=/bin/bash" is left to document the upstream default
#   - the Calamares users module gets shell: /bin/zsh, for users.conf and its
#     .oem variant, without touching sudoersGroup/defaultGroups/password rules
#   - a target with no "  shell:" key is reported and left alone
#   - both scripts refuse non-root callers and invalid payloads
#   - build.sh calls both steps from patch_layer, against $ROOT_DIR
#
# Why this file exists: /etc/default/useradd is pinned to /bin/zsh and every
# check of the image still passed, while live users got bash. useradd(8) reads
# /etc/default/useradd, adduser(8) reads /etc/adduser.conf, and Calamares reads
# its own users.conf key -- three tools, three files, and the image only had the
# first one right. A test that asserts one file cannot see that.
#
# The fixtures are the real stock files, cut down to the parts the scripts
# touch, so the assertions are about the parser and not about a mock format.
#
# Usage:
#   bash tests/login-shell.test.sh

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
ADDUSER_SH="$REPO_DIR/edit-login-shell/edit-adduser-conf.sh"
ADDUSER_CONF="$REPO_DIR/edit-login-shell/adduser.conf"
CALAMARES_SH="$REPO_DIR/edit-login-shell/edit-calamares-users.sh"
BUILD="$REPO_DIR/build.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

fail() {
    printf 'not ok - %s\n' "$*" >&2
    exit 1
}
ok() { printf 'ok - %s\n' "$*"; }

for f in "$ADDUSER_SH" "$ADDUSER_CONF" "$CALAMARES_SH" "$BUILD"; do
    [ -f "$f" ] || fail "missing input: $f"
done
for f in "$ADDUSER_SH" "$CALAMARES_SH"; do
    [ -x "$f" ] || fail "not executable: $f"
done

# Mock id so the root guard can be exercised without real privileges.
ROOT_BIN="$TMP/root-bin"
NONROOT_BIN="$TMP/nonroot-bin"
mkdir -p "$ROOT_BIN" "$NONROOT_BIN"
printf '#!/bin/sh\necho 0\n' >"$ROOT_BIN/id"
printf '#!/bin/sh\necho 1000\n' >"$NONROOT_BIN/id"
chmod +x "$ROOT_BIN/id" "$NONROOT_BIN/id"

# The stock /etc/adduser.conf, trimmed to the sections the scripts care about.
# DSHELL is present but commented out, exactly as Debian ships it.
make_adduser_conf() {
    cat >"$1" <<'EOF'
# /etc/adduser.conf: `adduser' configuration.
# See adduser(8) and adduser.conf(5) for full documentation.

# The login shell to be used for all new users.
# Default: DSHELL=/bin/bash
#DSHELL=/bin/bash

# The directory in which new home directories should  be  created.
# Default: DHOME=/home
# DHOME=/home

FIRST_SYSTEM_UID=100
LAST_SYSTEM_UID=999
FIRST_UID=1000
LAST_UID=59999

USERGROUPS=yes
EOF
}

# The stock Calamares users module, with the real nesting and the settings that
# must survive the rewrite.
make_users_conf() {
    cat >"$1" <<'EOF'
---
doAutologin: false
setRootPassword: false
sudoersGroup: sudo
defaultGroups:
    - adm
    - sudo
passwordRequirements:
    minLength: 8
allowWeakPasswords: false
# Explicitly set the shell instead of deferring to Calamares. We have a platform
# expectation derived from Ubuntu here.
user:
  shell: /bin/bash
  forbidden_names:
    - root
    - nginx
EOF
}

# 1. The payload only pins DSHELL, and does so with an effective assignment.
grep -qx 'DSHELL=/bin/zsh' "$ADDUSER_CONF" ||
    fail "edit-login-shell/adduser.conf does not set DSHELL=/bin/zsh"
ok "the payload pins DSHELL=/bin/zsh"

# 2. Appending keeps the stock file intact and makes DSHELL effective.
target="$TMP/appended.conf"
make_adduser_conf "$target"
before=$(wc -l <"$target")
PATH="$ROOT_BIN:$PATH" sh "$ADDUSER_SH" "$target" >/dev/null ||
    fail "the step failed on a stock adduser.conf"
grep -qx 'DSHELL=/bin/zsh' "$target" ||
    fail "DSHELL=/bin/zsh is not in effect after the step"
for kept in FIRST_SYSTEM_UID=100 FIRST_UID=1000 USERGROUPS=yes; do
    grep -qx "$kept" "$target" || fail "the stock setting $kept was lost"
done
[ "$(wc -l <"$target")" -gt "$before" ] ||
    fail "the step reported success but the file did not change"
# The commented-out upstream default must survive as documentation.
grep -qx '#DSHELL=/bin/bash' "$target" ||
    fail "the commented upstream default was removed instead of kept"
ok "the stock adduser.conf keeps its settings and gains DSHELL=/bin/zsh"

# 3. Re-running is idempotent: no second DSHELL= line, no growth.
after_first=$(wc -l <"$target")
PATH="$ROOT_BIN:$PATH" sh "$ADDUSER_SH" "$target" >/dev/null ||
    fail "the second run failed"
[ "$(grep -c '^DSHELL=' "$target")" -eq 1 ] ||
    fail "a second run left $(grep -c '^DSHELL=' "$target") DSHELL= lines, expected 1"
[ "$(wc -l <"$target")" -eq "$after_first" ] ||
    fail "a second run changed the file length: $after_first -> $(wc -l <"$target")"
ok "re-running does not duplicate the DSHELL line"

# 4. An effective DSHELL= from a future base image is rewritten, not appended to.
target="$TMP/effective.conf"
make_adduser_conf "$target"
printf 'DSHELL=/bin/bash\n' >>"$target"
PATH="$ROOT_BIN:$PATH" sh "$ADDUSER_SH" "$target" >/dev/null ||
    fail "the step failed when DSHELL was already effective"
[ "$(grep -c '^DSHELL=' "$target")" -eq 1 ] ||
    fail "an existing DSHELL= was appended to instead of replaced: $(grep -n '^DSHELL=' "$target")"
[ "$(sed -n 's/^DSHELL=//p' "$target")" = "/bin/zsh" ] ||
    fail "the effective DSHELL is '$(sed -n 's/^DSHELL=//p' "$target")'"
ok "an effective DSHELL= line is rewritten in place"

# 5. The Calamares module is rewritten, and nothing else in it moves.
modules="$TMP/modules"
mkdir -p "$modules"
make_users_conf "$modules/users.conf"
make_users_conf "$modules/users.conf.oem"
cp "$modules/users.conf" "$TMP/users.before"
cp "$modules/users.conf.oem" "$TMP/users.oem.before"

PATH="$ROOT_BIN:$PATH" sh "$CALAMARES_SH" "$modules" >/dev/null ||
    fail "the Calamares step failed"
for f in "$modules/users.conf" "$modules/users.conf.oem"; do
    [ "$(sed -n 's/^  shell:[[:space:]]*//p' "$f")" = "/bin/zsh" ] ||
        fail "$(basename "$f") still says shell: $(sed -n 's/^  shell:[[:space:]]*//p' "$f")"
done
# Exactly one line changed per file: the shell key.
diff_out=$(diff "$TMP/users.before" "$modules/users.conf" || true)
[ "$(printf '%s\n' "$diff_out" | grep -c '^[<>]')" -eq 2 ] ||
    fail "more than the shell line changed in users.conf:
$diff_out"
# Only the users module's own "user:" key may be rewritten. A *different*
# indentation of the same key name has to survive: the stock file has one
# "  shell:", but another section could grow one, and an unanchored sed would
# silently rewrite it too -- leaving valid YAML and only the unrelated setting
# changed, which no schema check would catch.
extra="$TMP/extra-key"
mkdir -p "$extra"
make_users_conf "$extra/users.conf"
printf 'environment:\n    shell: /bin/dash\n' >>"$extra/users.conf"
cp "$extra/users.conf" "$TMP/extra.before"
PATH="$ROOT_BIN:$PATH" sh "$CALAMARES_SH" "$extra" >/dev/null ||
    fail "the step failed on a module with a second shell key"
grep -qx '    shell: /bin/dash' "$extra/users.conf" ||
    fail "a differently-indented shell key was rewritten: $(grep -n 'shell:' "$extra/users.conf")"
[ "$(sed -n 's/^  shell:[[:space:]]*//p' "$extra/users.conf")" = "/bin/zsh" ] ||
    fail "the users module's own shell key was not rewritten"
ok "only the users module's own shell key is rewritten"

for kept in 'sudoersGroup: sudo' '    - adm' 'allowWeakPasswords: false' '  forbidden_names:'; do
    grep -qF "$kept" "$modules/users.conf" || fail "the stock setting '$kept' was lost"
done
ok "the Calamares module gets shell: /bin/zsh with every other key intact"

# 6. Re-running the Calamares step is idempotent.
PATH="$ROOT_BIN:$PATH" sh "$CALAMARES_SH" "$modules" >/dev/null ||
    fail "the second Calamares run failed"
diff "$TMP/users.before" "$modules/users.conf" >/dev/null && fail "the first run did not stick"
[ "$(grep -c '^  shell:' "$modules/users.conf")" -eq 1 ] ||
    fail "a second run duplicated the shell key"
ok "re-running the Calamares step is idempotent"

# 7. A module file without the shell key is reported and left byte-identical.
nokey="$TMP/nokey"
mkdir -p "$nokey"
printf -- '---\ndoAutologin: false\nuser:\n  forbidden_names:\n    - root\n' >"$nokey/users.conf"
cp "$nokey/users.conf" "$TMP/nokey.before"
out=$(PATH="$ROOT_BIN:$PATH" sh "$CALAMARES_SH" "$nokey" 2>&1) ||
    fail "a module without the shell key made the step fail"
cmp -s "$TMP/nokey.before" "$nokey/users.conf" ||
    fail "a module without the shell key was modified anyway"
case "$out" in
*"no '  shell:' key"*) ;;
*) fail "the missing-key path was not reported: $out" ;;
esac
ok "a module without the shell key is left alone and reported"

# 8. Both scripts refuse non-root callers without touching the target.
for script in "$ADDUSER_SH" "$CALAMARES_SH"; do
    if [ "$script" = "$ADDUSER_SH" ]; then
        t="$TMP/denied-adduser.conf"
        make_adduser_conf "$t"
    else
        mkdir -p "$TMP/denied-modules"
        t="$TMP/denied-modules"
        make_users_conf "$t/users.conf"
    fi
    if [ -f "$t" ]; then cp "$t" "$TMP/denied.before"; else cp "$t/users.conf" "$TMP/denied.before"; fi
    set +e
    out=$(PATH="$NONROOT_BIN:$PATH" sh "$script" "$t" 2>&1)
    rc=$?
    set -e
    [ "$rc" -eq 1 ] || fail "$(basename "$script") accepted a non-root caller (exit $rc)"
    case "$out" in *'No root'*) ;; *) fail "missing root diagnostic from $(basename "$script"): $out" ;; esac
    if [ -f "$t" ]; then
        cmp -s "$TMP/denied.before" "$t" || fail "$(basename "$script") wrote as non-root"
    else
        cmp -s "$TMP/denied.before" "$t/users.conf" || fail "$(basename "$script") wrote as non-root"
    fi
done
ok "both scripts refuse non-root callers and write nothing"

# 9. A payload that does not pin the shell is refused: otherwise the step would
#    report success while changing nothing.
guarded="$TMP/guarded-adduser"
mkdir -p "$guarded"
cp "$ADDUSER_SH" "$guarded/"
printf '# nothing here\n' >"$guarded/adduser.conf"
target="$TMP/guarded-target.conf"
make_adduser_conf "$target"
cp "$target" "$TMP/guarded.before"
set +e
out=$(PATH="$ROOT_BIN:$PATH" sh "$guarded/edit-adduser-conf.sh" "$target" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "a payload without DSHELL exited $rc, expected 1"
case "$out" in *'DSHELL=/bin/zsh missing'*) ;; *) fail "the payload diagnostic is missing: $out" ;; esac
cmp -s "$TMP/guarded.before" "$target" || fail "a bad payload still modified the target"
ok "a payload without DSHELL is refused"

# 10. build.sh wiring: both steps exist, are called from patch_layer, and the
#     call comes after the chroot's install-app run (which unpacks the
#     Calamares modules the second step edits).
extract_fn() {
    awk -v fn="$1" '
        $0 ~ "^" fn "\\(\\) \\{" { inside = 1 }
        inside { print }
        inside && /^\}/ { exit }
    ' "$BUILD"
}

body=$(extract_fn apply_login_shell_defaults)
[ -n "$body" ] || fail "build.sh has no apply_login_shell_defaults() function"
case "$body" in
*edit-login-shell/edit-adduser-conf.sh*) ;; *) fail "the step does not call edit-adduser-conf.sh" ;;
esac
case "$body" in
*edit-login-shell/edit-calamares-users.sh*) ;; *) fail "the step does not call edit-calamares-users.sh" ;;
esac
case "$body" in
*'$ROOT_DIR/etc/adduser.conf'*) ;; *) fail "the step does not target \$ROOT_DIR/etc/adduser.conf" ;;
esac
case "$body" in
*'$ROOT_DIR/etc/calamares/modules'*) ;; *) fail "the step does not target \$ROOT_DIR/etc/calamares/modules" ;;
esac
ok "the step calls both scripts on \$ROOT_DIR"

patch_body=$(extract_fn patch_layer)
case "$patch_body" in
*apply_login_shell_defaults*) ;; *) fail "patch_layer does not call apply_login_shell_defaults" ;;
esac
ok "patch_layer calls the step"

# The Calamares modules only exist after the chroot ran install-app scripts,
# which is inside patch_layer; the call must therefore come after it.
apps_line=$(printf '%s\n' "$patch_body" | awk '/--apps-only/ { print NR; exit }')
shell_line=$(printf '%s\n' "$patch_body" | awk '/apply_login_shell_defaults/ { print NR; exit }')
[ -n "$apps_line" ] || fail "cannot find the --apps-only chroot run in patch_layer"
[ -n "$shell_line" ] || fail "cannot find the apply_login_shell_defaults call in patch_layer"
[ "$shell_line" -gt "$apps_line" ] ||
    fail "apply_login_shell_defaults runs at line $shell_line, before the install-app chroot run at $apps_line: the Calamares modules would not exist yet"
ok "the step runs after install-app unpacked the Calamares modules"

# 11. The two steps and the payload are listed as build inputs, so a missing one
#     is reported rather than silently skipping the fix.
grep -q 'edit-login-shell/edit-adduser-conf.sh' "$BUILD" ||
    fail "edit-adduser-conf.sh is not listed as a build input"
grep -q 'edit-login-shell/edit-calamares-users.sh' "$BUILD" ||
    fail "edit-calamares-users.sh is not listed as a build input"
grep -q 'edit-login-shell/adduser.conf' "$BUILD" ||
    fail "adduser.conf is not listed as a build input"
ok "build.sh lists the step's inputs"

printf '\nAll login-shell tests passed.\n'
