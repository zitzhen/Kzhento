#!/usr/bin/env bash
# Copyright (C) 2026 ZIT STUDIO
# SPDX-License-Identifier: AGPL-3.0-only
#
# Post-build smoke checks: verify the ISO is bootable-by-design and contains
# the expected branding / preinstalled tools, without booting it or unpacking
# the full 6.5G rootfs. Usage:
#   bash tests/verify-artifact.sh <iso> <version>

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
ISO=${1:-}
VERSION=${2:-}

# shellcheck source=tests/lib/welcome-pages.sh
. "$REPO_DIR/tests/lib/welcome-pages.sh"

die() {
    printf 'XX  %s\n' "$*" >&2
    exit 1
}
ok() { printf 'ok  %s\n' "$*"; }

[ -n "$ISO" ] || die "Usage: bash tests/verify-artifact.sh <iso> <version>"
[ -n "$VERSION" ] || die "Usage: bash tests/verify-artifact.sh <iso> <version>"
[ -f "$ISO" ] || die "ISO not found: $ISO"

for c in xorriso unsquashfs md5sum sha256sum cmp cpio python3 awk sed grep; do
    command -v "$c" >/dev/null 2>&1 || die "Missing command: $c"
done

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# 1. External checksum (produced by the build workflow), if present.
if [ -f "${ISO}.sha256" ]; then
    (cd "$(dirname "$ISO")" && sha256sum -c "$(basename "$ISO").sha256") ||
        die "ISO sha256 check failed"
    ok "ISO sha256 checksum"
else
    printf '..  no %s, skipping external checksum\n' "${ISO}.sha256"
fi

# 2. Volume label (same 32-char truncation rule as build.sh) and UEFI catalog.
LABEL="Kzhento ${VERSION} amd64"
[ "${#LABEL}" -le 32 ] || LABEL=${LABEL:0:32}
actual_label=$(xorriso -indev "$ISO" -pvd_info 2>/dev/null | sed -n 's/^Volume Id *: *//p')
[ "$actual_label" = "$LABEL" ] || die "Volume label mismatch: expected '$LABEL', got '$actual_label'"
ok "volume label: $actual_label"

torito=$(LC_ALL=C xorriso -indev "$ISO" -report_el_torito as_mkisofs 2>/dev/null)
case "$torito" in
*appended_partition_2* | *efi* | *EFI*) ;;
*) die "No UEFI/EFI boot entry found in El Torito report: $torito" ;;
esac
ok "UEFI boot catalog entry"

# 3. Extract only the small ISO-tree files needed for assertions.
extract_iso() {
    xorriso -osirrox on:auto_chmod_on -indev "$ISO" -extract "$1" "$2" >/dev/null 2>&1 ||
        die "Cannot extract $1 from ISO"
}

# unpack_initramfs <file> <dir>: expand every cpio segment of an initramfs.
# `cpio -id` alone stops at the first TRAILER!!!, so an archive with microcode
# segments in front of the root tree unpacks to just the microcode. Segments may
# be uncompressed cpio or compressed; later entries win, as they do in the kernel.
unpack_initramfs() {
    local file=$1 dir=$2
    rm -rf "$dir"
    mkdir -p "$dir"
    python3 - "$file" "$dir" <<'PY' || return 1
import subprocess
import sys

path, dest = sys.argv[1], sys.argv[2]
data = open(path, 'rb').read()
pos = 0
found = 0

while pos < len(data):
    while pos < len(data) and data[pos] == 0:
        pos += 1
    if pos >= len(data):
        break
    magic = data[pos:pos + 4]
    if magic == b'\x28\xb5\x2f\xfd':
        raw = subprocess.run(['zstd', '-dc'], input=data[pos:],
                             capture_output=True).stdout
        pos = len(data)
    elif magic[:2] == b'\x1f\x8b':
        raw = subprocess.run(['gzip', '-dc'], input=data[pos:],
                             capture_output=True).stdout
        pos = len(data)
    elif data[pos:pos + 6] in (b'070701', b'070702'):
        i = pos
        while i < len(data) and data[i:i + 6] in (b'070701', b'070702'):
            hdr = data[i:i + 110]
            nsize = int(hdr[94:102], 16)
            fsize = int(hdr[54:62], 16)
            name = data[i + 110:i + 110 + nsize - 1]
            i += 110 + nsize
            i = (i + 3) & ~3
            i += fsize
            i = (i + 3) & ~3
            if name == b'TRAILER!!!':
                break
        raw = data[pos:i]
        pos = i
    else:
        break
    subprocess.run(['cpio', '-idm', '--quiet', '-D', dest], input=raw,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    found += 1

if not found:
    raise SystemExit('no initramfs segment found')
PY
}
extract_iso /boot/grub/grub.cfg "$TMP/grub.cfg"
extract_iso /md5sum.txt "$TMP/md5sum.txt"

# 3a. Layered ISOs describe the default squashfs in casper/install-sources.yaml;
# Kubuntu 26.04.1 uses the classic single casper/filesystem.squashfs instead.
xorriso -osirrox on:auto_chmod_on -indev "$ISO" \
    -extract /casper/install-sources.yaml "$TMP/install-sources.yaml" >/dev/null 2>&1 || true
if [ -s "$TMP/install-sources.yaml" ]; then
    layer=$(awk '
        /^- default: true/  { def = 1; next }
        /^- default: false/ { def = 0; next }
        def && /^  path: /  { sub(/^  path: /, ""); print; exit }
    ' "$TMP/install-sources.yaml")
    [ -n "$layer" ] || die "Cannot find default layer in casper/install-sources.yaml"
    manifest_pairs=("casper/install-sources.yaml:$TMP/install-sources.yaml")
    ok "layered ISO: detected $layer from install-sources.yaml"
else
    layer="filesystem.squashfs"
    manifest_pairs=("casper/filesystem.squashfs:$TMP/filesystem.squashfs")
    ok "classic ISO: using casper/filesystem.squashfs"
fi
extract_iso "/casper/$layer" "$TMP/$layer"

# 4. GRUB menu must be the one shipped in this repository.
cmp -s "$TMP/grub.cfg" "$REPO_DIR/edit-grub/grub.cfg" ||
    die "boot/grub/grub.cfg differs from edit-grub/grub.cfg"
ok "GRUB menu matches repository config"

# 5. Rebuild hash for a few extracted files from the ISO's own manifest.
for pair in "boot/grub/grub.cfg:$TMP/grub.cfg" "${manifest_pairs[@]}"; do
    iso_path=${pair%%:*}
    local_file=${pair#*:}
    expected=$(awk -v p="./$iso_path" '$2 == p { print $1; exit }' "$TMP/md5sum.txt")
    [ -n "$expected" ] || die "md5sum.txt has no entry for ./$iso_path"
    actual=$(md5sum "$local_file" | awk '{print $1}')
    [ "$expected" = "$actual" ] || die "md5sum.txt mismatch for $iso_path: expected $expected, got $actual"
    ok "ISO md5sum.txt covers $iso_path"
done

# 6. Read the in-image os-release from the selected casper layer.
unsquashfs -cat "$TMP/$layer" /etc/os-release >"$TMP/os-release" 2>/dev/null ||
    die "Cannot read /etc/os-release from $layer"

cmp -s "$TMP/os-release" "$REPO_DIR/edit-os-release/os-release" ||
    die "/etc/os-release in ISO differs from edit-os-release/os-release"
image_version=$(sed -n 's/^VERSION_ID="\([^"]*\)"$/\1/p' "$TMP/os-release")
[ "$image_version" = "$VERSION" ] ||
    die "VERSION_ID in ISO is '$image_version', expected '$VERSION'"
ok "in-image os-release matches repository and version $VERSION"

# 7. Preinstalled tools and build-time residue. Use -cat as a cheap existence
#    probe: it succeeds for regular files and fails (rc=2) when absent.
for f in usr/bin/curl usr/bin/git usr/bin/zsh usr/bin/patchsplit \
    var/lib/snapd/seed/seed.yaml etc/systemd/system/zhento-install-snap.service; do
    unsquashfs -cat "$TMP/$layer" "/$f" >/dev/null 2>&1 ||
        die "Missing in image: /$f"
    ok "present in image: /$f"
done

for leftover in opt/zhento-build/build.sh usr/sbin/policy-rc.d; do
    if unsquashfs -cat "$TMP/$layer" "/$leftover" >/dev/null 2>&1; then
        die "Build residue found in image: /$leftover"
    fi
    ok "no build residue: /$leftover"
done

# 8. Login shell packaging: root and every regular account must end up on zsh,
#    before and after installation. Accounts are reported one per line so a
#    single offender (often just root) is not buried behind the others.
#    "nobody" (65534) is a system account and keeps its nologin shell.
unsquashfs -cat "$TMP/$layer" /etc/passwd >"$TMP/passwd" 2>/dev/null ||
    die "Cannot read /etc/passwd from $layer"
if ! awk -F: '
    NF != 7 { next }
    $3 == 65534 { next }
    $3 == 0 || $3 >= 1000 { n++; if ($7 != "/bin/zsh") { bad++; print "    " $1 " has " $7 } }
    END {
        if (n == 0) { print "    no account to check"; exit 1 }
        if (bad != 0) exit 1
    }
' "$TMP/passwd" >"$TMP/offenders" 2>&1; then
    cat "$TMP/offenders" >&2
    die "root or a regular account in the ISO does not use /bin/zsh"
fi
ok "root and every regular account use /bin/zsh"

unsquashfs -cat "$TMP/$layer" /etc/default/useradd >"$TMP/useradd" 2>/dev/null ||
    die "Missing in image: /etc/default/useradd"
grep -qx 'SHELL=/bin/zsh' "$TMP/useradd" ||
    die "/etc/default/useradd does not default new accounts to /bin/zsh"
ok "/etc/default/useradd gives new accounts /bin/zsh"

unsquashfs -cat "$TMP/$layer" /etc/skel/.zshrc >"$TMP/skel.zshrc" 2>/dev/null ||
    die "Missing in image: /etc/skel/.zshrc"
cmp -s "$TMP/skel.zshrc" "$REPO_DIR/edit-etc-default-useradd/.zshrc" ||
    die "/etc/skel/.zshrc in ISO differs from edit-etc-default-useradd/.zshrc"
ok "in-image /etc/skel/.zshrc matches the repository payload"

# 8c. The two account-creation paths that do not run during the build.
#
#     The checks above cover root and the accounts baked into the image, but
#     neither the live user nor the installed one exists yet: user-setup creates
#     the live account at boot and Calamares creates the installed one during
#     installation. They read different files than useradd(8) does --
#     /etc/adduser.conf (DSHELL) and the Calamares users module (user.shell) --
#     so pinning /etc/default/useradd alone left both on bash.
unsquashfs -cat "$TMP/$layer" /etc/adduser.conf >"$TMP/adduser.conf" 2>/dev/null ||
    die "Missing in image: /etc/adduser.conf"
[ "$(sed -n 's/^DSHELL=//p' "$TMP/adduser.conf" | tail -n 1)" = "/bin/zsh" ] ||
    die "/etc/adduser.conf does not set DSHELL=/bin/zsh: the live user would get bash"
ok "/etc/adduser.conf gives adduser-created accounts /bin/zsh"

unsquashfs -cat "$TMP/$layer" /etc/calamares/modules/users.conf >"$TMP/calamares-users" 2>/dev/null ||
    die "Missing in image: /etc/calamares/modules/users.conf"
[ "$(sed -n 's/^  shell:[[:space:]]*//p' "$TMP/calamares-users" | tail -n 1)" = "/bin/zsh" ] ||
    die "the Calamares users module does not set shell: /bin/zsh: installed accounts would get bash"
grep -q '^sudoersGroup:[[:space:]]' "$TMP/calamares-users" ||
    die "the Calamares users module lost its sudoersGroup setting"
ok "the Calamares users module gives installed accounts /bin/zsh"

# 8b. Hostname and hosts. The stock image ships an empty /etc/hosts and
#     /etc/hostname holding "localhost.localdomain", so "the file exists" is
#     not the check: both have to match the repository payloads, or the steps
#     did not run.
unsquashfs -cat "$TMP/$layer" /etc/hostname >"$TMP/hostname" 2>/dev/null ||
    die "Missing in image: /etc/hostname"
[ "$(sed -n '1p' "$TMP/hostname" | tr -d '\r\n')" = "kzhento" ] ||
    die "/etc/hostname in the ISO is '$(cat "$TMP/hostname")', not kzhento"
ok "/etc/hostname names kzhento"

unsquashfs -cat "$TMP/$layer" /etc/hosts >"$TMP/hosts" 2>/dev/null ||
    die "Missing in image: /etc/hosts"
cmp -s "$TMP/hosts" "$REPO_DIR/edit-hosts/hosts" ||
    die "/etc/hosts in the ISO differs from edit-hosts/hosts"
grep -qx '127.0.1.1 kzhento' "$TMP/hosts" ||
    die "/etc/hosts has no '127.0.1.1 kzhento' entry"
ok "in-image /etc/hosts matches the repository payload"

# 9. Branding surfaces that are not files under /etc: the boot splash, the
#    distro wordmark, the Welcome Center catalogues and the About page.
#
#    The artwork itself is generated from the logo at build time, so it is only
#    checked for being a PNG of the expected size; its content is the render's
#    business, and ../edit-plymouth/render.py is what is unit-checked.
unsquashfs -cat "$TMP/$layer" /usr/share/plymouth/themes/minimal/minimal.plymouth \
    >"$TMP/minimal.plymouth" 2>/dev/null ||
    die "Missing in image: /usr/share/plymouth/themes/minimal/minimal.plymouth"
grep -qx 'Name=Kzhento' "$TMP/minimal.plymouth" ||
    die "Boot theme is not named Kzhento"
grep -qx 'ImageDir=/usr/share/plymouth/themes/minimal' "$TMP/minimal.plymouth" ||
    die "Boot theme does not point its ImageDir at its own directory"
ok "boot theme installed: Kzhento (minimal)"

# The theme's own frames are animation-NN.png: the two-step module draws those,
# and edit-plymouth.sh installs the rendered mark under the name the theme file
# declares. throbber-*.png only exists in the stock "spinner" theme, whose own
# script consumes it, so it is checked there and nowhere else.
animation=$(sed -n 's/^AnimationFile=//p' "$TMP/minimal.plymouth")
case "$animation" in
animation-*.png) ;;
*) die "Boot theme does not declare an animation-NN.png frame: '${animation}'" ;;
esac
animation_dir=$(sed -n 's/^AnimationDir=//p' "$TMP/minimal.plymouth")
animation_dir=${animation_dir:-usr/share/plymouth/themes/minimal}
ok "boot theme declares its animation: $animation"

for f in usr/share/plymouth/themes/minimal/watermark.png \
    usr/share/plymouth/themes/spinner/watermark.png \
    usr/share/plymouth/themes/spinner/throbber-0001.png \
    "$animation_dir/$animation"; do
    unsquashfs -cat "$TMP/$layer" "/$f" >"$TMP/asset.png" 2>/dev/null ||
        die "Missing in image: /$f"
    [ "$(head -c 8 "$TMP/asset.png" | od -An -tx1 | tr -d ' \n')" = "89504e470d0a1a0a" ] ||
        die "Not a PNG: /$f"
    ok "present in image: /$f"
done

# The spinner watermark used to be a symlink to the Ubuntu wordmark; it must be
# a regular file now, or the boot screen follows whatever that pixmap becomes.
#
# Asking unsquashfs for one path still lists the leading directories of that
# path, so the entry has to be picked out by its exact name: the first line of
# the listing is a directory, not the file.
mode=$(unsquashfs -lls "$TMP/$layer" /usr/share/plymouth/themes/spinner/watermark.png 2>/dev/null |
    sed -n 's/^\([^ ]*\) [^ ]* *[0-9]* [0-9-]* [0-9:]* squashfs-root\(.*\)$/\1 \2/p' |
    awk '$2 == "/usr/share/plymouth/themes/spinner/watermark.png" { print $1; exit }')
case "$mode" in
-*) ok "spinner watermark.png is a regular file" ;;
l*) die "spinner watermark.png is still a symlink" ;;
"") die "spinner watermark.png is missing from the listing" ;;
*) die "spinner watermark.png is not a regular file (mode $mode)" ;;
esac

# /usr/share/pixmaps/ubuntu-logo-text-dark.png is replaced in place, with the
# upstream file kept next to it.
for f in usr/share/pixmaps/ubuntu-logo-text-dark.png \
    usr/share/pixmaps/ubuntu-logo-text-dark.png.zhento-orig; do
    unsquashfs -cat "$TMP/$layer" "/$f" >/dev/null 2>&1 ||
        die "Missing in image: /$f"
    ok "present in image: /$f"
done

# default.plymouth must resolve to the Kzhento theme, otherwise the theme is
# installed but never drawn.
#
# The alternative is a symlink, and "unsquashfs -cat" follows it: asking for the
# link returns the *contents* of the theme file it points at, never its target.
# The target only appears in the listing, so read the mode and link text from
# there. A real file or a dangling link must not pass either.
plink=$(unsquashfs -lls "$TMP/$layer" /etc/alternatives/default.plymouth 2>/dev/null |
    sed -n 's/^\([^ ]*\) [^ ]* *[0-9]* [0-9-]* [0-9:]* squashfs-root\(.*\)$/\1 \2/p' |
    awk '$2 == "/etc/alternatives/default.plymouth" { print $1, $NF; exit }')
case "$plink" in
"") die "default.plymouth is missing from the listing" ;;
l*) ;;
*) die "default.plymouth is not a symlink (mode ${plink%% *})" ;;
esac
applied=${plink#* }
case "$applied" in
*plymouth/themes/minimal/minimal.plymouth) ;;
*) die "default.plymouth does not point at the Kzhento theme: $applied" ;;
esac
# The link is relative and resolved inside the image, so the theme it names has
# to exist there: a target that reads right but is missing still boots stock.
unsquashfs -cat "$TMP/$layer" /usr/share/plymouth/themes/minimal/minimal.plymouth \
    >/dev/null 2>&1 ||
    die "default.plymouth points at $applied, which is missing from the image"
ok "default.plymouth selects the Kzhento theme ($applied)"

# Welcome Center strings. The catalogues live in their own locale directory;
# a zh_CN catalogue filed under en/ would never be read.
for lang in en zh_CN; do
    unsquashfs -cat "$TMP/$layer" "/usr/share/locale/$lang/LC_MESSAGES/kubuntu-notification-helper.mo" \
        >"$TMP/$lang.mo" 2>/dev/null ||
        die "Missing in image: /usr/share/locale/$lang/LC_MESSAGES/kubuntu-notification-helper.mo"
    LC_ALL=C grep -aq 'K-Zhento' "$TMP/$lang.mo" ||
        die "Welcome Center catalogue for $lang does not mention K-Zhento"
    ok "Welcome Center catalogue present and rebranded: $lang"
done

# The Welcome Center's own first page. The catalogue above only brands the
# notification that opens the window; the page itself is QML with the Kubuntu
# text and artwork written into it, so a build that stops at the catalogue shows
# a window titled K-Zhento containing Kubuntu's tour.
about_page=usr/share/plasma/plasma-welcome/extra-pages/01-Kubuntu.qml
unsquashfs -cat "$TMP/$layer" "/$about_page" >"$TMP/welcome-page.qml" 2>/dev/null ||
    die "Missing in image: /$about_page"
grep -q 'Welcome to K-Zhento' "$TMP/welcome-page.qml" ||
    die "The Welcome Center page heading is not K-Zhento"
if grep -qi 'kubuntu\.org' "$TMP/welcome-page.qml"; then
    die "The Welcome Center page still links to kubuntu.org"
fi
ok "Welcome Center page rebranded: /$about_page"

# It draws a wordmark from the image, so the page is only correct if that file is
# there too - a missing PNG is a blank slot, not a fallback.
welcome_logo=usr/share/plasma/plasma-welcome/extra-pages/kzhento/kzhento-logo.png
unsquashfs -cat "$TMP/$layer" "/$welcome_logo" >"$TMP/welcome-logo.png" 2>/dev/null ||
    die "Missing in image: /$welcome_logo"
[ "$(head -c 8 "$TMP/welcome-logo.png" | od -An -tx1 | tr -d ' \n')" = "89504e470d0a1a0a" ] ||
    die "The Welcome Center wordmark is not a PNG"
ok "Welcome Center wordmark present"

# The page is the only file in extra-pages that plasma-welcome loads as a page:
# App::distroPages() lists every QDir::Files entry there, with no name filter,
# and Qt parses a file by its content rather than its extension. The stock backup
# (kept for rollback, in kzhento/) and the wordmark therefore have to live in a
# subdirectory. When they were siblings, the tour showed the stock Kubuntu page
# again one click after ours, plus an error page for the PNG - a defect that is
# invisible to every check above, because all three files are individually valid.
welcome_dir=usr/share/plasma/plasma-welcome/extra-pages
pages=$(enumerate_welcome_pages "$TMP/$layer" "$welcome_dir")
[ "$pages" = "01-Kubuntu.qml" ] ||
    die "extra-pages holds entries plasma-welcome would load as pages: $(printf '%s' "$pages" | tr '\n' ' ') (only 01-Kubuntu.qml may be there)"
ok "exactly one Welcome Center page in the image"

# The backup still has to exist, or a bad plasma-welcome upgrade cannot be
# diffed against what it replaced and the change cannot be undone.
unsquashfs -cat "$TMP/$layer" \
    "/$welcome_dir/kzhento/01-Kubuntu.qml.zhento-orig" >/dev/null 2>&1 ||
    die "The stock Welcome Center page was not kept as /$welcome_dir/kzhento/01-Kubuntu.qml.zhento-orig"
ok "stock Welcome Center page kept as kzhento/*.zhento-orig"

# Wallpapers: the stock Kubuntu kpackages are removed and kept out by a dpkg
# path filter, and the default names a wallpaper that is actually installed.
# A removed default is a black desktop with no error, and it is invisible to
# every other check here.
for w in Kubuntu KubuntuBlack KubuntuLight; do
    # -cat follows symlinks and fails on a directory, so this asks "is the
    # kpackage still unpacked" without failing on a listing of a missing path.
    if unsquashfs -cat "$TMP/$layer" "/usr/share/wallpapers/$w/metadata.json" >/dev/null 2>&1; then
        die "The stock Kubuntu wallpaper is still in the image: /usr/share/wallpapers/$w"
    fi
done
unsquashfs -cat "$TMP/$layer" /etc/dpkg/dpkg.cfg.d/zhento-wallpapers >"$TMP/wallpaper-filter" 2>/dev/null ||
    die "Missing in image: /etc/dpkg/dpkg.cfg.d/zhento-wallpapers"
for w in Kubuntu KubuntuBlack KubuntuLight; do
    grep -qx "path-exclude=/usr/share/wallpapers/$w/\*" "$TMP/wallpaper-filter" ||
        die "The dpkg path filter does not exclude /usr/share/wallpapers/$w; a package upgrade would put it back"
done
ok "the stock Kubuntu wallpapers are removed and excluded from dpkg unpacks"

# The default has to name a kpackage that exists: the filter above deliberately
# leaves any other wallpaper alone, so the default must not be one of the three.
lf_default=$(unsquashfs -cat "$TMP/$layer" \
    /usr/share/plasma/look-and-feel/org.kubuntu.desktop/contents/defaults 2>/dev/null ||
    true)
default_image=$(printf '%s\n' "$lf_default" | sed -n 's/^Image=//p')
[ -n "$default_image" ] ||
    die "The Kubuntu look-and-feel defaults has no [Wallpaper] Image= entry"
case "$default_image" in
Kubuntu | KubuntuBlack | KubuntuLight)
    die "The default wallpaper is still the removed stock wallpaper: $default_image"
    ;;
esac
unsquashfs -cat "$TMP/$layer" "/usr/share/wallpapers/$default_image/metadata.json" >/dev/null 2>&1 ||
    die "The default wallpaper is not installed in the image: /usr/share/wallpapers/$default_image"
ok "the default wallpaper is an installed kpackage ($default_image)"

lock=$(unsquashfs -cat "$TMP/$layer" \
    /usr/share/kubuntu-default-settings/kf5-settings/kscreenlockerrc 2>/dev/null || true)
[ -n "$lock" ] || die "Missing in image: /usr/share/kubuntu-default-settings/kf5-settings/kscreenlockerrc"
lock_image=$(printf '%s\n' "$lock" | sed -n 's#^Image=file:///usr/share/wallpapers/##p')
case "${lock_image%%/*}" in
Kubuntu | KubuntuBlack | KubuntuLight)
    die "The lock screen still draws the removed stock wallpaper: $lock_image"
    ;;
esac
ok "the lock screen does not name a removed wallpaper"

# Login screen (SDDM): switched to the upstream Breeze theme, its
# theme.conf.user points at an installed wallpaper image (default: Path), and
# the stock Kubuntu SDDM themes are removed and excluded from dpkg unpacks.
unsquashfs -cat "$TMP/$layer" /etc/sddm.conf.d/kde_settings.conf >"$TMP/sddm-kde.conf" 2>/dev/null ||
    die "Missing in image: /etc/sddm.conf.d/kde_settings.conf"
grep -qx 'Current=breeze' "$TMP/sddm-kde.conf" ||
    die "/etc/sddm.conf.d/kde_settings.conf does not select Current=breeze"
ok "SDDM selects the upstream breeze theme"

unsquashfs -cat "$TMP/$layer" /usr/share/sddm/themes/breeze/theme.conf.user \
    >"$TMP/sddm-theme.conf.user" 2>/dev/null ||
    die "Missing in image: /usr/share/sddm/themes/breeze/theme.conf.user"
grep -qx 'type=image' "$TMP/sddm-theme.conf.user" ||
    die "breeze/theme.conf.user does not set type=image"
sddm_bg=$(sed -n 's/^background=//p' "$TMP/sddm-theme.conf.user" | tail -n 1)
[ -n "$sddm_bg" ] || die "breeze/theme.conf.user has no background= entry"
case "$sddm_bg" in
/usr/share/wallpapers/Kubuntu/* | /usr/share/wallpapers/KubuntuBlack/* | /usr/share/wallpapers/KubuntuLight/*)
    die "SDDM background still points at a removed Kubuntu wallpaper: $sddm_bg"
    ;;
/*) ;;
*) die "SDDM background is not an absolute in-image path: $sddm_bg" ;;
esac
unsquashfs -cat "$TMP/$layer" "$sddm_bg" >/dev/null 2>&1 ||
    die "SDDM background image does not exist in the image: $sddm_bg"
ok "SDDM breeze background resolves inside the image ($sddm_bg)"

for t in kubuntu kubuntu-light; do
    if unsquashfs -cat "$TMP/$layer" "/usr/share/sddm/themes/$t/theme.conf" >/dev/null 2>&1 ||
        unsquashfs -cat "$TMP/$layer" "/usr/share/sddm/themes/$t/metadata.desktop" >/dev/null 2>&1; then
        die "The stock Kubuntu SDDM theme is still installed: /usr/share/sddm/themes/$t"
    fi
done
unsquashfs -cat "$TMP/$layer" /etc/dpkg/dpkg.cfg.d/zhento-sddm >"$TMP/zhento-sddm" 2>/dev/null ||
    die "Missing in image: /etc/dpkg/dpkg.cfg.d/zhento-sddm"
for t in kubuntu kubuntu-light; do
    grep -qx "path-exclude=/usr/share/sddm/themes/$t/\*" "$TMP/zhento-sddm" ||
        die "The dpkg path filter does not exclude /usr/share/sddm/themes/$t/*"
done
ok "the stock Kubuntu SDDM themes are removed and excluded from dpkg unpacks"

unsquashfs -cat "$TMP/$layer" /etc/xdg/kcm-about-distrorc >"$TMP/kcm-about-distrorc" 2>/dev/null ||
    die "Missing in image: /etc/xdg/kcm-about-distrorc"
grep -qx 'Name=K-Zhento' "$TMP/kcm-about-distrorc" ||
    die "About this System name is not K-Zhento"
grep -qx 'LogoPath=start-here-kde' "$TMP/kcm-about-distrorc" ||
    die "About this System logo is not start-here-kde"
ok "About this System branded via /etc/xdg/kcm-about-distrorc"

# os-release LOGO= must agree with the icon the About page asks for.
grep -qx 'LOGO=start-here-kde' "$TMP/os-release" ||
    die "/etc/os-release does not set LOGO=start-here-kde"
ok "os-release LOGO matches the About page icon"

# The profile picture: /etc/skel/.face is what accountsservice's user template
# copies into every new account. A stock Kubuntu has that file too - it is the
# same gear drawing as the gallery's kubuntu-bug.png, re-encoded, so comparing
# the two byte for byte would never match and the check would either always pass
# or always fail. What the build guarantees instead is that the inherited
# picture and the gallery entry installed alongside it are the *same* file: both
# are written from one rendered PNG, so a build that updated one and not the
# other is a half-applied step.
unsquashfs -cat "$TMP/$layer" /etc/skel/.face >"$TMP/skel-face.png" 2>/dev/null ||
    die "Missing in image: /etc/skel/.face"
[ "$(head -c 8 "$TMP/skel-face.png" | od -An -tx1 | tr -d ' \n')" = "89504e470d0a1a0a" ] ||
    die "/etc/skel/.face is not a PNG"
python3 - "$TMP/skel-face.png" <<'PY' || die "/etc/skel/.face is not a 512 px square"
import struct
import sys

with open(sys.argv[1], "rb") as f:
    head = f.read(24)
width, height = struct.unpack(">II", head[16:24])
if (width, height) != (512, 512):
    sys.exit(f"{width}x{height}")
PY
unsquashfs -cat "$TMP/$layer" /usr/share/plasma/avatars/kzhento.png >"$TMP/gallery-face.png" 2>/dev/null ||
    die "Missing in image: /usr/share/plasma/avatars/kzhento.png"
cmp -s "$TMP/skel-face.png" "$TMP/gallery-face.png" ||
    die "/etc/skel/.face differs from the installed gallery entry: the profile picture step is half-applied"
ok "/etc/skel/.face is the Kzhento mark, identical to the gallery entry"

# The stock Kubuntu avatar has to be gone from the gallery: it is both what the
# old /etc/skel/.face was a copy of and an entry the "Change avatar" picker
# lists, so leaving it there puts the emblem back within one click.
if unsquashfs -cat "$TMP/$layer" /usr/share/plasma/avatars/kubuntu-bug.png >/dev/null 2>&1; then
    die "The stock Kubuntu avatar is still in the gallery: /usr/share/plasma/avatars/kubuntu-bug.png"
fi
ok "the stock Kubuntu avatar is gone from the gallery, which carries kzhento.png instead"

# The removal has to survive an upgrade or a reinstall of the package that owns
# the file, so the dpkg path filter has to name exactly that file - a filter for
# the whole directory would empty KDE's Konqi/photo artwork on the next unpack.
unsquashfs -cat "$TMP/$layer" /etc/dpkg/dpkg.cfg.d/zhento-avatar >"$TMP/zhento-avatar" 2>/dev/null ||
    die "Missing in image: /etc/dpkg/dpkg.cfg.d/zhento-avatar"
grep -qx 'path-exclude=/usr/share/plasma/avatars/kubuntu-bug.png' "$TMP/zhento-avatar" ||
    die "The dpkg path filter does not exclude the stock Kubuntu avatar"
ok "a dpkg path filter keeps the stock avatar out on later unpacks"

# Both kcm-about-distrorc copies spelled that removed file as the About page's
# logo. /etc/xdg is the one that wins and is checked above by its full contents;
# the kf5-settings copy is not a conffile, so an upgrade restores it.
unsquashfs -cat "$TMP/$layer" \
    /usr/share/kubuntu-default-settings/kf5-settings/kcm-about-distrorc >"$TMP/kcm-about-kf5" 2>/dev/null ||
    die "Missing in image: /usr/share/kubuntu-default-settings/kf5-settings/kcm-about-distrorc"
if grep -q 'kubuntu-bug\.png' "$TMP/kcm-about-kf5"; then
    die "The kf5-settings About-page config still points at the removed kubuntu-bug.png"
fi
ok "the kf5-settings About-page config does not point at the removed avatar"

# The icon name has to resolve inside the image, and to the Kzhento mark rather
# than the KDE one. The page asks for an icon *name* (QIcon::fromTheme), so a
# file path would silently draw nothing; and the stock Breeze artwork is an SVG
# that must be gone, or a loader preferring SVG keeps drawing the KDE logo.
#
# The 128 px hicolor copy is the one the About page resolves: Kirigami asks for
# iconSizes.enormous, which is 128, and hicolor is the theme every toolkit falls
# back to. The size is read from the PNG header, not trusted from the path.
unsquashfs -cat "$TMP/$layer" /usr/share/icons/hicolor/128x128/places/start-here-kde.png \
    >"$TMP/about-icon.png" 2>/dev/null ||
    die "Missing in image: /usr/share/icons/hicolor/128x128/places/start-here-kde.png"
[ "$(head -c 8 "$TMP/about-icon.png" | od -An -tx1 | tr -d ' \n')" = "89504e470d0a1a0a" ] ||
    die "The About page icon is not a PNG"
python3 - "$TMP/about-icon.png" <<'PY' || die "The About page icon is not a 128 px image"
import struct
import sys

with open(sys.argv[1], "rb") as f:
    head = f.read(24)
width, height = struct.unpack(">II", head[16:24])
if (width, height) != (128, 128):
    sys.exit(f"{width}x{height}")
PY
ok "About page icon installed at 128x128 (start-here-kde in hicolor)"

# Breeze is the desktop's theme, so the launcher's copy matters too. Its stock
# file is an SVG; a PNG of the same name next to it would be ambiguous, so the
# build moves the SVG aside and removes it.
mode=$(unsquashfs -lls "$TMP/$layer" /usr/share/icons/breeze/places/64/start-here-kde.png 2>/dev/null |
    sed -n 's/^\([^ ]*\) [^ ]* *[0-9]* [0-9-]* [0-9:]* squashfs-root\(.*\)$/\1 \2/p' |
    awk '$2 == "/usr/share/icons/breeze/places/64/start-here-kde.png" { print $1; exit }')
case "$mode" in
-*) ok "breeze start-here-kde.png is a regular file" ;;
"") die "Missing in image: /usr/share/icons/breeze/places/64/start-here-kde.png" ;;
*) die "breeze start-here-kde.png is not a regular file (mode $mode)" ;;
esac
if unsquashfs -cat "$TMP/$layer" /usr/share/icons/breeze/places/64/start-here-kde.svg \
    >/dev/null 2>&1; then
    die "The stock KDE start-here-kde.svg is still in the image; it must be removed, not just shadowed"
fi
unsquashfs -cat "$TMP/$layer" /usr/share/icons/breeze/places/64/start-here-kde.svg.zhento-orig \
    >/dev/null 2>&1 ||
    die "The stock start-here-kde.svg was not kept as .zhento-orig"
ok "breeze keeps the Kzhento PNG and the stock SVG only as .zhento-orig"

# The taskbar launcher (kickoff) asks for a different icon name: the Kubuntu
# edition's default panel writes writeConfig('icon', 'start-here-kubuntu') and
# re-asserts it on every login, so that name has to resolve to the mark too.
# Its stock artwork only exists at 16 px in Breeze (an SVG, plus linked copies
# in breeze-dark and hicolor/scalable), and the kickoff button draws it small,
# so the 16 px PNG is what resolves. The SVG is kept only as .zhento-orig.
mode=$(unsquashfs -lls "$TMP/$layer" /usr/share/icons/breeze/places/16/start-here-kubuntu.png 2>/dev/null |
    sed -n 's/^\([^ ]*\) [^ ]* *[0-9]* [0-9-]* [0-9:]* squashfs-root\(.*\)$/\1 \2/p' |
    awk '$2 == "/usr/share/icons/breeze/places/16/start-here-kubuntu.png" { print $1; exit }')
case "$mode" in
-*) ok "breeze start-here-kubuntu.png is a regular file" ;;
"") die "Missing in image: /usr/share/icons/breeze/places/16/start-here-kubuntu.png" ;;
*) die "breeze start-here-kubuntu.png is not a regular file (mode $mode)" ;;
esac
for f in start-here-kubuntu.svg start-here-kubuntu.svgz; do
    if unsquashfs -cat "$TMP/$layer" "/usr/share/icons/breeze/places/16/$f" \
        >/dev/null 2>&1; then
        die "The stock Kubuntu $f is still in the image; it must be removed, not just shadowed"
    fi
done
unsquashfs -cat "$TMP/$layer" /usr/share/icons/breeze/places/16/start-here-kubuntu.svg.zhento-orig \
    >/dev/null 2>&1 ||
    die "The stock start-here-kubuntu.svg was not kept as .zhento-orig"
unsquashfs -cat "$TMP/$layer" /usr/share/icons/breeze/places/16/start-here-kubuntu.svgz.zhento-orig \
    >/dev/null 2>&1 ||
    die "The stock start-here-kubuntu.svgz was not kept as .zhento-orig"
# hicolor/scalable/places links the stock SVG (and its .svgz twin); the image's
# build removes those links (the name is now served by the PNGs in the declared
# directories), and any survivor would keep the name resolvable to the old
# emblem or dangle.
for f in start-here-kubuntu.svg start-here-kubuntu.svgz; do
    if unsquashfs -lls "$TMP/$layer" "/usr/share/icons/hicolor/scalable/places/$f" \
        2>/dev/null | grep -q "$f"; then
        die "stale hicolor/scalable/places/$f survives; the stock link must be removed"
    fi
done
ok "taskbar launcher icon (start-here-kubuntu) is the Kzhento mark"

# 9b. Desktop shortcuts. A stock Kubuntu draws two web links on a fresh
#     desktop, as symlinks in /etc/skel/Desktop - the directory every account
#     created later gets a copy of. They point at application-menu entries, so
#     all four files go together, plus the menu action that recreates the
#     symlinks (it exits 1 once they are gone, since its own precondition is
#     that they exist). A surviving skel symlink is an icon on the desktop of
#     the live session and of the installed system.
#
#     "-cat" follows a symlink, so a path that is a link cannot be probed that
#     way: its mode is read from a listing that also prints the leading
#     directories, and the entry is picked out by its exact name.
desktop_entry_mode() {
    unsquashfs -lls "$TMP/$layer" "$1" 2>/dev/null |
        sed -n 's/^\([^ ]*\) [^ ]* *[0-9]* [0-9-]* [0-9:]* squashfs-root\(.*\)$/\1 \2/p' |
        awk -v p="$1" '$2 == p { print $1; exit }'
}
for name in org.kfocus.web.howtos.desktop org.kubuntu.web.home.desktop; do
    mode=$(desktop_entry_mode "/etc/skel/Desktop/$name")
    case "$mode" in
    "") ;; # gone, which is the point
    *) die "A stock Kubuntu desktop shortcut is still in the image: /etc/skel/Desktop/$name (mode $mode)" ;;
    esac
    if unsquashfs -cat "$TMP/$layer" "/usr/share/applications/$name" >/dev/null 2>&1; then
        die "A stock Kubuntu menu entry is still in the image: /usr/share/applications/$name"
    fi
done
for f in usr/bin/kubuntu-restore-desktop-links \
    usr/share/applications/org.kubuntu.restore-desktop-links.desktop; do
    if unsquashfs -cat "$TMP/$layer" "/$f" >/dev/null 2>&1; then
        die "/$f is still in the image: it can only fail once the shortcuts are gone"
    fi
done
# The directory itself stays, and the entries beside the removed ones do too:
# a step that took the whole directory would empty the application menu.
unsquashfs -cat "$TMP/$layer" /usr/share/applications/org.kubuntu.driver-manager.desktop \
    >/dev/null 2>&1 ||
    die "The desktop-shortcut step removed unrelated menu entries: org.kubuntu.driver-manager.desktop is missing"
ok "the stock Kubuntu desktop shortcuts, their menu entries and the restore tool are gone"

unsquashfs -cat "$TMP/$layer" /etc/dpkg/dpkg.cfg.d/zhento-desktop-links >"$TMP/zhento-desktop-links" 2>/dev/null ||
    die "Missing in image: /etc/dpkg/dpkg.cfg.d/zhento-desktop-links"
for p in /etc/skel/Desktop/org.kfocus.web.howtos.desktop \
    /etc/skel/Desktop/org.kubuntu.web.home.desktop \
    /usr/share/applications/org.kfocus.web.howtos.desktop \
    /usr/share/applications/org.kubuntu.web.home.desktop \
    /usr/share/applications/org.kubuntu.restore-desktop-links.desktop \
    /usr/bin/kubuntu-restore-desktop-links; do
    grep -qx "path-exclude=$p" "$TMP/zhento-desktop-links" ||
        die "The dpkg path filter does not exclude $p; an upgrade would put it back"
done
ok "a dpkg path filter keeps the removed shortcuts out on later unpacks"

# 10. The initramfs GRUB loads must be this build's, carrying the live-boot
#     config.
#
#     update-initramfs writes /boot/initrd.img-<kver> inside the layer, but the
#     ISO boots from /casper/initrd, which lives outside every squashfs. A build
#     that repacks the layer without copying the initramfs out still passes every
#     check above - the theme file, the alternative and the artwork are all in
#     the layer - while the boot screen keeps drawing the base ISO's artwork.
#
#     The file is not a plain copy either: the live boot needs conf/uuid.conf and
#     conf/conf.d/default-boot-to-casper.conf, which a chroot rebuild drops. When
#     they are missing init falls back to BOOT=local, run-init has no root to
#     switch to and PID 1 dies - the kernel panic from issue #21. So the archive
#     is unpacked and the three things are checked rather than compared byte for
#     byte against the layer's copy, which is expected to differ.
if grep -q '/casper/initrd' "$TMP/grub.cfg"; then
    extract_iso /casper/initrd "$TMP/casper-initrd"

    kernel=$(unsquashfs -lls "$TMP/$layer" /boot 2>/dev/null |
        sed -n 's#.*squashfs-root/boot/initrd\.img-\([0-9][^ ]*\)$#\1#p' |
        sort -V | tail -n1)
    [ -n "$kernel" ] ||
        die "Cannot find /boot/initrd.img-<kernel> in $layer to compare against casper/initrd"

    mkdir -p "$TMP/casper-tree"
    unpack_initramfs "$TMP/casper-initrd" "$TMP/casper-tree" ||
        die "Cannot unpack casper/initrd from the ISO"

    [ -f "$TMP/casper-tree/init" ] ||
        die "casper/initrd has no /init: it is not a usable initramfs"
    ok "casper/initrd unpacks to a root tree"

    [ -f "$TMP/casper-tree/conf/conf.d/default-boot-to-casper.conf" ] ||
        die "casper/initrd is missing conf/conf.d/default-boot-to-casper.conf: BOOT falls back to local and PID 1 dies (issue #21)"
    ok "casper/initrd carries the BOOT=casper config"

    [ -f "$TMP/casper-tree/conf/uuid.conf" ] ||
        die "casper/initrd is missing conf/uuid.conf: casper cannot identify the medium"
    ok "casper/initrd carries conf/uuid.conf"

    # The ISO's copy must be this build's, not the base image's: it is the
    # rebuilt archive plus the injected config, so it cannot equal the layer's.
    unsquashfs -cat "$TMP/$layer" "/boot/initrd.img-$kernel" >"$TMP/boot-initrd" 2>/dev/null ||
        die "Cannot read /boot/initrd.img-$kernel from $layer"
    cmp -s "$TMP/casper-initrd" "$TMP/boot-initrd" &&
        die "casper/initrd was not rebuilt for kernel $kernel: it is a plain copy"
    ok "casper/initrd differs from the base ISO's copy"

    # 10b. Live session identity.
    #
    #      /etc/hostname in the layer is not what a live USB shows: casper
    #      rewrites /etc/hostname and /etc/hosts after mounting the squashfs
    #      (scripts/casper-bottom/18hostname) from HOST and USERNAME in
    #      /etc/casper.conf, and both of those are replaced by the first word of
    #      /.disk/info whenever FLAVOUR is empty. An image whose layer says
    #      "kzhento" therefore boots as "kubuntu" with every check above green.
    #
    #      The config casper actually reads is the one baked into casper/initrd
    #      by the casper initramfs hook, so that copy is what gets checked, not
    #      the layer's. FLAVOUR is required: without it the hostname and user
    #      are derived from the base image's .disk/info.
    casper_conf="$TMP/casper-tree/etc/casper.conf"
    [ -f "$casper_conf" ] ||
        die "casper/initrd has no /etc/casper.conf: the live session falls back to the base image's flavour"
    live_flavour=$(sed -n 's/^export FLAVOUR="\(.*\)"$/\1/p' "$casper_conf" | tail -n 1)
    live_host=$(sed -n 's/^export HOST="\(.*\)"$/\1/p' "$casper_conf" | tail -n 1)
    live_user=$(sed -n 's/^export USERNAME="\(.*\)"$/\1/p' "$casper_conf" | tail -n 1)
    [ -n "$live_flavour" ] ||
        die "casper/initrd's /etc/casper.conf does not pin FLAVOUR: casper derives the live host and user from .disk/info, so the USB boots as the base flavour"
    [ "$live_host" = "kzhento" ] ||
        die "casper/initrd's /etc/casper.conf sets HOST='${live_host}', not kzhento"
    [ "$live_user" = "kzhento" ] ||
        die "casper/initrd's /etc/casper.conf sets USERNAME='${live_user}', not kzhento"
    ok "casper/initrd pins the live host and user to kzhento (FLAVOUR=$live_flavour)"
else
    ok "GRUB does not load casper/initrd, nothing to sync"
fi

printf '\nAll artifact checks passed for %s\n' "$ISO"
