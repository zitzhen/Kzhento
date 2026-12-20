# Kzhento

> 由 ZIT 小圳工作室打造的基于 Kubuntu 的操作系统，源自 [ZhenTo](https://github.com/zitzhen/zhenTo)。

[English](README.md) · [简体中文](README_zh-cn.md) · [繁體中文](README_zh-tw.md)

Kzhento 是一款基于 **Kubuntu 26.04.1 LTS "Resolute Raccoon"** 定制的 Linux 发行版。本仓库的代码复制自 ZhenTo：其 shell 脚本对原版桌面镜像进行品牌重塑，预装了一组开发工具，并生成可直接写入 U 盘的 **仅 UEFI** 启动/安装 ISO 镜像。

整个镜像由 shell 脚本组装完成——旧的 Cubic 依赖已被移除。从解压官方 ISO、在 `chroot` 中打补丁，到重新打包成可启动镜像，一切都可以在本仓库中复现。

> **关于源代码的说明：** 脚本本身未做任何修改。其中的运行时字符串（`/etc/os-release`、GRUB 菜单）仍沿用 ZhenTo/Ubuntu 的标识。`BASE_ISO` 没有默认值，构建时请传入你自己的 Kubuntu ISO。

| | |
|---|---|
| **当前版本** | 0.1.0 |
| **基础镜像** | Kubuntu 26.04.1 Desktop（amd64） |
| **固件** | 仅 UEFI（不支持传统 BIOS） |
| **许可证** | [AGPL-3.0-only](LICENSE) |
| **主页** | https://github.com/zitzhen/Kzhento |
| **问题反馈** | https://github.com/zitzhen/Kzhento/issues |

---

## 目录

- [特性](#特性)
- [仓库结构](#仓库结构)
- [构建 ISO](#构建-iso)
  - [准备工作](#准备工作)
  - [快速构建](#快速构建)
  - [构建模式](#构建模式)
  - [环境变量](#环境变量)
- [使用 ISO](#使用-iso)
- [下载发行版](#下载发行版)
- [测试](#测试)
- [持续集成](#持续集成)
- [参与贡献](#参与贡献)
- [许可证与致谢](#许可证与致谢)

---

## 特性

- **品牌重塑** —— `/etc/os-release` 和 GRUB 启动菜单是 Kzhento 的品牌入口（当前仍沿用继承而来的 ZhenTo 字样）。
- **预置 Logo** —— 构建时从 [kzhento-icon](https://github.com/zitzhen/kzhento-icon) 下载 Kzhento Logo（固定 commit + SHA256 校验），安装到 `/usr/share/backgrounds/kzhento/`，仓库中不再存放二进制图片。
- **默认壁纸** —— 移除自带的 Kubuntu 壁纸（`Kubuntu`、`Kubuntu Black`、`Kubuntu Light`），并把镜像内已有的 `Patak`（Áron Kovács，寒溪，来自 `plasma-workspace-wallpapers`）设为默认：同时改写 look-and-feel 的 `defaults`、布局脚本与锁屏配置。镜像内还会安装 `/etc/dpkg/dpkg.cfg.d/` 下的 dpkg 路径过滤器，即使日后升级或重装 `kubuntu-wallpapers`，这些 Kubuntu 壁纸也不会被解包回来。
- **登录屏幕（SDDM）去品牌** —— 将 SDDM 切换至上游 `breeze` 主题，通过 `theme.conf.user` 把背景设为 `plasma-workspace-wallpapers` 内置的 `Path`（Risto Saukonpää，林道，可通过 `SDDM_WALLPAPER` 覆盖），并移除自带的 `kubuntu` / `kubuntu-light` SDDM 主题且以 `/etc/dpkg/dpkg.cfg.d/zhento-sddm` 阻止后续升级将其解包回来。
- **移除自带的 Kubuntu 桌面快捷方式** —— 新装的 Kubuntu 桌面上那两个网页快捷方式（「Kubuntu Website」「HOW-TO Guides」）会被移除，同时移除它们指向的应用菜单条目、以及把它们复制回桌面的 `kubuntu-restore-desktop-links` 工具；`/etc/dpkg/dpkg.cfg.d/` 下的 dpkg 路径过滤器保证升级后也不会被解包回来。
- **仅 UEFI 镜像** —— 向 ISO 追加单个 EFI 系统分区，并使用 `xorriso` 生成启动项。
- **预装开发工具** —— `curl`、`git`、`zsh` 和 [patchsplit](https://github.com/zitzhen/patchsplit)（来自 `ppa:zitzhen/patchsplit` PPA）。
- **所有账户使用 zsh** —— 已有账户切换为 `/bin/zsh` 并安装启用 Starship 的 `.zshrc`，`/etc/default/useradd` 让新建账户使用同一 shell。
- **Kzhento 桌面安装器** —— 来自 [zhento-desktop-install](https://github.com/zitzhen/zhento-desktop-install) 的 `ubuntu-desktop-bootstrap` snap 被预置到镜像中。在真实系统中直接安装；在 `chroot` 内则通过一次性 systemd 服务在首次启动时完成安装。
- **感知分层的补丁机制** —— 仅修改默认安装源的基础 squashfs 层，语言层和 enhanced-secureboot 覆盖层保持不变。
- **校验和与验证** —— 重新生成 `md5sum.txt`，CI 为每个发行版发布 MD5 和 SHA256 校验文件。
- **自动化 CI** —— Pull Request 由 lint/单元测试把关；tag 构建会生成 GitHub 草稿 Release，并拆分为小于 2 GB 的压缩包。

## 仓库结构

```text
.
├── build.sh                  # 主 ISO 构建脚本（解压 → chroot → 重新打包）
├── edit-grub/
│   ├── grub.cfg              # GRUB 菜单（Kzhento 品牌；沿用 ZhenTo 菜单项）
│   └── replace-grub.sh       # 将菜单写入目标 grub.cfg（自动备份）
├── edit-os-release/
│   ├── os-release            # /etc/os-release 品牌信息（Kzhento；沿用原有值）
│   ├── edit.sh               # 将文件写入 /etc/os-release
│   ├── kcm-about-distrorc    # 「关于本系统」页面（名称、版本、Logo、网站）
│   └── edit-about-system.sh  # 将 rc 文件写入 /etc/xdg
├── edit-terminal/
│   └── edit-terminal.sh      # 将所有已有账户切换为 zsh 并安装 Kzhento 的 .zshrc
├── edit-logo.sh/
│   ├── edit-logo.sh          # 构建时下载并安装 Kzhento Logo
│   ├── edit-pixmaps.sh       # 用 Kzhento 字标替换 /usr/share/pixmaps/ubuntu-logo-text-dark.png
│   └── edit-icons.sh         # 替换 start-here-kde 图标（「关于本系统」与启动器）
├── edit-avatar/
│   └── edit-avatar.sh        # 替换默认头像（/etc/skel/.face、SDDM 登录界面）并移除 Kubuntu 头像
├── edit-plymouth/
│   ├── render.py             # 由 Logo 渲染开机素材、图标母版与字标
│   ├── plymouth/minimal.plymouth # Kzhento 开机主题（two-step 模块）
│   ├── edit-plymouth.sh      # 将主题与素材安装到目标根目录
│   └── select-theme.sh       # 选定主题并重建 initramfs（需 root）
├── edit-notification/
│   ├── po/                   # kubuntu-notification-helper 的 Kzhento 语言包（en、zh_CN）
│   ├── plasma-welcome/       # K-Zhento 的欢迎中心首页
│   ├── edit-notification.sh  # 安装语言包并重命名启动项
│   └── edit-welcome.sh       # 替换 plasma-welcome 首页
├── edit-wallpaper/
│   ├── set-default-wallpaper.sh     # 将镜像内的壁纸 kpackage 设为默认（look-and-feel、布局、锁屏）
│   └── remove-kubuntu-wallpapers.sh # 移除自带的 Kubuntu 壁纸，并用 dpkg 路径过滤器阻止其被解包回来
├── edit-sddm/
│   └── edit-sddm.sh                 # 将 SDDM 切至 Breeze + Path 壁纸，并移除自带的 Kubuntu SDDM 主题
├── edit-desktop-links/
│   └── remove-kubuntu-desktop-links.sh # 移除自带的两个 Kubuntu 桌面快捷方式、对应菜单项与还原工具
├── edit-etc-default-useradd/
│   ├── edit-etc-default-useradd.sh # 向 /etc/default/useradd 写入 SHELL=/bin/zsh（新建账户）
│   ├── useradd               # Kzhento 的 /etc/default/useradd
│   └── .zshrc                # Kzhento 的 ~/.zshrc（Starship 提示符）
├── edit-login-shell/
│   ├── edit-adduser-conf.sh  # 向 /etc/adduser.conf 追加 DSHELL=/bin/zsh（live 会话）
│   ├── adduser.conf          # Kzhento 的 /etc/adduser.conf 片段
│   └── edit-calamares-users.sh # 把 Calamares 用户模块的登录 shell 指向 zsh（装机账户）
├── edit-hostname/
│   ├── edit-hostname.sh      # 校验主机名并写入 /etc/hostname
│   └── hostname              # Kzhento 的 /etc/hostname
├── edit-hosts/
│   ├── edit-hosts.sh         # 安装 /etc/hosts（拒绝空载荷）
│   └── hosts                 # Kzhento 的 /etc/hosts（localhost + 127.0.1.1 kzhento）
├── edit-casper/
│   ├── edit-casper.sh        # 写入 /etc/casper.conf（live 会话的主机名与用户名）
│   └── casper.conf           # Kzhento 的 live 身份（HOST/USERNAME/FLAVOUR 三项全固定）
├── install-app/
│   ├── ppa.list              # 构建时启用的额外 PPA
│   ├── curl.sh, git.sh, zsh.sh, patchsplit.sh
│   └── Installer.sh          # 桌面安装器（snap）配置
├── scripts/
│   └── download-release.*    # 下载 GitHub Release 的全部资产（sh / ps1 / cmd）
├── tests/                    # 分层冒烟测试（详见 tests/README.md）
└── .github/                  # Issue/PR 模板、CI 工作流、自动标签
```

## 构建 ISO

### 准备工作

- 一台以 **root** 身份运行的 Linux 主机（需要 `chroot` 和挂载操作）。
- 以下命令：`xorriso`、`unsquashfs`、`mksquashfs`、`rsync`、`dd`、`awk`（在 Ubuntu/Kubuntu 上：`sudo apt-get install xorriso squashfs-tools rsync`）。
- Kubuntu 26.04.1 桌面基础 ISO，需带分层 squashfs 和 `casper/install-sources.yaml` 文件。
- 至少 **25 GB** 可用磁盘空间（峰值占用约 23 GB）。

### 快速构建

```bash
# 1. 只读预检：root、命令、基础 ISO、空间、输入文件、版本一致性
sudo BASE_ISO=/path/to/kubuntu-26.04.1-desktop-amd64.iso ./build.sh --check

# 2. 构建 ISO
sudo BASE_ISO=/path/to/kubuntu-26.04.1-desktop-amd64.iso ./build.sh
```

成功后会在 `out/` 下生成 `kzhento-<VERSION>-amd64.iso` 及其 `kzhento-<VERSION>-amd64.md5`。除非设置 `KEEP_WORK=1`，否则 `work/` 下的中间文件会被清除。

> **注意：** `BASE_ISO` 没有默认值，上面两条命令都必须显式提供。缺少时构建会在开始时直接停下并提示 `BASE_ISO is not set`，而不是报一个你从未见过的路径。

### 构建模式

| 命令 | 说明 |
|---|---|
| `sudo ./build.sh` | 完整构建：解压 ISO → 添加 PPA → 在 `chroot` 中安装应用 → 品牌重塑 → 重新打包 → 验证 |
| `sudo ./build.sh --check` | 只读预检。在进行任何 apt/PPA 或文件系统更改之前退出 |
| `sudo ./build.sh --apps-only` | 仅运行 `install-app/*.sh` —— 适用于 `chroot` 内或正在运行的系统 |

### 环境变量

| 变量 | 默认值 | 用途 |
|---|---|---|
| `BASE_ISO` | *（必填，无默认值）* | 源 Kubuntu 桌面 ISO；未设置时构建立即停止 |
| `VERSION` | `0.1.0` | 产品版本（写入 ISO 名称和 `os-release`） |
| `VOLID` | `Kzhento <VERSION> amd64` | ISO 卷标（截断为 32 个字符） |
| `WORK_DIR` | `<repo>/work` | 中间构建目录 |
| `OUT_DIR` | `<repo>/out` | ISO 输出目录 |
| `PATCH_LAYERS` | `auto` | `auto` 或以空格分隔的待修改 casper 层文件列表 |
| `KEEP_WORK` | `0` | 设为 `1` 以保留中间文件用于调试 |
| `SQUASHFS_COMP` | 继承原值 | Squashfs 压缩算法（`zstd` 比 `xz` 快得多） |
| `SQUASHFS_BLOCK` | 继承原值 | Squashfs 块大小（通常为 `131072`） |
| `WALLPAPER` | `Patak` | 设为默认的壁纸 kpackage 名称；自带的 Kubuntu 壁纸无论如何都会被移除 |
| `SDDM_WALLPAPER` | `Path` | 登录屏幕（SDDM Breeze 主题）使用的壁纸 kpackage 名称 |

如果 `VERSION` 与 `edit-os-release/os-release` 中的版本不一致，构建脚本将拒绝运行，从而确保品牌信息不会与版本号脱节。

### 默认 Shell

镜像上的每个账户都使用 **zsh**，Starship 提示符由 `~/.zshrc` 初始化：

- `edit-terminal/edit-terminal.sh` 在 `chroot` 内运行并重写 `/etc/passwd`：`root` 与所有普通账户（uid ≥ 1000）的登录 shell 改为 `/bin/zsh`。系统账户以及已固定为 `nologin`/`false` 的账户保持不变。
- 同一脚本把 `edit-etc-default-useradd/.zshrc` 安装到 `/etc/skel/.zshrc` 以及每个已存在的家目录。原有 `.zshrc` 会保留为 `.zshrc.bak.<时间戳>`，新装文件的 uid/gid 归属于对应账户。
- `edit-etc-default-useradd/edit-etc-default-useradd.sh` 以 `SHELL=/bin/zsh` 整体覆盖 `/etc/default/useradd`（不做合并），因此安装器、`useradd` 或 `adduser` 之后新建的账户也默认使用 zsh。

两个脚本也可对真实系统或已解包的根目录运行：`sudo ./edit-terminal/edit-terminal.sh [<root>]` 与 `sudo ./edit-etc-default-useradd/edit-etc-default-useradd.sh [<target>]`。两者都不会被包含进最终镜像。

### 品牌替换

Kubuntu 自带的视觉元素在九个位置被替换，每个位置对应 `build.sh` 在解包层内执行的一步。另有六步设置的是镜像身份或默认值而非视觉元素，运行方式相同：

| 位置 | 由什么控制 | 对应步骤 |
|---|---|---|
| 桌面壁纸（默认值与可选壁纸） | `look-and-feel/*/contents/{defaults,layouts}`、`kscreenlockerrc`、`/usr/share/wallpapers` | `edit-wallpaper/set-default-wallpaper.sh`，随后 `remove-kubuntu-wallpapers.sh` |
| 登录屏幕（SDDM） | `/etc/sddm.conf.d/kde_settings.conf`、`/usr/share/sddm/themes/breeze/theme.conf.user`、`/etc/dpkg/dpkg.cfg.d/zhento-sddm` | `edit-sddm/edit-sddm.sh` |
| 开机画面（Plymouth） | `/usr/share/plymouth/themes/minimal` + `default.plymouth` | `edit-plymouth/edit-plymouth.sh`，随后 `select-theme.sh` |
| `/usr/share/pixmaps` 里的发行版字标 | `ubuntu-logo-text-dark.png` | `edit-logo.sh/edit-pixmaps.sh` |
| 发行版图标（`start-here-kde`） | 各图标主题的 `places/*/start-here-kde.*` | `edit-logo.sh/edit-icons.sh` |
| 欢迎中心通知 | `kubuntu-notification-helper.mo` 语言包 | `edit-notification/edit-notification.sh` |
| 欢迎中心首页 | `plasma-welcome/extra-pages/01-Kubuntu.qml`（备份与字标在 `extra-pages/kzhento/`） | `edit-notification/edit-welcome.sh` |
| 「关于本系统」页面 | `/etc/xdg/kcm-about-distrorc` | `edit-os-release/edit-about-system.sh` |
| 任务栏启动器（Kickoff）按钮 | `start-here-kubuntu` 图标 | `edit-logo.sh/edit-icons.sh` |
| 默认头像（新账户 + 登录界面） | `/etc/skel/.face`、`/usr/share/sddm/themes/*/faces/.face.icon`、`/usr/share/plasma/avatars/kzhento.png` | `edit-avatar/edit-avatar.sh` |
| 自带的桌面快捷方式（「Kubuntu Website」「HOW-TO Guides」） | `/etc/skel/Desktop`、`/usr/share/applications`、`/usr/bin/kubuntu-restore-desktop-links` | `edit-desktop-links/remove-kubuntu-desktop-links.sh` |
| 主机名 | `/etc/hostname` | `edit-hostname/edit-hostname.sh` |
| 本机名解析 | `/etc/hosts`（`127.0.1.1`） | `edit-hosts/edit-hosts.sh` |
| live 会话的主机名与用户名 | `/etc/casper.conf`（`HOST`、`USERNAME`、`FLAVOUR`） | `edit-casper/edit-casper.sh` |
| live 用户的登录 shell | `/etc/adduser.conf`（`DSHELL`） | `edit-login-shell/edit-adduser-conf.sh` |
| 装机账户的登录 shell | `/etc/calamares/modules/users.conf`（`user.shell`） | `edit-login-shell/edit-calamares-users.sh` |

- 「默认壁纸」并不是一项设置。`edit-wallpaper/set-default-wallpaper.sh` 会同时改写 Plasma 读取壁纸的三个地方：look-and-feel 的 `[Wallpaper] Image=`、生成新账户 `appletsrc` 的布局脚本（Kubuntu 的主题把自家壁纸和昼夜标记写死在那里）、以及锁屏的 `[Greeter][Wallpaper]` 段。脚本只改动指向自带 Kubuntu 壁纸（或目标壁纸自身）的条目，Breeze 自己的 `Next` 默认值保持不变。随后 `remove-kubuntu-wallpapers.sh` 删除三个 `kubuntu-wallpapers` kpackage，并安装 dpkg **路径过滤器**（`/etc/dpkg/dpkg.cfg.d/zhento-wallpapers`）——只删目录的话，下次升级或重装 `kubuntu-wallpapers` 会把它们解包回来，而该包是 `kubuntu-settings-desktop` 的硬依赖，无法直接卸载。`WALLPAPER=<名称>` 可换成镜像内任意已安装的 kpackage。

开机素材由 Logo 现场渲染而非随仓库提供，因此始终与品牌一致：`edit-plymouth/render.py` 生成白墨透明的整幅水印（显示在开机画面底部）、48×48 的转圈帧与 512×512 的图标母版（后两者取自同一块带圆环的「Kz」），以及 1024×309 的欢迎中心字标。水印与转圈帧按黑底重新着色（炭灰墨迹改白、保留蓝色点缀），图标母版与字标保留 Logo 自身的颜色，因为它们显示在浅色桌面上。`tests/render.test.sh` 校验这四种输出。

「关于本系统」页面**不接受图片路径**：`kcm_about-distro` 把 `LogoPath` 交给 `QIcon::fromTheme()`，而它只解析图标*名称*。所以该页面的 Logo 就是这个 `start-here-kde` 图标，把它换成 Kzhento 的是 `edit-logo.sh/edit-icons.sh`。该脚本为 Breeze、Breeze Dark 与 hicolor 的每个尺寸目录（16 px 到 512 px，含 HiDPI 变体）写入 PNG，并把系统自带的 KDE SVG 保留为 `start-here-kde.svg.zhento-orig` 后**删除**——只遮挡不删除的话，偏好 SVG 的加载器仍会退回原图。

任务栏启动器是**另一个图标名** `start-here-kubuntu`：Kubuntu 的默认面板（`org.kubuntu.desktop.defaultPanel`）会把 `icon=start-here-kubuntu` 写进 kickoff 组件，kubuntu-settings 还在每次登录时重新强调同一个名字，所以在此之前任务栏按钮一直画着圆形的 Kubuntu 徽标，而「关于本系统」页面和应用启动器图标早已换掉。它的自带素材只有 `breeze/places/16` 里的一个 SVG（外加一个 `.svgz` 孪生文件），`breeze-dark/places/16` 与 `hicolor/scalable/places` 则是指向它的链接——按钮很小，所以解析到的是 16 px 的 PNG。同一次 `edit-icons.sh` 运行会把该名字的图标装进每个声明的尺寸目录、把自带 SVG 留为 `start-here-kubuntu.svg.zhento-orig`、删除 `.svgz`，并移除跨主题链接：它们指向的正是被删除的那个文件，而且只要链接残留，hicolor 的 scalable 回退就会让这个名字继续解析到旧徽标。`tests/edit-icons.test.sh` 与两道发布闸门都同时覆盖两个名字。

改动这部分时需要注意：
头像不是一项设置，而是**公共的默认文件**：accountsservice 的用户模板（`/usr/share/accountsservice/user-templates/administrator`）写着 `Icon=${HOME}/.face`，所以将来每一个新账户——user-setup 建的 live 用户、Calamares 在装机时建的账户——都会把 `/etc/skel/.face` 复制进家目录。自带 Kubuntu 的这份文件与 `/usr/share/plasma/avatars/kubuntu-bug.png`（圆形蓝色齿轮）是**同一张图**（PNG 重新编码过，所以并非逐字节相同），这就是为什么新建的账户不管叫什么，头像永远是那个徽标。`edit-avatar/edit-avatar.sh` 因此要改三处：`/etc/skel/.face`（512×512，保留 `.face.icon` 软链）、每个带 `faces/` 的 SDDM 主题下的 `.face.icon`、以及新增的相册条目 `/usr/share/plasma/avatars/kzhento.png`——最后这一项就是「更改头像」按钮里能选到它的原因，因为 plasma-workspace 的 users KCM 是递归扫描 `plasma/avatars` 下所有 `*.png`/`*.jpg` 来填相册的。头像素材由 `render.py` 渲染的 512 px 图标母版套上品牌蓝圆盘生成：Plasma 与登录界面都会把它裁成圆形并缩到 16–48 px，透明底的细圆环在那个尺寸下会糊掉。

`kubuntu-bug.png` 是**被删除**而不是只被遮挡，因为这一步的目的就是让 Kubuntu 徽标不再出现在任何可选位置。该文件属于 `kubuntu-settings-desktop`，所以还需要 `/etc/dpkg/dpkg.cfg.d/zhento-avatar` 这条路径过滤器，否则下次升级或重装会把文件解包回来；过滤器只点名这**一个文件**，因为同目录下的 Konqi 头像与 `photos/` 相册是 KDE 的素材，排除整个目录会在下次解包时把它们清空。删除时还必须处理两个连带点：`/etc/xdg/kcm-about-distrorc` 与 `kubuntu-settings-desktop` 自带的那份副本都把这个路径写成 `LogoPath`，悬空的路径会让「关于本系统」页面的 Logo 变空白（前者由 `edit-about-system.sh` 已经改成 `start-here-kde`，后者由这一步一并改写）。

自带的桌面快捷方式不是「一个图标」，而是牵连三层文件。全新 Kubuntu 桌面只画两个图标——「Kubuntu Website」与「HOW-TO Guides」，来自 `/etc/skel/Desktop` 里指向 `/usr/share/applications` 的软链，这些文件都属于 `kubuntu-settings-desktop`。因为它们是指向应用菜单的软链，只删桌面那两份会留下两个点开什么都没有的菜单条目，*同时*用户还能把启动器再拖回桌面；所以 `edit-desktop-links/remove-kubuntu-desktop-links.sh` 连菜单条目一起删。同一个包还带着 `/usr/bin/kubuntu-restore-desktop-links` 及其菜单项，它唯一的工作就是把这两个软链复制回当前用户的桌面——软链删掉之后它会用自己的前置断言报错并退出 1，留着就是一个只会失败的功能，因此一并移除。`/etc/dpkg/dpkg.cfg.d/zhento-desktop-links` 把这六个路径挡在后续解包之外，且点的是**单个文件**而不是那两个目录：`/etc/skel/Desktop` 与 `/usr/share/applications` 里还有镜像要保留的其它条目。`/etc/passwd` 里每个带家目录的账户也会被清理——正常情况是空操作，因为自带镜像里并没有普通账户——但只删软链：同名普通文件是用户自己放的启动器。`/etc/skel/Desktop` 里也不留 `.zhento-orig`：备份文件本身会以文件图标出现在桌面上，正是这步要消掉的东西。

- 欢迎中心是**两个独立的表面**。`kubuntu-notification-helper` 只负责弹出打开它的*通知*，其文案来自本仓库覆盖的 gettext 语言包；窗口的*内容*则是 `plasma-welcome` 的 `extra-pages/01-Kubuntu.qml`，标题、正文与两张图片都写死在 QML 里，而且上游对未翻译的源语言**没有** `plasma-welcome` 语言包，根本没有 msgid 可覆盖。只改通知的结果就是一个标题为 K-Zhento、内容却是 Kubuntu 导览的窗口——0.1.0 镜像正是如此。`edit-welcome.sh` 原地替换该页面并把原版留为 `extra-pages/kzhento/01-Kubuntu.qml.zhento-orig`；新页面用 `render.py` 渲染的字标，并去掉了 Donate 徽章（没有对应的 K-Zhento 募捐活动，指向别处会更糟）。
- 页面**按原文件名原地替换**，这一步装的其他东西一律放进 `extra-pages/kzhento/`。plasma-welcome **并不**枚举 `extra-pages/*.qml`：`App::distroPages()` 列出的是 `QDir::Files`（没有任何文件名过滤），`Main.qml` 再把每个条目交给 `Qt.createComponent()`，而 Qt 按**内容**而不是扩展名选择解析器。也就是说，只要 `extra-pages/` 顶层有一个非隐藏、非目录的条目，它就是一页，叫什么名字都一样。0.1.0 时期的脚本把原版备份（`01-Kubuntu.qml.zhento-orig`，内容是完全合法的 QML）和字标（`kzhento-logo.png`）写在页面旁边，于是导览依次显示：K-Zhento 页、原版 Kubuntu 页、以及 PNG 的「此页面无法加载」错误页。任何形如 `*.qml` 的断言都发现不了它，因为这三个文件单独看都正确。现在两道闸门（`tests/lib/welcome-pages.sh`，由 `verify-artifact.sh` 与 `release-iso-probe.sh` 共用）按 plasma-welcome 的方式枚举该目录，安装脚本也会把旧版本留下的越界文件搬走。
- 系统自带的 Breeze 里，`places/@2x` 与 `@3x` 目录是**指向普通目录的符号链接**，因此多个图标名会解析到同一个目录。`edit-icons.sh` 按真实路径去重并取其中最大的尺寸；若逐个名字写入，最终会在主题按 16 px 读取的目录里留下 48 px 的图。
- 系统自带 `spinner` 主题里的 `watermark.png` 是 **dpkg 符号链接**，指向 `/usr/share/pixmaps/ubuntu-logo-text-dark.png`。`edit-plymouth.sh` 会把它换成普通文件，使开机画面不再依赖那张 pixmap；`edit-pixmaps.sh` 则把上游文件保留为 `.zhento-orig`。
- Kzhento 主题使用 `two-step` 模块，绘制的是自己 `ImageDir` 里的 `animation-*.png`；系统自带 `spinner` 主题的 `throbber-*.png` 是该主题脚本的素材，**不会**被复制过来。`edit-plymouth.sh` 把渲染出的图标安装为 `animation-0001.png`，`tests/plymouth-payload.test.sh` 负责保证主题文件与安装脚本一致。
- 电脑主机自己的开机 Logo 要保留：`two-step` 只在 `UseFirmwareBackground` 为 true 时才绘制固件图像（`/sys/firmware/acpi/bgrt/image`），而该键默认关闭。系统自带的 Kubuntu 主题在 `[two-step]` 与每个阶段小节里都设了它，`minimal.plymouth` 同样如此；漏掉这个键会让 OEM Logo 静默消失、只剩黑底。`tests/plymouth-payload.test.sh` 断言该键出现在模块会读取的每一处。
- 主题只有在被**打进 initramfs** 之后才会出现在开机画面上，所以 `select-theme.sh` 放在最后执行——它需要 `/proc` 与 `/sys`，只能在 chroot 拆掉之后跑。

当某一步的输入不存在时，该步会以警告跳过而不是直接失败，因此不含 KDE 的镜像也能正常构建。


登录 shell 也是同样的分裂结构，这也正是为什么 `/etc/default/useradd` 写着 `SHELL=/bin/zsh` 的镜像仍然给出 bash 登录。这里有三条创建账户的路径，任意两条读的都不是同一个文件：

| 账户 | 由谁在何时创建 | 读哪个文件 |
|---|---|---|
| root 与镜像内置账户 | `build.sh` 自身 | `/etc/passwd`（`edit-terminal/edit-terminal.sh` 重写） |
| live 会话用户 | `user-setup` → `adduser(8)` | `/etc/adduser.conf`（`DSHELL=`） |
| 安装过程创建的账户 | Calamares | `/etc/calamares/modules/users.conf`（`user.shell`） |

`/etc/default/useradd`（`SHELL=`）只被 `useradd(8)` 读取，而后两条路径都到不了它。`adduser` 在 `DSHELL` 保持注释时回落到 Perl 侧的 `dshell => "/bin/bash"`——原版文件正是这样；`calamares-settings-kubuntu` 则明确写着 `shell: /bin/bash`，注释说明这是固定值而非交由 Calamares 推断。因此 `edit-login-shell/` 两个文件都改。两者都是**追加或在原位改写**而非整体覆盖，因为原版文件还带着 UID/GID 区间、家目录规则、`USERGROUPS`、`sudoersGroup`、`defaultGroups` 与密码策略，这些都必须保留；两个步骤也都幂等，重建不会多出第二行 `DSHELL=`。`tests/login-shell.test.sh` 覆盖全部三处，断言原版设置未被破坏，并钉住 Calamares 那一步必须排在 chroot 的 `install-app` 之后——那些模块正是由它解包出来的。
## 使用 ISO

1. **写入 U 盘**（请将 `/dev/sdX` 替换为你的实际设备——此操作会清空该设备）：

   ```bash
   sudo dd if=kzhento-<VERSION>-amd64.iso of=/dev/sdX bs=4M status=progress oflag=sync
   ```

2. **启动**目标机器并进入 UEFI 模式，选择 U 盘。不支持传统 BIOS 启动。
3. 选择 **Try or Install KzhenTo**（若遇到显卡驱动问题则选择 **KzhenTo (safe graphics)**）——GRUB 菜单项继承自 ZhenTo——然后运行桌面安装器。

## 下载发行版

GitHub Release 的资产被拆分为 1800 MB 的压缩分卷，以低于每个文件 2 GB 的限制。按如下方式合并并校验：

```bash
unzip kzhento-<VERSION>-amd64.iso.zip
sha256sum -c kzhento-<VERSION>-amd64.iso.sha256
```

仓库提供了辅助脚本，可通过 GitHub CLI 下载某个发行版的**全部**资产（包括草稿）：

```bash
# 需要：gh auth login（下载草稿需要写权限）
./scripts/download-release.sh v0.1.0
./scripts/download-release.sh v0.1.0 zitzhen/Kzhento ./out   # 显式指定仓库和输出目录
```

Windows 用户可使用 `scripts\download-release.ps1`（PowerShell）或 `scripts\download-release.cmd`。

## 测试

分层检查按成本从低到高排列。较低层是 PR 的强制门禁，较高层在构建/发布期间作为补充验收。

| 层级 | 命令 | 依赖 | 阻断 PR |
|---|---|---|---|
| 单元测试 / 版本一致性 | `node --test tests/*.test.js` 和 `bash tests/check-version-consistency.sh` | Node.js 22+；无需 root、无需网络 | 是 |
| 预检（mock） | `bash tests/preflight.test.sh` | bash；无需 root、无需网络 | 是 |
| 登录终端 | `bash tests/terminal.test.sh` | bash；无需 root、无需网络 | 是 |
| 素材渲染（开机画面 + 发行版图标） | `bash tests/render.test.sh`、`bash tests/edit-icons.test.sh` | bash、Python 3 + Pillow、`logo/kzhento_transparent.png`（缺失则跳过）；无需 root、无需网络 | 是 |
| 产物验证 | `bash tests/verify-artifact.sh <iso> <version>` | `xorriso`、`unsquashfs`、`md5sum`、`sha256sum` | 否（在 build job 内阻断构建） |
| VM 启动冒烟 | `bash tests/vm-smoke.sh <iso> [超时秒数]` | `qemu-system-x86_64`、OVMF | 否（仅供参考） |

一次性运行本地门禁检查：

```bash
node --test tests/*.test.js
bash tests/check-version-consistency.sh
bash tests/preflight.test.sh
bash tests/terminal.test.sh
bash tests/render.test.sh
bash tests/edit-icons.test.sh
```

详情与安全注意事项见 [tests/README.md](tests/README.md)。

## 持续集成

| 工作流 | 触发条件 | 用途 |
|---|---|---|
| `pr-check.yml` | 每次 Pull Request | 语法检查、单元测试、版本一致性、shellcheck、actionlint、gitleaks、非 root 预检 |
| `dco.yml` | push 和 PR | 强制 `Signed-off-by` 签署（开发者来源认证 DCO） |
| `build-iso.yml` | `v*` tag 或手动触发 | 预检 → 构建 → 上传 ISO 产物，再验证 → 拆分 → 发布草稿（`build` 与 `release` 是两个 job，上传失败可只重跑发布而不重建镜像） |
| `vm-smoke.yml` | `v*` tag 或手动触发 | 参考性 QEMU + OVMF 启动检查（`continue-on-error`） |
| `auto-label.yml` | PR 活动 | 自动添加标签 |

## 参与贡献

详细流程见[贡献指南](CONTRIBUTING_zh-cn.md)（Issue 规范、DCO 签署、版本一致性、测试与 PR 检查清单）。

1. Fork https://github.com/zitzhen/Kzhento，从 `main` 创建分支。
2. 进行改动，并保持版本在 `build.sh`、`edit-os-release/os-release` 和 `.github/workflows/build-iso.yml` 三处一致。
3. 运行上述本地检查。
4. 提交时带上 DCO 签署：

   ```bash
   git commit -s -m "feat: describe your change"
   ```

   签署邮箱必须与提交作者/提交者邮箱一致，且不得使用 GitHub 的 `noreply` 地址。
5. 发起 Pull Request。选择[英文](.github/PULL_REQUEST_TEMPLATE/english.md)或[中文](.github/PULL_REQUEST_TEMPLATE/chinese.md)模板，并确保所有必需检查通过。

欢迎通过 `.github/ISSUE_TEMPLATE/` 中的模板提交 Bug 报告和功能建议。

## 许可证与致谢

本项目采用 **GNU Affero General Public License v3.0 only** 许可证 —— 详见 [LICENSE](LICENSE)。

由 **ZIT 小圳工作室** 创建。Kzhento 源自 [ZhenTo](https://github.com/zitzhen/zhenTo)；本仓库的代码复制自该项目，且未做任何修改。

- 作者 / 维护者： Oliver Lin <oliver@liuxiaozhen.dev>
- 贡献者：见 [CONTRIBUTORS](CONTRIBUTORS)
- 上游主页：https://zitzhen.cn/
- 项目主页：https://github.com/zitzhen/Kzhento
