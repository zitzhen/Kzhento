# Kzhento

> A Kubuntu-based operating system crafted by ZIT Studio (ZIT 小圳工作室), derived from [ZhenTo](https://github.com/zitzhen/zhenTo).

[English](README.md) · [简体中文](README_zh-cn.md) · [繁體中文](README_zh-tw.md)

Kzhento is a customized Linux distribution based on **Kubuntu 26.04.1 LTS "Resolute Raccoon"**. This repository was copied from ZhenTo: its shell scripts rebrand the base desktop image, install a small set of developer tools out of the box, and produce an **UEFI-only** live/install ISO that can be written straight to a USB drive.

The whole image is assembled by shell scripts — the old dependency on Cubic has been removed. Everything from unpacking the official ISO and patching it inside a `chroot`, to repacking a bootable image, is reproducible from this repository.

> **Note on the inherited code:** the scripts themselves have not been modified. Runtime strings inside them (`/etc/os-release`, GRUB menu) still refer to ZhenTo/Ubuntu. `BASE_ISO` has no default: pass your own Kubuntu ISO when building.

| | |
|---|---|
| **Current version** | 0.1.0 |
| **Base image** | Kubuntu 26.04.1 Desktop (amd64) |
| **Firmware** | UEFI only (legacy BIOS is not supported) |
| **License** | [AGPL-3.0-only](LICENSE) |
| **Homepage** | https://github.com/zitzhen/Kzhento |
| **Issues** | https://github.com/zitzhen/Kzhento/issues |

---

## Table of Contents

- [Features](#features)
- [Repository Layout](#repository-layout)
- [Building the ISO](#building-the-iso)
  - [Prerequisites](#prerequisites)
  - [Quick Build](#quick-build)
  - [Build Modes](#build-modes)
  - [Environment Variables](#environment-variables)
- [Using the ISO](#using-the-iso)
- [Downloading a Release](#downloading-a-release)
- [Testing](#testing)
- [Continuous Integration](#continuous-integration)
- [Contributing](#contributing)
- [License & Credits](#license--credits)

---

## Features

- **Rebranded identity** — `/etc/os-release` and the GRUB boot menu are the branding points for Kzhento (currently still populated with the inherited ZhenTo strings).
- **Bundled logo** — the Kzhento logo is downloaded from [kzhento-icon](https://github.com/zitzhen/kzhento-icon) at build time (pinned commit + SHA256 check) and installed under `/usr/share/backgrounds/kzhento/`, so no binary artwork is stored in this repository.
- **Default wallpaper** — the stock Kubuntu wallpapers (`Kubuntu`, `Kubuntu Black`, `Kubuntu Light`) are removed, and an installed kpackage — `Patak` (Áron Kovács, 寒溪) from `plasma-workspace-wallpapers` — becomes the default in the look-and-feel defaults, the layout scripts and the lock screen. A dpkg path filter in `/etc/dpkg/dpkg.cfg.d/` keeps the Kubuntu artwork out even after a package upgrade or reinstall.
- **Rebranded SDDM login screen** — SDDM switches from Kubuntu's gear-branded themes (`kubuntu`, `kubuntu-light`) to the upstream `breeze` theme, configured via `theme.conf.user` to use the `Path` (Risto Saukonpää, 林道) wallpaper from `plasma-workspace-wallpapers` (overridable with `SDDM_WALLPAPER`). The Kubuntu SDDM themes are removed and excluded via `/etc/dpkg/dpkg.cfg.d/zhento-sddm` so upgrades cannot bring them back.
- **No stock Kubuntu desktop shortcuts** — the two web links a fresh Kubuntu draws on the desktop ("Kubuntu Website", "HOW-TO Guides") are removed, together with the application-menu entries they point at and the `kubuntu-restore-desktop-links` tool that recreates them; a dpkg path filter keeps them out after a package upgrade.
- **UEFI-only image** — a single EFI system partition is appended to the ISO; boot entries are generated with `xorriso`.
- **Developer tools preinstalled** — `curl`, `git`, `zsh`, and [patchsplit](https://github.com/zitzhen/patchsplit) (from the `ppa:zitzhen/patchsplit` PPA).
- **zsh for every account** — existing accounts are switched to `/bin/zsh` with a Starship-enabled `.zshrc`, and `/etc/default/useradd` gives new accounts the same shell.
- **Kzhento Desktop Installer** — the `ubuntu-desktop-bootstrap` snap from [zhento-desktop-install](https://github.com/zitzhen/zhento-desktop-install) is seeded into the image. On a live system it is installed directly; inside the `chroot` a one-shot systemd unit finishes the installation on first boot.
- **Layer-aware patching** — only the base squashfs layer of the default install source is modified. Language and enhanced-secureboot overlay layers are left untouched.
- **Checksums and verification** — `md5sum.txt` is regenerated, and CI publishes MD5 and SHA256 files for every release.
- **Automated CI** — pull requests are gated by lint/unit tests; tagged builds produce a draft GitHub Release with split, under-2 GB archives.

## Repository Layout

```text
.
├── build.sh                  # Main ISO build script (unpack → chroot → repack)
├── edit-grub/
│   ├── grub.cfg              # GRUB menu (Kzhento branding; inherited ZhenTo entries)
│   └── replace-grub.sh       # Install the menu into a target grub.cfg (with backup)
├── edit-os-release/
│   ├── os-release            # /etc/os-release branding (Kzhento; inherited values)
│   ├── edit.sh               # Install the file into /etc/os-release
│   ├── kcm-about-distrorc    # Kzhento "About this System" page (name, version, logo, website)
│   └── edit-about-system.sh  # Install the rc file into /etc/xdg
├── edit-terminal/
│   └── edit-terminal.sh      # Switch every existing account to zsh and install the Kzhento .zshrc
├── edit-logo.sh/
│   ├── edit-logo.sh          # Download + install Kzhento logo into the image
│   ├── edit-pixmaps.sh       # Replace /usr/share/pixmaps/ubuntu-logo-text-dark.png with the wordmark
│   └── edit-icons.sh         # Replace the start-here-kde / start-here-kubuntu icons (About page + launcher)
├── edit-avatar/
│   └── edit-avatar.sh        # Replace the default profile picture and drop the stock Kubuntu avatar
├── edit-plymouth/
│   ├── render.py             # Render the logo into boot artwork, icon master and wordmark
│   ├── plymouth/minimal.plymouth # The Kzhento boot theme (two-step module)
│   ├── edit-plymouth.sh      # Install the theme and the artwork into a target root
│   └── select-theme.sh       # Select the theme and rebuild the initramfs (needs root)
├── edit-notification/
│   ├── po/                   # Kzhento catalogues for kubuntu-notification-helper (en, zh_CN)
│   ├── plasma-welcome/       # K-Zhento's first Welcome Center page
│   ├── edit-notification.sh  # Install the catalogues and rename the launcher entry
│   └── edit-welcome.sh       # Replace plasma-welcome's first page
├── edit-wallpaper/
│   ├── set-default-wallpaper.sh       # Make an installed kpackage the default (look-and-feel, layout, lock screen)
│   └── remove-kubuntu-wallpapers.sh   # Remove the stock Kubuntu kpackages and filter them out of dpkg unpacks
├── edit-sddm/
│   └── edit-sddm.sh                   # Switch SDDM to Breeze with the Path wallpaper and drop the Kubuntu SDDM themes
├── edit-desktop-links/
│   └── remove-kubuntu-desktop-links.sh # Remove the two stock Kubuntu desktop shortcuts, their menu entries and the restore tool
├── edit-etc-default-useradd/
│   ├── edit-etc-default-useradd.sh # Write SHELL=/bin/zsh into /etc/default/useradd (new accounts)
│   ├── useradd               # Kzhento /etc/default/useradd
│   └── .zshrc                # Kzhento ~/.zshrc with the Starship prompt
├── edit-login-shell/
│   ├── edit-adduser-conf.sh  # Append DSHELL=/bin/zsh to /etc/adduser.conf (live session)
│   ├── adduser.conf          # Kzhento /etc/adduser.conf fragment
│   └── edit-calamares-users.sh # Point the Calamares users module at zsh (installed system)
├── edit-hostname/
│   ├── edit-hostname.sh      # Validate a hostname and write /etc/hostname
│   └── hostname              # Kzhento /etc/hostname
├── edit-hosts/
│   ├── edit-hosts.sh         # Install /etc/hosts (refuses an empty payload)
│   └── hosts                 # Kzhento /etc/hosts (localhost + 127.0.1.1 kzhento)
├── edit-casper/
│   ├── edit-casper.sh        # Write /etc/casper.conf (live session host and user)
│   └── casper.conf           # Kzhento live identity (HOST/USERNAME/FLAVOUR all pinned)
├── install-app/
│   ├── ppa.list              # Extra PPAs to enable during the build
│   ├── curl.sh, git.sh, zsh.sh, patchsplit.sh
│   └── Installer.sh          # Desktop Installer (snap) setup
├── scripts/
│   └── download-release.*    # Download all assets of a GitHub release (sh / ps1 / cmd)
├── tests/                    # Layered smoke tests (see tests/README.md)
└── .github/                  # Issue/PR templates, CI workflows, auto-labeling
```

## Building the ISO

### Prerequisites

- A Linux host running as **root** (`chroot` and mounts are required).
- The following commands: `xorriso`, `unsquashfs`, `mksquashfs`, `rsync`, `dd`, `awk` (on Ubuntu/Kubuntu: `sudo apt-get install xorriso squashfs-tools rsync`).
- The Kubuntu 26.04.1 desktop base ISO, with layered squashfs and a `casper/install-sources.yaml` file.
- At least **25 GB** of free disk space (peak usage is roughly 23 GB).

### Quick Build

```bash
# 1. Read-only preflight: root, commands, base ISO, space, inputs, version consistency
sudo BASE_ISO=/path/to/kubuntu-26.04.1-desktop-amd64.iso ./build.sh --check

# 2. Build the ISO
sudo BASE_ISO=/path/to/kubuntu-26.04.1-desktop-amd64.iso ./build.sh
```

On success the ISO and its `.md5` file are produced under `out/` as `kzhento-<VERSION>-amd64.iso` and `kzhento-<VERSION>-amd64.md5`. Intermediate files under `work/` are removed unless `KEEP_WORK=1` is set.

> **Note:** `BASE_ISO` has no default, so both commands need it. Without it the build stops at the start with a "BASE_ISO is not set" message rather than failing on some path you never chose.

### Build Modes

| Command | Description |
|---|---|
| `sudo ./build.sh` | Full build: unpack ISO → add PPAs → install apps in `chroot` → rebrand → repack → verify |
| `sudo ./build.sh --check` | Read-only preflight. Exits before any apt/PPA or filesystem changes |
| `sudo ./build.sh --apps-only` | Run only `install-app/*.sh` — useful inside a `chroot` or on a running system |

### Environment Variables

| Variable | Default | Purpose |
|---|---|---|
| `BASE_ISO` | *(required, no default)* | Source Kubuntu desktop ISO; the build stops immediately if it is unset |
| `VERSION` | `0.1.0` | Product version (embedded in the ISO name and `os-release`) |
| `VOLID` | `Kzhento <VERSION> amd64` | ISO volume label (truncated to 32 characters) |
| `WORK_DIR` | `<repo>/work` | Intermediate build directory |
| `OUT_DIR` | `<repo>/out` | Output directory for the ISO |
| `PATCH_LAYERS` | `auto` | `auto` or a space-separated list of casper layer files to patch |
| `KEEP_WORK` | `0` | Set to `1` to keep intermediate files for debugging |
| `SQUASHFS_COMP` | inherited | Squashfs compression (`zstd` is much faster than `xz`) |
| `SQUASHFS_BLOCK` | inherited | Squashfs block size (usually `131072`) |
| `WALLPAPER` | `Patak` | Installed wallpaper kpackage set as the default; the stock Kubuntu ones are removed regardless |
| `SDDM_WALLPAPER` | `Path` | Installed wallpaper kpackage used for the SDDM login background (`breeze/theme.conf.user`) |

The build script refuses to run if `VERSION` does not match `edit-os-release/os-release`, so branding never drifts from the release number.

### Default Shell

Every account on the image uses **zsh**, with the Starship prompt initialised from `~/.zshrc`:

- `edit-terminal/edit-terminal.sh` runs inside the `chroot` and rewrites `/etc/passwd`: the login shell of `root` and of every regular account (uid ≥ 1000) becomes `/bin/zsh`. System accounts and accounts already pinned to `nologin`/`false` are left alone.
- The same script installs `edit-etc-default-useradd/.zshrc` into `/etc/skel/.zshrc` and into every existing home directory. A pre-existing `.zshrc` is kept as `.zshrc.bak.<timestamp>`, and the installed copy keeps the account's uid/gid.
- `edit-etc-default-useradd/edit-etc-default-useradd.sh` overwrites `/etc/default/useradd` with `SHELL=/bin/zsh` (no merging), so accounts created later — by the installer, `useradd` or `adduser` — start with zsh too.

Both scripts also run against a real system or an unpacked root: `sudo ./edit-terminal/edit-terminal.sh [<root>]` and `sudo ./edit-etc-default-useradd/edit-etc-default-useradd.sh [<target>]`. Neither is shipped in the final image.

### Branding

Kubuntu's own artwork is replaced on nine surfaces, each by a step that `build.sh` runs inside the unpacked layer. Six more steps set the image's identity or its defaults rather than its artwork, and run the same way:

| Surface | Controlled by | Step |
|---|---|---|
| Desktop wallpaper (default and choices) | `look-and-feel/*/contents/{defaults,layouts}`, `kscreenlockerrc`, `/usr/share/wallpapers` | `edit-wallpaper/set-default-wallpaper.sh`, then `remove-kubuntu-wallpapers.sh` |
| Login screen (SDDM) | `/etc/sddm.conf.d/kde_settings.conf`, `/usr/share/sddm/themes/breeze/theme.conf.user`, `/etc/dpkg/dpkg.cfg.d/zhento-sddm` | `edit-sddm/edit-sddm.sh` |
| Boot splash (Plymouth) | `/usr/share/plymouth/themes/minimal` + `default.plymouth` | `edit-plymouth/edit-plymouth.sh`, then `select-theme.sh` |
| Distro wordmark in `/usr/share/pixmaps` | `ubuntu-logo-text-dark.png` | `edit-logo.sh/edit-pixmaps.sh` |
| Distro icon (`start-here-kde`) | the icon themes' `places/*/start-here-kde.*` | `edit-logo.sh/edit-icons.sh` |
| Welcome Center notification | `kubuntu-notification-helper.mo` catalogues | `edit-notification/edit-notification.sh` |
| Welcome Center first page | `plasma-welcome/extra-pages/01-Kubuntu.qml` (backup and wordmark under `extra-pages/kzhento/`) | `edit-notification/edit-welcome.sh` |
| "About this System" page | `/etc/xdg/kcm-about-distrorc` | `edit-os-release/edit-about-system.sh` |
| Taskbar launcher (Kickoff) button | the `start-here-kubuntu` icon | `edit-logo.sh/edit-icons.sh` |
| Default profile picture (new accounts + greeter) | `/etc/skel/.face`, `/usr/share/sddm/themes/*/faces/.face.icon`, `/usr/share/plasma/avatars/kzhento.png` | `edit-avatar/edit-avatar.sh` |
| Stock desktop shortcuts ("Kubuntu Website", "HOW-TO Guides") | `/etc/skel/Desktop`, `/usr/share/applications`, `/usr/bin/kubuntu-restore-desktop-links` | `edit-desktop-links/remove-kubuntu-desktop-links.sh` |
| Host name | `/etc/hostname` | `edit-hostname/edit-hostname.sh` |
| Local host resolution | `/etc/hosts` (`127.0.1.1`) | `edit-hosts/edit-hosts.sh` |
| Live session host and user | `/etc/casper.conf` (`HOST`, `USERNAME`, `FLAVOUR`) | `edit-casper/edit-casper.sh` |
| Login shell for the live user | `/etc/adduser.conf` (`DSHELL`) | `edit-login-shell/edit-adduser-conf.sh` |
| Login shell for installed accounts | `/etc/calamares/modules/users.conf` (`user.shell`) | `edit-login-shell/edit-calamares-users.sh` |

The splash artwork is generated from the logo rather than shipped as a static file, so it stays in sync with the brand: `edit-plymouth/render.py` produces a white-on-transparent watermark (the full logo, at the bottom of the boot screen), a 48×48 spinner frame and a 512×512 icon master, the last two cut from the same ringed "Kz", plus a 1024×309 wordmark for the Welcome Center page. The spinner and the watermark are recoloured for the black boot screen (charcoal ink to white, blue accents kept); the icon master and the wordmark keep the logo's own colours, because they are drawn on the light desktop. `tests/render.test.sh` checks all four.

The "About this System" page does **not** take an image path: `kcm_about-distro` hands `LogoPath` to `QIcon::fromTheme()`, which only resolves icon *names*. So the logo on that page is the `start-here-kde` icon, and `edit-logo.sh/edit-icons.sh` is what puts Kzhento there. It writes a PNG into every size directory of the Breeze, Breeze Dark and hicolor themes (16 px up to 512 px, HiDPI variants included) and moves the stock KDE SVG aside as `start-here-kde.svg.zhento-orig` — the SVG is removed rather than shadowed, so a loader with a different preference cannot fall back to it.

The taskbar launcher is a **second icon name**, `start-here-kubuntu`: the Kubuntu default panel (`org.kubuntu.desktop.defaultPanel`) writes `icon=start-here-kubuntu` into the kickoff plasmoid and kubuntu-settings re-asserts it on every login, so before this change the taskbar button kept drawing the round Kubuntu emblem while the About page and the application-launcher icon were already branded. Its stock artwork exists only as an SVG (plus a `.svgz` twin) in `breeze/places/16`, with `breeze-dark/places/16` and `hicolor/scalable/places` linking into it — the button is small, so the 16 px PNG is the copy that resolves. The same `edit-icons.sh` run installs the mark under that name into every declared size directory, keeps the stock SVG as `start-here-kubuntu.svg.zhento-orig`, removes the `.svgz`, and deletes the cross-theme links: they pointed at the very file that is gone, and through hicolor's scalable fallback a surviving link would keep the *name* resolvable to the old emblem. `tests/edit-icons.test.sh` and both release gates cover both names.

Details worth knowing when changing this:
The profile picture is not a setting but a **public default file**: accountsservice's user template (`/usr/share/accountsservice/user-templates/administrator`) spells `Icon=${HOME}/.face`, so every account created later — the live user from user-setup, and the one Calamares makes on install — copies `/etc/skel/.face` into its home. A stock Kubuntu ships the same drawing as `/usr/share/plasma/avatars/kubuntu-bug.png` (the round blue gear, re-encoded, so the files are not byte-identical), which is why a fresh image shows that emblem as the avatar no matter what the account is called. `edit-avatar/edit-avatar.sh` therefore writes the mark to three places: `/etc/skel/.face` (512×512, `.face.icon` stays a symlink to it), each SDDM theme's `faces/.face.icon`, and a new gallery entry `/usr/share/plasma/avatars/kzhento.png` — the last one is what makes the mark selectable in the "Change avatar" picker, because plasma-workspace's users KCM fills that gallery by scanning every `*.png`/`*.jpg` under `plasma/avatars` recursively. The artwork is `render.py`'s 512 px icon master on a disc of the brand blue: Plasma and the greeter both mask it into a circle and draw it at 16–48 px, where the transparent mark's thin ring turns into a smudge.

`kubuntu-bug.png` is **removed** rather than only shadowed, because the point of the step is that the Kubuntu emblem is no longer on offer anywhere. The file belongs to `kubuntu-settings-desktop`, so `/etc/dpkg/dpkg.cfg.d/zhento-avatar` keeps it out of later unpacks; the filter names that single file, because the Konqi avatars and the `photos/` gallery beside it are KDE's artwork and excluding the directory would empty them on the next unpack. Removing it has two loose ends: both `kcm-about-distrorc` copies (the `/etc/xdg` one and the one `kubuntu-settings-desktop` ships under `kf5-settings`) spell that path as `LogoPath`, and a path to a file that no longer exists renders the About page's logo blank — `edit-about-system.sh` already repoints the first, and this step rewrites the second.

The stock desktop shortcuts are three files, not one. A fresh Kubuntu desktop draws exactly two icons — "Kubuntu Website" and "HOW-TO Guides" — from symlinks in `/etc/skel/Desktop` into `/usr/share/applications`, and both files belong to `kubuntu-settings-desktop`. Because they are symlinks into the application menu, deleting only the desktop copies leaves two menu entries pointing at nothing to open *and* two launchers that the user could drag back onto the desktop, so `edit-desktop-links/remove-kubuntu-desktop-links.sh` removes the menu entries as well. The same package also ships `/usr/bin/kubuntu-restore-desktop-links` and its menu entry, whose only job is to copy those two symlinks into the current user's desktop; it exits 1 with its own precondition message once they are gone, which is why it goes too rather than staying as a menu item that can only fail. `/etc/dpkg/dpkg.cfg.d/zhento-desktop-links` keeps all six paths out of later unpacks, and it names individual files rather than the two directories: `/etc/skel/Desktop` and `/usr/share/applications` hold the other entries the image keeps. `~/Desktop` is cleaned for every account in `/etc/passwd` that has one — normally a no-op, since a stock image ships no regular accounts — but only symlinks: a regular file with one of those names is the user's own launcher. No `.zhento-orig` is kept beside the skel symlinks for the same reason — a backup file in `~/Desktop` would show up as an icon, which is the thing being removed.

- The Welcome Center window is two separate surfaces. `kubuntu-notification-helper` only supplies the *notification* that opens it, and its strings come from a gettext catalogue this repository overrides. The window's *content* is `plasma-welcome`'s `extra-pages/01-Kubuntu.qml`, where the heading, the body and both images are written into the QML itself — and upstream ships no `plasma-welcome` catalogue for the untranslated source language, so there is no msgid to override. Branding the notification alone leaves a window titled K-Zhento containing Kubuntu's tour, which is exactly what the 0.1.0 build shipped. `edit-welcome.sh` replaces that page in place and keeps the stock one as `extra-pages/kzhento/01-Kubuntu.qml.zhento-orig`; the replacement draws the wordmark rendered by `render.py` and drops the Donate badge rather than repointing it at a campaign that does not exist.
- The page is replaced at its **stock file name**, and everything else this step installs goes into `extra-pages/kzhento/`. plasma-welcome does *not* enumerate `extra-pages/*.qml`: `App::distroPages()` lists `QDir::Files` with no name filter, and `Main.qml` pushes every entry through `Qt.createComponent()`, which picks the parser by content rather than by extension. A file is a page if it is a non-hidden non-directory entry of `extra-pages/`, whatever it is called. The 0.1.0-era script wrote the stock backup (`01-Kubuntu.qml.zhento-orig`, entirely valid QML) and the wordmark (`kzhento-logo.png`) beside the page, so the tour showed K-Zhento's page, then the stock Kubuntu page again, then a "this page could not be loaded" error for the PNG — a defect that no `*.qml`-shaped assertion could catch, because every one of the three files was individually correct. Both gates now enumerate that directory the way plasma-welcome does (`tests/lib/welcome-pages.sh`, shared by `verify-artifact.sh` and `release-iso-probe.sh`), and the installer moves any strays left by an older build out of the way.
- Breeze's `places/@2x` and `@3x` directories are **symlinks to the plain one** on a stock Kubuntu, so several icon names resolve to a single directory. `edit-icons.sh` collapses them by real path and keeps the largest size asked for; writing each name in turn left a 48 px image in the directory the theme reads for 16 px icons.
- `watermark.png` in the stock `spinner` theme is a **dpkg symlink** to `/usr/share/pixmaps/ubuntu-logo-text-dark.png`. `edit-plymouth.sh` replaces it with a regular file, so the boot screen no longer depends on that pixmap, and `edit-pixmaps.sh` keeps the upstream file as `.zhento-orig`.
- The Kzhento theme uses the `two-step` module, so it draws `animation-*.png` from its own `ImageDir`; the stock `spinner` theme's `throbber-*.png` frames are that theme's script assets and are deliberately **not** copied over. `edit-plymouth.sh` installs the rendered mark as `animation-0001.png`, and `tests/plymouth-payload.test.sh` keeps the theme file and the installer in agreement.
- The machine's own boot logo stays on screen: `two-step` only paints the firmware image (`/sys/firmware/acpi/bgrt/image`) when `UseFirmwareBackground` is true, and it defaults to off. The stock Kubuntu theme sets it in `[two-step]` and in every phase section, and `minimal.plymouth` does the same — omitting the key silently dropped the OEM logo and left a plain black background. `tests/plymouth-payload.test.sh` asserts the key is set everywhere the module reads it.
- The theme only reaches the boot screen once it is baked into the **initramfs**, which is why `select-theme.sh` rebuilds it last, after the chroot is gone (it needs `/proc` and `/sys`).
- Baking the initramfs into the **layer** is not enough: GRUB boots `/casper/initrd`, which lives outside every squashfs, while `update-initramfs` only writes `/boot/initrd.img-<kver>` inside the layer. `build.sh` installs the rebuilt initramfs as `casper/initrd` (and keeps `casper/vmlinuz` in step) before repacking, and `tests/casper-boot-sync.test.sh` pins that. Without it every branding check inside the layer still passes while the ISO boots the base ISO's stock artwork — which is exactly how the branded 0.1.0 release shipped showing the Kubuntu logo.
- Copying the file out is still not enough. The live boot needs `conf/uuid.conf` and `conf/conf.d/default-boot-to-casper.conf`, and the casper initramfs hook only writes them when `CASPER_GENERATE_UUID` is set — which the stock image build does and a chroot rebuild does not. Without them init falls back to `BOOT=local`, `run-init` has no root to switch to, and PID 1 dies with `Attempted to kill init!` (issue #21). `build.sh` injects both before repacking the archive. Two shortcuts do **not** work and are documented in `build.sh`: appending a cpio segment (the kernel reads it as another archive and fails with `invalid magic at start of compressed archive`), and `cpio -id` on the whole archive (it stops at the first `TRAILER!!!` and unpacks only the leading microcode segment).

- The default wallpaper is not one setting. `edit-wallpaper/set-default-wallpaper.sh` rewrites all three places Plasma reads it from: the look-and-feel `[Wallpaper] Image=` entry, the layout script that writes the new account's `appletsrc` (Kubuntu's themes hard-code the Kubuntu edition there, with a day/night marker), and the lock screen's `[Greeter][Wallpaper]` section. Only entries naming a stock Kubuntu wallpaper or the chosen one are touched, so Breeze's own `Next` default stays. `remove-kubuntu-wallpapers.sh` then deletes the three `kubuntu-wallpapers` kpackages and installs a dpkg **path filter** (`/etc/dpkg/dpkg.cfg.d/zhento-wallpapers`) — deleting the directories alone would let the next `kubuntu-wallpapers` upgrade or reinstall unpack them again, and the package cannot be purged because `kubuntu-settings-desktop` depends on it. `WALLPAPER=<name>` picks a different installed kpackage.

Each step is skipped with a warning, not a failure, when its inputs are absent — so an image without KDE still builds.

The hostname steps are the exception to "branding is cosmetic", and that is why they have their own test. The stock image ships `/etc/hostname` as `localhost.localdomain` and an **empty** `/etc/hosts`, so a build that never runs these two steps still boots — it just cannot resolve its own name: `sudo` is slow or complains, and the login prompt shows the upstream host name. `edit-hostname.sh` validates the payload against DNS label rules before writing it (`kzhento` today; `my-host` is accepted, `-host`, `host-` and `my--host` are not) and writes a single trailing newline. `edit-hosts.sh` refuses an empty payload, since overwriting with one would leave the target without its `localhost` entries. `tests/hostname.test.sh` pins both, and — the part that matters — asserts that `patch_layer()` in `build.sh` actually calls the two steps against `$ROOT_DIR`; the payloads were committed once without a caller, and an isolated script test would have passed the whole time.

The hostname steps alone do **not** fix a live USB, and that is worth stating because the opposite is the natural assumption. `/etc/hostname` and `/etc/hosts` in the image are what an *installed* system gets: the Calamares `unpackfs` step copies them to the target disk verbatim, and the install sequence has no `hostname` module to overwrite them. A live session never sees them, because casper rewrites both **after** mounting the squashfs (`scripts/casper-bottom/18hostname`) from `HOST` and `USERNAME` in `/etc/casper.conf`. Those two are themselves replaced by the first word of `/cdrom/.disk/info` — still `Kubuntu ...` in the base image — whenever `FLAVOUR` is empty, which is how a correctly branded image came to boot a live USB as host and user `kubuntu`. `edit-casper/casper.conf` pins all three variables so that derivation is skipped; pinning only `HOST` and `USERNAME` does nothing, since the derivation runs when `FLAVOUR` is empty and overwrites both. The file also has to be written before `apply_plymouth_theme`, because the casper initramfs hook only copies it into the initramfs while that rebuild happens, and `sync_casper_boot` installs that initramfs as `/casper/initrd`. `tests/casper-identity.test.sh` replays casper's own logic over the payload instead of restating it, and `verify-artifact.sh` checks the copy inside `/casper/initrd` — not the layer's — since that is the one casper reads.

The same split applies to the login shell, and it is why an image whose `/etc/default/useradd` says `SHELL=/bin/zsh` still handed out bash logins. Three tools create accounts here and no two of them read the same file:

| Account | Created at boot/install by | Reads |
|---|---|---|
| root and the accounts baked into the image | `build.sh` itself | `/etc/passwd` (`edit-terminal/edit-terminal.sh` rewrites it) |
| the live session user | `user-setup` -> `adduser(8)` | `/etc/adduser.conf` (`DSHELL=`) |
| the account created during installation | Calamares | `/etc/calamares/modules/users.conf` (`user.shell`) |

`/etc/default/useradd` (`SHELL=`) is read only by `useradd(8)`, which neither of the last two paths reaches. `adduser` falls back to the Perl-side `dshell => "/bin/bash"` whenever `DSHELL` is left commented out, which is how the stock file ships it; `calamares-settings-kubuntu` sets `shell: /bin/bash` explicitly, with a comment saying the value is pinned rather than deferred. So `edit-login-shell/` edits both files. Both are *appended to or rewritten in place* rather than replaced, because the stock files also carry UID/GID ranges, home directory rules, `USERGROUPS`, `sudoersGroup`, `defaultGroups` and the password policy, all of which must survive — and both steps are idempotent, so a rebuild does not grow a second `DSHELL=` line. `tests/login-shell.test.sh` covers all three files, asserts the stock settings are untouched, and pins that the Calamares step runs after the chroot's `install-app` run, which is what unpacks those modules in the first place.

## Using the ISO

1. **Write to a USB drive** (replace `/dev/sdX` with your actual device — this erases it):

   ```bash
   sudo dd if=kzhento-<VERSION>-amd64.iso of=/dev/sdX bs=4M status=progress oflag=sync
   ```

2. **Boot** the target machine in UEFI mode and select the USB drive. Legacy BIOS boot is not supported.
3. Choose **Try or Install KzhenTo** (or **KzhenTo (safe graphics)** if you hit display driver issues) — the GRUB labels are inherited from ZhenTo — then run the desktop installer.

## Downloading a Release

GitHub Release assets are split into 1800 MB compressed volumes to stay below the 2 GB per-file limit. Reassemble and verify them like this:

```bash
unzip kzhento-<VERSION>-amd64.iso.zip
sha256sum -c kzhento-<VERSION>-amd64.iso.sha256
```

Helper scripts are provided to download **all** assets of a release (including drafts) with the GitHub CLI:

```bash
# Requires: gh auth login (write access is needed for drafts)
./scripts/download-release.sh v0.1.0
./scripts/download-release.sh v0.1.0 zitzhen/Kzhento ./out   # explicit repo and output dir
```

Windows users can use `scripts\download-release.ps1` (PowerShell) or `scripts\download-release.cmd`.

## Testing

The checks are arranged by increasing cost. The lower layers are mandatory PR gates; higher layers run during build/release.

| Layer | Command | Requires | Blocks PR |
|---|---|---|---|
| Unit tests / version consistency | `node --test tests/*.test.js` and `bash tests/check-version-consistency.sh` | Node.js 22+; no root, no network | Yes |
| Preflight (mocked) | `bash tests/preflight.test.sh` | bash; no root, no network | Yes |
| Login shell | `bash tests/terminal.test.sh` | bash; no root, no network | Yes |
| Boot splash artwork | `bash tests/render.test.sh` | bash, Python 3 + Pillow, `logo/kzhento_transparent.png` (skipped if absent); no root, no network | Yes |
| Boot splash payload | `bash tests/plymouth-payload.test.sh` | bash; no root, no network | Yes |
| Casper boot sync | `bash tests/casper-boot-sync.test.sh` | bash; no root, no network | Yes |
| Release ISO probe test | `bash tests/release-iso-probe.test.sh` | bash, `mksquashfs`, `cpio`, `gzip`; no root, no network | Yes |
| Welcome Center page enumeration | `bash tests/welcome-pages.test.sh` | bash, `mksquashfs`, `unsquashfs`; no root, no network | Yes |
| Artifact verification | `bash tests/verify-artifact.sh <iso> <version>` | `xorriso`, `unsquashfs`, `md5sum`, `sha256sum` | No (blocks the build job) |
| VM boot smoke | `bash tests/vm-smoke.sh <iso> [timeout]` | `qemu-system-x86_64`, OVMF | No (advisory) |

Run the local gates in one shot:

```bash
node --test tests/*.test.js
bash tests/check-version-consistency.sh
bash tests/preflight.test.sh
bash tests/terminal.test.sh
bash tests/plymouth-payload.test.sh
bash tests/release-iso-probe.test.sh
bash tests/welcome-pages.test.sh
bash tests/render.test.sh
```

To check what an already-built or downloaded ISO actually shows, run the probe on it. It reports every branded surface as branded or stock and needs no root:

```bash
bash tests/release-iso-probe.sh /path/to/kzhento-amd64.iso
```

See [tests/README.md](tests/README.md) for details and safety notes.

## Continuous Integration

| Workflow | Trigger | Purpose |
|---|---|---|
| `pr-check.yml` | Every pull request | Syntax checks, unit tests, version consistency, shellcheck, actionlint, gitleaks, non-root preflight |
| `dco.yml` | Pushes and PRs | Enforces `Signed-off-by` trailers (Developer Certificate of Origin) |
| `build-iso.yml` | `v*` tag or manual dispatch | Preflight → build → upload ISO artifact, then verify → split → publish a draft release (`build` and `release` are separate jobs, so a failed upload can be retried without rebuilding) |
| `vm-smoke.yml` | `v*` tag or manual dispatch | Advisory QEMU + OVMF boot check (`continue-on-error`) |
| `auto-label.yml` | PR activity | Automatic labeling |

## Contributing

See the [Contributing Guide](CONTRIBUTING.md) for the full workflow (issue guidelines, DCO sign-off, version consistency, tests and PR checklist).

1. Fork https://github.com/zitzhen/Kzhento and create a branch from `main`.
2. Make your change, keeping the version consistent across `build.sh`, `edit-os-release/os-release`, and `.github/workflows/build-iso.yml`.
3. Run the local checks above.
4. Commit with a DCO sign-off:

   ```bash
   git commit -s -m "feat: describe your change"
   ```

   The sign-off email must match your commit author/committer email and must not be a GitHub `noreply` address.
5. Open a pull request. Choose the [English](.github/PULL_REQUEST_TEMPLATE/english.md) or [Chinese](.github/PULL_REQUEST_TEMPLATE/chinese.md) template, and make sure all required checks pass.

Bug reports and feature requests are welcome via the issue templates in `.github/ISSUE_TEMPLATE/`.

## License & Credits

Licensed under the **GNU Affero General Public License v3.0 only** — see [LICENSE](LICENSE).

Created by **ZIT Studio (ZIT 小圳工作室)**. Kzhento is derived from [ZhenTo](https://github.com/zitzhen/zhenTo); the code in this repository was copied from that project and has not been modified.

- Author / maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
- Contributors: see [CONTRIBUTORS](CONTRIBUTORS)
- Upstream homepage: https://zitzhen.cn/
- Project homepage: https://github.com/zitzhen/Kzhento
