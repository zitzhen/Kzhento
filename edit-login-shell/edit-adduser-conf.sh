#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only
#
# Append DSHELL=/bin/zsh to /etc/adduser.conf so accounts created by adduser(8)
# get zsh instead of Debian's built-in /bin/bash default.
#
# This is the adduser counterpart of edit-etc-default-useradd.sh, which pins
# /etc/default/useradd. Both are needed because the two tools read different
# files:
#
#   useradd(8)  <- /etc/default/useradd   (SHELL=)
#   adduser(8)  <- /etc/adduser.conf      (DSHELL=)
#
# The live session is created by user-setup, which prefers adduser whenever
# /usr/sbin/adduser exists. Pinning only /etc/default/useradd therefore left
# every live user on bash while /etc/skel/.zshrc sat unread in their home.
#
# The stock file is appended to, not replaced: it carries UID/GID ranges, the
# home directory rules and USERGROUPS, all of which must survive. adduser reads
# the file top to bottom and the last assignment wins.
#
# Re-running is safe: an existing DSHELL= line is rewritten in place instead of
# appending a second one, so the file cannot grow a duplicate on every build.
#
# Usage:
#   sudo ./edit-adduser-conf.sh                    # write /etc/adduser.conf on this system (or inside chroot)
#   sudo ./edit-adduser-conf.sh <target etc/adduser.conf>
#                                                  # e.g. an unpacked ISO tree's etc/adduser.conf

set -e

# switch to script dir, so the relative adduser.conf path always works
cd "$(dirname "$0")" || exit 1

# check users
if [ "$(id -u)" -ne 0 ]; then
    echo "No root! exit!" >&2
    exit 1
fi

if [ ! -f adduser.conf ]; then
    echo "adduser.conf not found, exiting" >&2
    exit 1
fi

# The payload must actually pin the shell: an empty fragment would "succeed"
# while changing nothing, which is the failure mode this step exists to fix.
wanted=$(sed -n 's/^DSHELL=//p' adduser.conf | tail -n 1)
[ "$wanted" = "/bin/zsh" ] || {
    echo "DSHELL=/bin/zsh missing from adduser.conf, refusing to touch the target" >&2
    exit 1
}

# Target: prefer the argument, otherwise write to the running system / chroot.
if [ -n "${1:-}" ]; then
    target=$1
else
    target=/etc/adduser.conf
fi

if [ ! -f "$target" ]; then
    echo "target not found: $target, exiting" >&2
    exit 1
fi

# Rewrite the effective DSHELL line when there is one; otherwise append.
# A commented-out "#DSHELL=/bin/bash" is left alone: adduser skips comments, so
# it documents the upstream default rather than overriding anything.
tmp=$(mktemp "${target}.XXXXXX")
trap 'rm -f "$tmp"' EXIT HUP INT TERM

if grep -q '^[[:space:]]*DSHELL=' "$target"; then
    sed 's|^[[:space:]]*DSHELL=.*|DSHELL=/bin/zsh|' "$target" >"$tmp"
else
    # Guarantee the append starts on its own line even if the file ended
    # without a trailing newline.
    cat "$target" >"$tmp"
    [ -s "$tmp" ] && [ "$(tail -c 1 "$tmp" | od -An -c | tr -d ' ')" != '\n' ] &&
        printf '\n' >>"$tmp"
    cat adduser.conf >>"$tmp"
fi

chmod 0644 "$tmp" || {
    echo "chmod fail error!" >&2
    exit 1
}
mv -f "$tmp" "$target" || {
    echo "write fail error!" >&2
    exit 1
}
trap - EXIT HUP INT TERM

# Read the result back: replacing a file can fail in ways mv does not report,
# and never claim a success the caller did not actually get.
effective=$(sed -n 's/^[[:space:]]*DSHELL=//p' "$target" | tail -n 1)
[ "$effective" = "/bin/zsh" ] || {
    echo "DSHELL in $target is '${effective}', expected /bin/zsh" >&2
    exit 1
}

echo "Done! Edit adduser.conf OK! -> $target (DSHELL=$effective)"
