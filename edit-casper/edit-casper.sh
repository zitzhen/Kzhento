#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only
#
# Write /etc/casper.conf so a live session identifies itself as Kzhento
# instead of inheriting the base image's flavour.
#
# Why this file and not /etc/hostname: casper rewrites /etc/hostname and
# /etc/hosts inside the live root *after* mounting the squashfs, using HOST
# and USERNAME from this config. Whatever the image ships in /etc/hostname is
# therefore invisible in a live session. Both are kept: /etc/hostname is what
# an installed system gets (the Calamares unpack copies it verbatim), this
# file is what the live USB shows.
#
# The payload is copied over the target without merging, the same way
# edit-etc-default-useradd.sh handles /etc/default/useradd.
#
# Usage:
#   sudo ./edit-casper.sh                    # write /etc/casper.conf on this system (or inside chroot)
#   sudo ./edit-casper.sh <target etc/casper.conf>
#                                            # e.g. an unpacked ISO tree's etc/casper.conf

set -e

# switch to script dir, so the relative casper.conf path always works
cd "$(dirname "$0")" || exit 1

# check users
if [ "$(id -u)" -ne 0 ]; then
    echo "No root! exit!" >&2
    exit 1
fi

if [ ! -f casper.conf ]; then
    echo "casper.conf not found, exiting" >&2
    exit 1
fi

# A payload that does not pin all three variables would be accepted by the
# copy and then silently ignored at boot: casper overrides HOST and USERNAME
# from /.disk/info whenever FLAVOUR is empty or missing. Refuse it here rather
# than ship an image that looks branded and is not.
value_of() {
    sed -n "s/^export $1=\"\(.*\)\"\$/\1/p" casper.conf | tail -n 1
}
for var in USERNAME HOST FLAVOUR; do
    if [ -z "$(value_of "$var")" ]; then
        echo "casper.conf does not set export $var=\"...\", refusing to overwrite the target" >&2
        exit 1
    fi
done

# Target: prefer the argument, otherwise write to the running system / chroot.
if [ -n "${1:-}" ]; then
    target=$1
else
    target=/etc/casper.conf
fi

dir=$(dirname "$target")
mkdir -p "$dir" || {
    echo "mkdir fail error!" >&2
    exit 1
}

# Keep /etc/casper.conf itself: mode 0644 and root:root, no execute bit.
cp -f casper.conf "$target" || {
    echo "copy fail error!" >&2
    exit 1
}
chmod 0644 "$target" || {
    echo "chmod fail error!" >&2
    exit 1
}

# cp -f onto an unwritable target can leave the old content behind, so read it
# back: never report a success the caller did not actually get.
if [ "$(sed -n 's/^export FLAVOUR="\(.*\)"$/\1/p' "$target" | tail -n 1)" = "" ]; then
    echo "replace $target did not take effect, exiting" >&2
    exit 1
fi

echo "Done! Edit /etc/casper.conf OK! -> $target (HOST=$(value_of HOST), USERNAME=$(value_of USERNAME), FLAVOUR=$(value_of FLAVOUR))"
