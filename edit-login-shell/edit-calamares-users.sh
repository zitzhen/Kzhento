#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only
#
# Point Calamares' users module at /bin/zsh, so the account created during
# installation also gets the Kzhento login shell.
#
# /etc/calamares/modules/users.conf ships from calamares-settings-kubuntu with
#
#     user:
#       shell: /bin/bash
#
# and the comment above it says the value is set explicitly rather than left to
# Calamares, because Ubuntu expects bash. That overrides everything else for the
# installed system: /etc/default/useradd and /etc/adduser.conf only affect
# accounts created by the tools that read them, and the installer does not.
#
# The value is rewritten in place rather than the file being replaced: users.conf
# also carries sudoersGroup, defaultGroups, passwordRequirements and
# forbidden_names, which must keep the values the image ships. Both the current
# file and its .oem variant are handled when present.
#
# Usage:
#   sudo ./edit-calamares-users.sh                    # write /etc/calamares/modules/users.conf on this system
#   sudo ./edit-calamares-users.sh <dir or file>      # a modules dir, or one users.conf
#
# Missing files are not an error: an image without Calamares (or an older one
# without the .oem variant) still builds.

set -e

# switch to script dir, so a relative argument is still resolved sensibly
cd "$(dirname "$0")" || exit 1

# check users
if [ "$(id -u)" -ne 0 ]; then
    echo "No root! exit!" >&2
    exit 1
fi

# Target: an explicit file, an explicit directory, or the running system.
if [ -n "${1:-}" ]; then
    if [ -d "$1" ]; then
        modules_dir=$1
    else
        modules_dir=$(dirname "$1")
    fi
else
    modules_dir=/etc/calamares/modules
fi

[ -d "$modules_dir" ] || {
    echo "modules directory not found: $modules_dir, exiting" >&2
    exit 1
}

found=0
for name in users.conf users.conf.oem; do
    target="$modules_dir/$name"
    [ -f "$target" ] || continue
    found=1

    # The shell key is nested under "user:", so the rewrite is anchored to the
    # two-space indent Calamares' own config uses. A file without the key is
    # left untouched instead of being given a half-written section.
    if ! grep -qE '^  shell:[[:space:]]' "$target"; then
        echo "  $name has no '  shell:' key, leaving it alone" >&2
        continue
    fi

    tmp=$(mktemp "${target}.XXXXXX")
    sed 's|^  shell:[[:space:]].*|  shell: /bin/zsh|' "$target" >"$tmp"
    chmod 0644 "$tmp"
    mv -f "$tmp" "$target"

    got=$(sed -n 's/^  shell:[[:space:]]*//p' "$target" | tail -n 1)
    [ "$got" = "/bin/zsh" ] || {
        echo "$name still says shell: ${got}, exiting" >&2
        exit 1
    }
    echo "  $name -> shell: /bin/zsh"
done

[ "$found" -eq 1 ] || {
    echo "No users.conf under $modules_dir, exiting" >&2
    exit 1
}

echo "Done! Edit Calamares users module OK! -> $modules_dir (installed accounts use /bin/zsh)"
