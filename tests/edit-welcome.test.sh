#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Tests for edit-notification/edit-welcome.sh, the step that replaces the
# first page of the Welcome Center.
#
# The page it installs is QML shipped in this repository
# (edit-notification/plasma-welcome/01-Kzhento.qml), so this suite checks two
# different things, and both are failure modes that only show up on screen:
#
#   - the payload is valid QML: a syntax error here is a blank or missing page
#     at first login, not a build failure
#   - the payload says K-Zhento and no longer says Kubuntu, and it does not
#     still point at kubuntu.org
#   - the installer replaces the stock page in place and puts everything else
#     (the stock backup, the rendered wordmark) in extra-pages/kzhento/, so
#     that nothing is added to the set of files plasma-welcome loads as pages
#   - a re-run on an image built by the old script moves the strays out instead
#     of leaving them there, and a copy of the script that writes one of them
#     back beside the page fails instead of shipping it
#   - the fast find-based predicate used here agrees with the squashfs-based one
#     the two image gates enforce (tests/lib/welcome-pages.sh)
#   - a target without plasma-welcome is a skip, not a failure
#   - a second run does not overwrite the stock backup with our own page
#
# The "nothing is added" check is the one that regressed: plasma-welcome's
# App::distroPages() lists every QDir::Files entry in extra-pages with no name
# filter, and Qt decides how to parse a file by looking at it, not by its
# extension. A backup named *.qml.zhento-orig beside the page is therefore a
# second, unrebranded page in the tour, and kzhento-logo.png beside it is a
# page that fails to load. See tests/README.md.
#
# qmllint is used when present; it is what catches a typo in the QML, which is
# the one class of mistake no shell check would see.
#
# Usage: bash tests/edit-welcome.test.sh
#
# Environment:
#   LOGO_DIR   directory holding kzhento_transparent.png (default: <repo>/logo)

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$REPO_DIR/edit-notification/edit-welcome.sh"
PAGE="$REPO_DIR/edit-notification/plasma-welcome/01-Kzhento.qml"
LOGO_DIR=${LOGO_DIR:-"$REPO_DIR/logo"}

fail() {
    printf 'not ok - %s\n' "$*" >&2
    exit 1
}
ok() { printf 'ok - %s\n' "$*"; }

for f in "$SCRIPT" "$PAGE"; do
    [ -f "$f" ] || fail "missing input: $f"
done
[ -x "$SCRIPT" ] || fail "not executable: $SCRIPT"

if [ ! -f "$LOGO_DIR/kzhento_transparent.png" ]; then
    printf '..  no logo at %s; the artwork is downloaded, not committed\n' \
        "$LOGO_DIR/kzhento_transparent.png"
    printf '\nedit-welcome checks skipped\n'
    exit 0
fi
python3 -c 'import PIL' 2>/dev/null || {
    printf '..  Pillow is not installed\n'
    exit 0
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Mock id for the root guard.
ROOT_BIN="$TMP/root-bin"
NONROOT_BIN="$TMP/nonroot-bin"
mkdir -p "$ROOT_BIN" "$NONROOT_BIN"
printf '#!/bin/sh\necho 0\n' >"$ROOT_BIN/id"
printf '#!/bin/sh\necho 1000\n' >"$NONROOT_BIN/id"
chmod +x "$ROOT_BIN/id" "$NONROOT_BIN/id"

# top_level_files <extra-pages>: the entries plasma-welcome turns into pages.
# This mirrors App::distroPages()'s QDir::NoDotAndDotDot | QDir::Files, which
# lists every non-hidden entry that is not a directory - not a *.qml glob. The
# same predicate lives in tests/lib/welcome-pages.sh for the squashfs-based
# gates; section 5 cross-checks the two on a packed copy of this tree.
top_level_files() {
    find "$1" -mindepth 1 -maxdepth 1 ! -type d ! -name '.*' -printf '%f\n' | LC_ALL=C sort
}

# --- 1. The payload is valid QML. ---------------------------------------
#
# qmllint resolves the org.kde.plasma.welcome import from the host, which only
# exists where plasma-welcome is installed; on a runner without it the import
# fails for every QML file. So a clean parse is what is required, and a
# syntax error is what must not pass.
if command -v qmllint >/dev/null 2>&1; then
    out=$(qmllint "$PAGE" 2>&1) || true
    case "$out" in
    *"Expected token"* | *"expected token"* | *"Syntax error"* | *"syntax error"*)
        fail "the page payload does not parse: $out"
        ;;
    esac
    # Sanity-check that qmllint does report a broken file, so a silent pass on
    # this runner does not hide a real syntax error.
    printf 'import QtQuick\nItem { property int x: }\n' >"$TMP/broken.qml"
    broken=$(qmllint "$TMP/broken.qml" 2>&1 || true)
    [ -n "$broken" ] ||
        fail "qmllint reported nothing for a file that cannot parse; the check above is meaningless"
    ok "the page payload parses as QML (and qmllint is shown to report errors)"
else
    printf '..  qmllint not installed, skipping the QML parse check\n'
fi

# --- 2. The payload is rebranded. ---------------------------------------
grep -q 'K-Zhento' "$PAGE" || fail "the payload does not mention K-Zhento"
grep -q 'zitzhen.cn' "$PAGE" || fail "the payload does not link to zitzhen.cn"
if grep -qi 'kubuntu\.org' "$PAGE"; then
    fail "the payload still links to kubuntu.org"
fi
# The stock images are Kubuntu artwork; the page must not reference them any
# more, or the Kubuntu wordmark and Donate badge come back on screen.
for asset in kubuntu_tour.svg kubuntu_donate.svg; do
    if grep -q "$asset" "$PAGE"; then
        fail "the payload still draws the stock artwork: $asset"
    fi
done
ok "the payload is K-Zhento content with the stock artwork gone"

# The heading and the body are the two strings that were hard-coded in the stock
# page. They are what a user actually reads, so they are asserted by substring.
grep -q 'Welcome to K-Zhento' "$PAGE" || fail "the page heading was not rebranded"
grep -q 'K-Zhento is free software' "$PAGE" || fail "the page body was not rebranded"
ok "the heading and body text are the K-Zhento ones"

# The wordmark must be the file the installer writes. A path that drifts apart
# between the two is a blank slot on screen and nothing else in this suite sees
# it, because both files exist and both are individually valid.
page_logo=$(sed -n 's#.*source: *"\(/usr/share/plasma/plasma-welcome/extra-pages/[^"]*\)".*#\1#p' "$PAGE")
[ -n "$page_logo" ] || fail "the payload does not name a wordmark under extra-pages"
case "$page_logo" in
*/extra-pages/*/*) ;;
*)
    fail "the wordmark is $page_logo, which is a file beside the page: plasma-welcome would load it as a page"
    ;;
esac
ok "the payload draws its wordmark from a subdirectory of extra-pages, not beside the page"

# --- 3. The installer replaces the page. --------------------------------
make_root() {
    local root=$1
    mkdir -p "$root/usr/share/plasma/plasma-welcome/extra-pages"
    cat >"$root/usr/share/plasma/plasma-welcome/extra-pages/01-Kubuntu.qml" <<'QML'
GenericPage {
    heading: i18nc("@info:window", "Welcome to Kubuntu | Friendly Computing")
}
QML
}

root="$TMP/image"
make_root "$root"
PAGES="$root/usr/share/plasma/plasma-welcome/extra-pages"
EXTRA="$PAGES/kzhento"
PATH="$ROOT_BIN:$PATH" LOGO_DIR="$LOGO_DIR" sh "$SCRIPT" "$root" >"$TMP/log" 2>&1 ||
    fail "installer failed: $(cat "$TMP/log")"

[ -f "$PAGES/01-Kubuntu.qml" ] || fail "the page was not installed at its stock name"
grep -q 'Welcome to K-Zhento' "$PAGES/01-Kubuntu.qml" ||
    fail "the installed page is not the K-Zhento one"
[ -f "$EXTRA/01-Kubuntu.qml.zhento-orig" ] ||
    fail "the stock page was not kept as kzhento/01-Kubuntu.qml.zhento-orig"
grep -q 'Welcome to Kubuntu' "$EXTRA/01-Kubuntu.qml.zhento-orig" ||
    fail "the backup is not the stock page"
[ -f "$EXTRA/kzhento-logo.png" ] ||
    fail "the wordmark was not installed under extra-pages/kzhento/"
ok "installs the page in place, keeps the stock one and the wordmark in kzhento/"

# The regression this suite exists for: a file beside the page is a page. This
# is the same predicate plasma-welcome uses (every non-directory entry of
# extra-pages), not a *.qml glob, so a backup or a PNG fails it too.
listing=$(top_level_files "$PAGES")
[ "$listing" = "01-Kubuntu.qml" ] ||
    fail "extra-pages holds entries plasma-welcome would load as pages:
$listing"
ok "extra-pages holds exactly one loadable page, so no page is gained"

# The gates read the same directory out of a squashfs, with
# tests/lib/welcome-pages.sh. Cross-check the two predicates here, so the fast
# find-based assertion above cannot drift away from what verify-artifact.sh and
# release-iso-probe.sh actually enforce.
if command -v mksquashfs >/dev/null 2>&1 && command -v unsquashfs >/dev/null 2>&1; then
    # shellcheck source=tests/lib/welcome-pages.sh
    . "$REPO_DIR/tests/lib/welcome-pages.sh"
    mksquashfs "$root" "$TMP/image.sq" -noappend -no-progress -quiet -comp gzip >/dev/null
    packed=$(enumerate_welcome_pages "$TMP/image.sq")
    [ "$packed" = "$listing" ] ||
        fail "the squashfs gate sees [$packed] where find sees [$listing]"
    ok "the squashfs gate agrees: the enumerated page set is the one asserted above"
else
    printf '..  no squashfs tools, skipping the cross-check with the build gate\n'
fi

# The wordmark the page names is the one that was installed at that path.
[ -f "$root$page_logo" ] ||
    fail "the page draws $page_logo, but the installer did not write it"
ok "the wordmark the payload names exists after the install"

# The image is the logo, not a placeholder: it has ink and it is wide and flat
# (the stock page draws it at a fixed 5:1-ish aspect inside a row).
python3 - "$EXTRA/kzhento-logo.png" <<'PY' || exit 1
import sys
from PIL import Image

im = Image.open(sys.argv[1]).convert("RGBA")
w, h = im.size
problems = []
if w < 500:
    problems.append(f"only {w} px wide")
if not 2 <= w / h <= 5:
    problems.append(f"aspect ratio {w / h:.2f}, not the wordmark's")
ink = sum(1 for p in im.get_flattened_data() if p[3] > 200)
if ink < (w * h) // 50:
    problems.append(f"only {ink} opaque pixels")
if problems:
    print("  " + "; ".join(problems), file=sys.stderr)
    sys.exit(1)
print(f"ok - the wordmark is {w}x{h} with {ink} ink pixels")
PY
ok "the installed wordmark is the rendered logo"

# --- 4. An image built by the old script is repaired. -------------------
# 0.1.0-era builds left the backup and the wordmark next to the page. Re-running
# the installer must move them, because that is what an upgraded checkout does
# over an existing target - and if it only stopped writing new strays, the old
# ones would keep showing up as pages forever.
legacy="$TMP/legacy"
make_root "$legacy"
LEGACY_PAGES="$legacy/usr/share/plasma/plasma-welcome/extra-pages"
cp "$PAGE" "$LEGACY_PAGES/01-Kubuntu.qml"
printf 'GenericPage {\n    heading: "Welcome to Kubuntu | Friendly Computing"\n}\n' \
    >"$LEGACY_PAGES/01-Kubuntu.qml.zhento-orig"
printf '\211PNG\r\n\032\n' >"$LEGACY_PAGES/kzhento-logo.png"
PATH="$ROOT_BIN:$PATH" LOGO_DIR="$LOGO_DIR" sh "$SCRIPT" "$legacy" >"$TMP/log-legacy" 2>&1 ||
    fail "installer failed on an image with the old layout: $(cat "$TMP/log-legacy")"

listing=$(top_level_files "$LEGACY_PAGES")
[ "$listing" = "01-Kubuntu.qml" ] ||
    fail "the old layout was not cleaned up; still loadable:
$listing"
grep -q 'Welcome to Kubuntu' "$LEGACY_PAGES/kzhento/01-Kubuntu.qml.zhento-orig" ||
    fail "the stray backup was deleted instead of being kept as the backup"
ok "strays from the old layout are moved into kzhento/ and forgotten by the tour"

# A stray from a *different* step is not ours to remove: another flavour can
# ship pages of its own, and the installer must not widen its blast radius.
other="$TMP/other-pages"
make_root "$other"
OTHER_PAGES="$other/usr/share/plasma/plasma-welcome/extra-pages"
printf 'GenericPage {\n    heading: "Welcome to Somewhere Else"\n}\n' \
    >"$OTHER_PAGES/02-somewhere.qml"
PATH="$ROOT_BIN:$PATH" LOGO_DIR="$LOGO_DIR" sh "$SCRIPT" "$other" >"$TMP/log-other" 2>&1 ||
    fail "installer failed on a target with another page: $(cat "$TMP/log-other")"
[ -f "$OTHER_PAGES/02-somewhere.qml" ] ||
    fail "the installer removed a page that was not its own"
ok "another flavour's page in extra-pages is left alone"

# --- 5. Targets without plasma-welcome are skipped. ---------------------
bare="$TMP/bare"
mkdir -p "$bare/usr/share"
PATH="$ROOT_BIN:$PATH" LOGO_DIR="$LOGO_DIR" sh "$SCRIPT" "$bare" >"$TMP/log2" 2>&1 ||
    fail "a target without plasma-welcome failed instead of skipping"
grep -q 'skipping the Welcome Center page' "$TMP/log2" ||
    fail "the skip was not reported: $(cat "$TMP/log2")"
ok "a target without plasma-welcome is skipped with a reason"

# --- 6. A second run keeps the stock backup. ---------------------------
orig_sum=$(cksum "$EXTRA/01-Kubuntu.qml.zhento-orig")
PATH="$ROOT_BIN:$PATH" LOGO_DIR="$LOGO_DIR" sh "$SCRIPT" "$root" >/dev/null 2>&1 ||
    fail "the second run failed"
[ "$orig_sum" = "$(cksum "$EXTRA/01-Kubuntu.qml.zhento-orig")" ] ||
    fail "the stock backup was replaced by a later run"
grep -q 'Welcome to Kubuntu' "$EXTRA/01-Kubuntu.qml.zhento-orig" ||
    fail "the backup is no longer the stock page"
listing=$(top_level_files "$PAGES")
[ "$listing" = "01-Kubuntu.qml" ] ||
    fail "a second run left an extra loadable entry in $PAGES:
$listing"
ok "a second run keeps the stock page as the backup and adds no page"

# --- 7. The installer refuses to leave one of its own files beside the page.
# The guard is a backstop for a future edit to the install lines, so it is
# exercised by fault injection: a copy of the script that writes the wordmark
# one level too high must fail, rather than succeed and ship an extra page.
# The script resolves its payload and render.py relative to itself, so the
# faulted copy gets the same layout in a directory of its own.
faulted_repo="$TMP/faulted-repo"
mkdir -p "$faulted_repo/edit-notification" "$faulted_repo/edit-plymouth"
ln -s "$REPO_DIR/edit-notification/plasma-welcome" "$faulted_repo/edit-notification/plasma-welcome"
cp "$REPO_DIR/edit-plymouth/render.py" "$faulted_repo/edit-plymouth/render.py"
faulted_script="$faulted_repo/edit-notification/edit-welcome.sh"
sed 's#^install -m 0644 "$WORK/logo.png" "$LOGO"$#install -m 0644 "$WORK/logo.png" "$PAGES/kzhento-logo.png"#' \
    "$SCRIPT" >"$faulted_script"
grep -q 'install -m 0644 "$WORK/logo.png" "$PAGES/kzhento-logo.png"' "$faulted_script" ||
    fail "the fault injection did not rewrite the install line"
faulted_root="$TMP/faulted-root"
make_root "$faulted_root"
set +e
out=$(PATH="$ROOT_BIN:$PATH" LOGO_DIR="$LOGO_DIR" sh "$faulted_script" "$faulted_root" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] ||
    fail "a script that writes the wordmark beside the page exited $rc, expected 1"
case "$out" in
*'would load it as a page'*) ;;
*) fail "the stray guard did not name the file: $out" ;;
esac
ok "a wordmark written beside the page is refused instead of shipped"

# --- 8. A payload and installer that disagree are caught. ---------------
# The link between the two files is the wordmark path. Fault-inject a payload
# that names a sibling file (the pre-fix layout) and check the assertions above
# would reject it: this is what makes the "subdirectory" check meaningful
# rather than a restatement of the string that is there.
faulted="$TMP/faulted"
mkdir -p "$faulted"
sed 's#extra-pages/kzhento/kzhento-logo.png#extra-pages/kzhento-logo.png#' "$PAGE" \
    >"$faulted/01-Kzhento.qml"
faulted_logo=$(sed -n 's#.*source: *"\(/usr/share/plasma/plasma-welcome/extra-pages/[^"]*\)".*#\1#p' \
    "$faulted/01-Kzhento.qml")
case "$faulted_logo" in
*/extra-pages/*/*) fail "the fault injection did not produce a sibling path" ;;
*) ok "a payload naming a sibling wordmark is rejected by the same check" ;;
esac

# --- 9. Non-root callers are refused. ----------------------------------
before=$(find "$root" -type f | sort | xargs cksum 2>/dev/null | cksum)
set +e
out=$(PATH="$NONROOT_BIN:$PATH" LOGO_DIR="$LOGO_DIR" sh "$SCRIPT" "$root" 2>&1)
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "non-root call exited $rc, expected 1"
case "$out" in *'root is required'*) ;; *) fail "root guard missing: $out" ;; esac
[ "$before" = "$(find "$root" -type f | sort | xargs cksum 2>/dev/null | cksum)" ] ||
    fail "the script wrote files as a non-root caller"
ok "refuses to run without root, without writing anything"

printf '\nAll edit-welcome checks passed\n'
