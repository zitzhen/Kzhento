#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Tests for tests/lib/welcome-pages.sh, the shared "what would plasma-welcome
# load as a page" enumeration.
#
# Both gates (verify-artifact.sh, release-iso-probe.sh) run this one function, so
# its semantics are the semantics of the whole check. plasma-welcome's
# App::distroPages() is
#
#     QDir(extra-pages).entryList(QDir::NoDotAndDotDot | QDir::Files | QDir::Readable,
#                                 QDir::Name)
#
# so the cases that matter are:
#
#   - a plain file counts, whatever its name or extension (a *.qml.zhento-orig
#     backup and a *.png wordmark were both loaded as pages - the bug)
#   - a symlink to a file counts, and its name is the link's, not the target
#   - a directory does not count (plasma-welcome writes subdirectories there
#     itself), which is what makes extra-pages/kzhento/ a safe place
#   - a dot file does not count (no QDir::Hidden)
#   - a layer without extra-pages prints nothing and does not fail
#
# The fixture is a real squashfs, because a listing is what the function parses.
#
# Usage: bash tests/welcome-pages.test.sh

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
LIB="$REPO_DIR/tests/lib/welcome-pages.sh"

for c in mksquashfs unsquashfs awk sed grep; do
    command -v "$c" >/dev/null 2>&1 || {
        printf 'skip - missing command: %s\n' "$c" >&2
        exit 0
    }
done
[ -f "$LIB" ] || {
    printf 'XX  missing library: %s\n' "$LIB" >&2
    exit 1
}

# shellcheck source=tests/lib/welcome-pages.sh
. "$LIB"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

fail() {
    printf 'not ok - %s\n' "$*" >&2
    exit 1
}
ok() { printf 'ok - %s\n' "$*"; }

# pack <root> <out>: make a squashfs out of a root tree.
pack() {
    mksquashfs "$1" "$2" -noappend -no-progress -quiet -comp gzip >/dev/null
}

PAGES=usr/share/plasma/plasma-welcome/extra-pages

# --- 1. The stock layout: one page, nothing else ------------------------
root="$TMP/stock"
mkdir -p "$root/$PAGES"
printf 'GenericPage {}\n' >"$root/$PAGES/01-Kubuntu.qml"
pack "$root" "$TMP/stock.sq"
got=$(enumerate_welcome_pages "$TMP/stock.sq")
[ "$got" = "01-Kubuntu.qml" ] || fail "the stock layout enumerated as: $got"
ok "a single page enumerates as itself"

# --- 2. The regression: whatever the name, a file beside the page is a page
root="$TMP/strays"
mkdir -p "$root/$PAGES"
printf 'GenericPage {}\n' >"$root/$PAGES/01-Kubuntu.qml"
printf 'GenericPage {}\n' >"$root/$PAGES/01-Kubuntu.qml.zhento-orig"
printf '\211PNG\r\n\032\n' >"$root/$PAGES/kzhento-logo.png"
printf 'not qml at all\n' >"$root/$PAGES/README"
pack "$root" "$TMP/strays.sq"
got=$(enumerate_welcome_pages "$TMP/strays.sq")
expected=$(printf '01-Kubuntu.qml\n01-Kubuntu.qml.zhento-orig\nREADME\nkzhento-logo.png')
[ "$got" = "$expected" ] || fail "strays were not all enumerated:
$got"
ok "every file beside the page is enumerated, whatever its extension"

# --- 3. Subdirectories, dot files and symlinks --------------------------
root="$TMP/mixed"
mkdir -p "$root/$PAGES/kzhento" "$root/$PAGES/nested/再深一层"
printf 'GenericPage {}\n' >"$root/$PAGES/01-Kubuntu.qml"
printf 'GenericPage {}\n' >"$root/$PAGES/kzhento/01-Kubuntu.qml.zhento-orig"
printf '\211PNG\r\n\032\n' >"$root/$PAGES/kzhento/kzhento-logo.png"
printf 'GenericPage {}\n' >"$root/$PAGES/.hidden-page.qml"
printf 'GenericPage {}\n' >"$root/$PAGES/nested/02-deep.qml"
printf 'GenericPage {}\n' >"$root/$PAGES/nested/再深一层/03-deeper.qml"
printf 'GenericPage {}\n' >"$TMP/link-target.qml"
ln -s "$TMP/link-target.qml" "$root/$PAGES/04-link.qml"
pack "$root" "$TMP/mixed.sq"
got=$(enumerate_welcome_pages "$TMP/mixed.sq")
expected=$(printf '01-Kubuntu.qml\n04-link.qml')
[ "$got" = "$expected" ] || fail "the mixed layout enumerated as:
$got"
ok "subdirectories and dot files are not pages; a symlink is, under its own name"

# --- 4. A layer without extra-pages is empty, not an error --------------
root="$TMP/absent"
mkdir -p "$root/usr/share"
pack "$root" "$TMP/absent.sq"
got=$(enumerate_welcome_pages "$TMP/absent.sq") || fail "a missing extra-pages failed the enumeration"
[ -z "$got" ] || fail "a missing extra-pages enumerated as: $got"
ok "a layer without extra-pages enumerates as nothing, without failing"

printf '\nAll welcome-pages checks passed\n'
