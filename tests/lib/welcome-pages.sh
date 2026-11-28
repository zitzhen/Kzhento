# shellcheck shell=sh
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Enumerate the files plasma-welcome would load as pages, straight out of a
# squashfs layer. Shared by tests/verify-artifact.sh (the build gate) and
# tests/release-iso-probe.sh (the release audit), so the two cannot disagree
# about what counts as a page.
#
# Why this exists: plasma-welcome's App::distroPages() lists
#
#     QDir(extra-pages).entryList(QDir::NoDotAndDotDot | QDir::Files | QDir::Readable,
#                                 QDir::Name)
#
# and Main.qml pushes every entry through Qt.createComponent(). There is no name
# filter and no extension check: a file is a page if it is a non-hidden regular
# file (or a symlink to one) directly in extra-pages/, whatever it is called and
# whatever it contains. Qt then picks the parser by content, so a QML page named
# `*.qml.zhento-orig` loads as a page and a PNG loads as a page that errors out.
# That is how a rollback backup and a wordmark installed beside the page became
# two extra entries at the end of the first-login tour.
#
# Usage:
#   . tests/lib/welcome-pages.sh
#   enumerate_welcome_pages <squashfs> [<extra-pages path in the layer>]
#
# Prints one name per line, sorted, names only (no directory, no symlink
# target). A layer without extra-pages prints nothing and succeeds: the caller
# decides whether that is a stock image or a broken one.

# enumerate_welcome_pages <squashfs> [<dir>]
enumerate_welcome_pages() {
    _ewp_sfs=$1
    _ewp_dir=${2:-usr/share/plasma/plasma-welcome/extra-pages}

    unsquashfs -lls "$_ewp_sfs" "/$_ewp_dir" 2>/dev/null |
        awk -v d="squashfs-root/${_ewp_dir}/" '
            {
                # A symlink is listed as "name -> target": the target is not
                # the name, and a symlink to a file is still a QDir::Files entry.
                line = $0
                sub(/ -> .*$/, "", line)
                p = index(line, d)
                if (p == 0 || (p > 1 && substr(line, p - 1, 1) != " ")) next
                name = substr(line, p + length(d))
                # Directories are not files, and QDir::Files without
                # QDir::Hidden does not list dot files.
                if (name ~ /\// || name ~ /^\./ || substr(line, 1, 1) == "d") next
                print name
            }' | LC_ALL=C sort
}
