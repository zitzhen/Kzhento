#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only
#
# Rebrand the SSH and console login welcome banner (MOTD, /etc/issue, and
# /etc/issue.net) for KzhenTo without hardcoding a version number.
#
# Why this file: /etc/update-motd.d/00-header sources /etc/lsb-release and
# prints "Welcome to Ubuntu 26.04.1 LTS (...)", while 10-help-text hardcodes
# Canonical/Ubuntu documentation and support URLs. Rewriting /etc/lsb-release
# would break Ubuntu tooling (such as add-apt-repository and PPA codename
# detection), so this step brands the login scripts and issue banners directly
# and leaves /etc/lsb-release untouched.
#
# What it changes inside <target root>:
#   - /etc/update-motd.d/00-header     prints "Welcome to KzhenTo (<os> <rel> <arch>)"
#   - /etc/update-motd.d/10-help-text  prints KzhenTo Website and Issues links
#   - /etc/update-motd.d/50-motd-news and 91-contract-ua-esm-status:
#     drops the executable bit when present so Ubuntu news / Pro notices do
#     not appear on login, and sets ENABLED=0 in /etc/default/motd-news when
#     present
#   - /etc/issue and /etc/issue.net    branded as "KzhenTo" (no version)
#   - /run/motd.dynamic                removed if stale so PAM regenerates it
#
# Usage:
#   sudo ./edit-motd.sh [target root]

set -e

die() {
    printf 'XX  %s\n' "$*" >&2
    exit 1
}
log() { printf '==> %s\n' "$*"; }

case "${1:-}" in
-h | --help)
    sed -n '6,27p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac

[ "$(id -u)" -eq 0 ] || die "root is required: sudo $0"

root=${1:-/}
root=$(cd "$root" && pwd) || die "Target not found: $1"
root=${root%/}
[ "$root" = "/" ] && root=''

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# write_file_if_changed <staged> <dest> <mode>: install <staged> to <dest>
# with <mode> only when missing or different, keeping reruns a no-op.
write_file_if_changed() {
    staged=$1
    dest=$2
    mode=$3

    install -d -m 0755 "$(dirname "$dest")"
    if [ -f "$dest" ] && cmp -s "$staged" "$dest"; then
        chmod "$mode" "$dest"
        return 0
    fi
    install -m "$mode" "$staged" "$dest"
}

MOTD_DIR="$root/etc/update-motd.d"
install -d -m 0755 "$MOTD_DIR"

# 1. Rebrand 00-header (no version number, leaves /etc/lsb-release untouched).
cat >"$WORK/00-header" <<'EOF'
#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# KzhenTo dynamic MOTD header.

printf "Welcome to KzhenTo (%s %s %s)\n" "$(uname -o)" "$(uname -r)" "$(uname -m)"
EOF
write_file_if_changed "$WORK/00-header" "$MOTD_DIR/00-header" 0755
log "  /etc/update-motd.d/00-header"

# 2. Rebrand 10-help-text with KzhenTo links.
cat >"$WORK/10-help-text" <<'EOF'
#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# KzhenTo dynamic MOTD help links.

printf "\n"
printf " * Website:        https://zitzhen.cn/\n"
printf " * Issues:         https://github.com/zitzhen/kzhenTo/issues\n"
EOF
write_file_if_changed "$WORK/10-help-text" "$MOTD_DIR/10-help-text" 0755
log "  /etc/update-motd.d/10-help-text"

# 3. Disable Ubuntu news and Ubuntu Pro ESM MOTD notices when present.
for script in 50-motd-news 91-contract-ua-esm-status; do
    if [ -f "$MOTD_DIR/$script" ] && [ -x "$MOTD_DIR/$script" ]; then
        chmod a-x "$MOTD_DIR/$script"
        log "  disabled /etc/update-motd.d/$script"
    fi
done

MOTD_NEWS_CONF="$root/etc/default/motd-news"
if [ -f "$MOTD_NEWS_CONF" ]; then
    awk '
        /^ENABLED=/ { print "ENABLED=0"; found = 1; next }
        { print }
        END { if (!found) print "ENABLED=0" }
    ' "$MOTD_NEWS_CONF" >"$WORK/motd-news"
    write_file_if_changed "$WORK/motd-news" "$MOTD_NEWS_CONF" 0644
    log "  disabled /etc/default/motd-news"
fi

# 4. Rebrand /etc/issue and /etc/issue.net (console and network login banners).
printf 'KzhenTo \\n \\l\n\n' >"$WORK/issue"
write_file_if_changed "$WORK/issue" "$root/etc/issue" 0644
log "  /etc/issue"

printf 'KzhenTo\n' >"$WORK/issue.net"
write_file_if_changed "$WORK/issue.net" "$root/etc/issue.net" 0644
log "  /etc/issue.net"

# 5. Drop any stale generated dynamic MOTD so PAM rebuilds it on next login.
if [ -f "$root/run/motd.dynamic" ]; then
    rm -f "$root/run/motd.dynamic"
    log "  removed stale /run/motd.dynamic"
fi

log "Done: login welcome banner branded for KzhenTo"
