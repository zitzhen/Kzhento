# Kzhento

> 由 ZIT 小圳工作室打造的基於 Kubuntu 作業系統，源自 [ZhenTo](https://github.com/zitzhen/zhenTo)。

[English](README.md) · [简体中文](README_zh-cn.md) · [繁體中文](README_zh-tw.md)

Kzhento 是一款基於 **Kubuntu 26.04.1 LTS "Resolute Raccoon"** 客製化的 Linux 發行版。本儲存庫的程式碼複製自 ZhenTo：其 shell 腳本重新塑造了原始桌面映像的品牌形象，預裝了一組開發工具，並產生可直接寫入 USB 隨身碟的 **僅 UEFI** 開機／安裝 ISO 映像。

整個映像由 shell 腳本組裝完成——舊有的 Cubic 依賴已被移除。從解壓官方 ISO、在 `chroot` 中修補，到重新封裝成可開機映像，一切都能在本儲存庫中重現。

> **關於原始碼的說明：** 腳本本身未做任何修改。其中的執行期字串（`/etc/os-release`、GRUB 選單）仍沿用 ZhenTo/Ubuntu 的識別。`BASE_ISO` 沒有預設值，建置時請傳入你自己的 Kubuntu ISO。

| | |
|---|---|
| **目前版本** | 0.1.0 |
| **基礎映像** | Kubuntu 26.04.1 Desktop（amd64） |
| **韌體** | 僅 UEFI（不支援傳統 BIOS） |
| **授權** | [AGPL-3.0-only](LICENSE) |
| **首頁** | https://github.com/zitzhen/Kzhento |
| **問題回報** | https://github.com/zitzhen/Kzhento/issues |

---

## 目錄

- [特色](#特色)
- [儲存庫結構](#儲存庫結構)
- [建置 ISO](#建置-iso)
  - [準備工作](#準備工作)
  - [快速建置](#快速建置)
  - [建置模式](#建置模式)
  - [環境變數](#環境變數)
- [使用 ISO](#使用-iso)
- [下載發行版](#下載發行版)
- [測試](#測試)
- [持續整合](#持續整合)
- [參與貢獻](#參與貢獻)
- [授權與致謝](#授權與致謝)

---

## 特色

- **品牌重塑** —— `/etc/os-release` 與 GRUB 開機選單是 Kzhento 的品牌入口（目前仍沿用繼承而來的 ZhenTo 字樣）。
- **內建 Logo** —— 建置時從 [kzhento-icon](https://github.com/zitzhen/kzhento-icon) 下載 Kzhento Logo（固定 commit + SHA256 檢查），安裝至 `/usr/share/backgrounds/kzhento/`， repository 中不再存放二進位圖片。
- **歡迎中心** —— 不只換掉開啟視窗的通知（`kubuntu-notification-helper` 語言包），也換掉視窗內容：`plasma-welcome` 的 `extra-pages/01-Kubuntu.qml` 把 Kubuntu 標題、內文與兩張圖都寫死在 QML 裡，上游對未翻譯的來源語言沒有語言包可覆寫，因此由 `edit-notification/edit-welcome.sh` 原地取代該頁，原版備份與字標放在子目錄 `extra-pages/kzhento/`。plasma-welcome 會把 `extra-pages/` 頂層**每一個**非目錄檔案都當成一頁載入（`QDir::Files`，沒有副檔名過濾；Qt 依內容而非副檔名解析），放在頁面旁邊的備份與 PNG 因此會變成導覽裡多出來的兩頁。
- **發行版圖示** —— `start-here-kde` 換成 Kzhento 圓環「Kz」標記：它是「關於此系統」頁面顯示的 Logo（該頁只接受圖示*名稱*，由 `QIcon::fromTheme()` 解析），也是 Plasma 應用程式啟動器所用的圖示名。由 `edit-logo.sh/edit-icons.sh` 為 Breeze、Breeze Dark 與 hicolor 的每個尺寸目錄寫入 PNG，並移除原本的 KDE SVG（保留為 `.zhento-orig`）。
- **任務列啟動器（Kickoff）** —— Kubuntu 面板寫入的是另一個圖示名 `start-here-kubuntu`（`org.kubuntu.desktop.defaultPanel` 寫入 kickoff 組態，kubuntu-settings 每次登入再次強調），因此換掉 About 頁之後任務列按鈕仍畫著圓形 Kubuntu 徽標。同一次 `edit-icons.sh` 執行也會以該名稱安裝 Kzhento PNG，把原 SVG 留為 `.zhento-orig` 並刪除跨主題連結，避免 scalable 的 fallback 繼續解析到舊徽標。
- **預設頭像** —— 頭像不是一項設定，而是每個新帳號都會繼承的公用檔案：accountsservice 的使用者範本寫著 `Icon=${HOME}/.face`，所以 `/etc/skel/.face` 就是 live 使用者與 Calamares 安裝帳號的頭像；內建 Kubuntu 的那份檔案與 `/usr/share/plasma/avatars/kubuntu-bug.png`（圓形藍色齒輪）是**同一張圖**（PNG 重新編碼過，並非逐位元組相同）。`edit-avatar/edit-avatar.sh` 把三處換成 Kzhento 標記：`/etc/skel/.face`（512×512）、各 SDDM 主題的 `faces/.face.icon`，以及相冊新條目 `/usr/share/plasma/avatars/kzhento.png`（使用者 KCM 是遞迴掃描 `plasma/avatars` 下的 `*.png`/`*.jpg` 來填相冊）。`kubuntu-bug.png` 會被**刪除**並以 `/etc/dpkg/dpkg.cfg.d/` 的 dpkg 路徑過濾器阻止其被解包回來；過濾器只點名這一個檔案，因為同目錄的 Konqi 頭像與 `photos/` 相冊是 KDE 素材。
- **預設桌布** —— 移除內建的 Kubuntu 桌布（`Kubuntu`、`Kubuntu Black`、`Kubuntu Light`），並把映像內既有的 `Patak`（Áron Kovács，寒溪，來自 `plasma-workspace-wallpapers`）設為預設：同時改寫 look-and-feel 的 `defaults`、佈局指令碼與鎖定畫面設定。映像內另會安裝 `/etc/dpkg/dpkg.cfg.d/` 下的 dpkg 路徑過濾器，日後升級或重新安裝 `kubuntu-wallpapers` 也不會把這些 Kubuntu 桌布解包回來。
- **登入畫面（SDDM）去品牌** —— 將 SDDM 切換至上游 `breeze` 主題，透過 `theme.conf.user` 將背景設為 `plasma-workspace-wallpapers` 內建的 `Path`（Risto Saukonpää，林道，可透過 `SDDM_WALLPAPER` 覆寫），並移除內建的 `kubuntu` / `kubuntu-light` SDDM 主題且以 `/etc/dpkg/dpkg.cfg.d/zhento-sddm` 阻止後續升級將其解包回來。
- **移除內建的 Kubuntu 桌面捷徑** —— 新裝的 Kubuntu 桌面會畫兩個網頁捷徑（「Kubuntu Website」「HOW-TO Guides」），來自 `/etc/skel/Desktop` 裡指向 `/usr/share/applications` 的符號連結，兩邊都屬於 `kubuntu-settings-desktop`。因為它們是指向應用程式選單的連結，只刪桌面那兩份會留下兩個點開什麼都沒有的選單項目，*同時*使用者還能把它們再拖回桌面，所以 `edit-desktop-links/remove-kubuntu-desktop-links.sh` 連選單項目一起刪。同一個套件還帶著 `/usr/bin/kubuntu-restore-desktop-links` 及其選單項目，它唯一的工作就是把這兩個連結複製回目前使用者的桌面；連結刪掉之後它會用自己的前置檢查報錯並結束（退出碼 1），留著就是一個只會失敗的功能，因此一併移除。`/etc/dpkg/dpkg.cfg.d/zhento-desktop-links` 把這六個路徑擋在後續解包之外，而且點的是**個別檔案**而不是那兩個目錄：`/etc/skel/Desktop` 與 `/usr/share/applications` 裡還有映像要保留的其他項目。`/etc/passwd` 裡每個有家目錄的帳號也會被清理——正常情況是空操作，因為內建映像裡並沒有一般帳號——但只刪符號連結：同名的一般檔案是使用者自己放的啟動器。
- **僅 UEFI 映像** —— 附加單一 EFI 系統分割區至 ISO，並使用 `xorriso` 產生開機項目。
- **預裝開發工具** —— `curl`、`git`、`zsh` 與 [patchsplit](https://github.com/zitzhen/patchsplit)（來自 `ppa:zitzhen/patchsplit` PPA）。
- **所有帳號使用 zsh** —— 既有帳號切換為 `/bin/zsh` 並安裝啟用 Starship 的 `.zshrc`，`/etc/default/useradd` 讓新建帳號使用相同 shell。
- **Kzhento 桌面安裝程式** —— 來自 [zhento-desktop-install](https://github.com/zitzhen/zhento-desktop-install) 的 `ubuntu-desktop-bootstrap` snap 已預置於映像中。在真實系統中直接安裝；在 `chroot` 內則透過一次性 systemd 服務於首次開機時完成安裝。
- **感知分層的修補機制** —— 僅修改預設安裝來源的基礎 squashfs 層，語言層與 enhanced-secureboot 覆蓋層保持不變。
- **總和檢查碼與驗證** —— 重新產生 `md5sum.txt`，CI 為每個發行版發佈 MD5 與 SHA256 檢查碼檔案。
- **自動化 CI** —— Pull Request 由 lint／單元測試把關；標籤建置會產生 GitHub 草稿 Release，並分割為小於 2 GB 的壓縮檔。

## 儲存庫結構

```text
.
├── build.sh                  # 主 ISO 建置腳本（解壓 → chroot → 重新封裝）
├── edit-grub/
│   ├── grub.cfg              # GRUB 選單（Kzhento 品牌；沿用 ZhenTo 選單項）
│   └── replace-grub.sh       # 將選單寫入目標 grub.cfg（自動備份）
├── edit-os-release/
│   ├── os-release            # /etc/os-release 品牌資訊（Kzhento；沿用原有值）
│   └── edit.sh               # 將檔案寫入 /etc/os-release
├── edit-terminal/
│   └── edit-terminal.sh      # 將所有既有帳號切換為 zsh 並安裝 Kzhento 的 .zshrc
├── edit-notification/
│   ├── po/                   # kubuntu-notification-helper 的 Kzhento 語言包（en、zh_CN）
│   ├── plasma-welcome/       # K-Zhento 的歡迎中心首頁
│   ├── edit-notification.sh  # 安裝語言包並重新命名啟動項
│   └── edit-welcome.sh       # 取代 plasma-welcome 首頁
├── edit-logo.sh/
│   ├── edit-logo.sh          # 建置時下載並安裝 Kzhento Logo
│   ├── edit-pixmaps.sh       # 以 Kzhento 字標取代 /usr/share/pixmaps/ubuntu-logo-text-dark.png
│   └── edit-icons.sh         # 取代 start-here-kde / start-here-kubuntu 圖示（「關於此系統」與啟動器）
├── edit-avatar/
│   └── edit-avatar.sh        # 取代預設頭像（/etc/skel/.face、SDDM 登入畫面）並移除 Kubuntu 頭像
├── edit-wallpaper/
│   ├── set-default-wallpaper.sh     # 將映像內的桌布 kpackage 設為預設（look-and-feel、佈局、鎖定畫面）
│   └── remove-kubuntu-wallpapers.sh # 移除內建的 Kubuntu 桌布，並以 dpkg 路徑過濾器阻止其被解包回來
├── edit-sddm/
│   └── edit-sddm.sh                 # 將 SDDM 切至 Breeze + Path 桌布，並移除內建的 Kubuntu SDDM 主題
├── edit-desktop-links/
│   └── remove-kubuntu-desktop-links.sh # 移除內建的兩個 Kubuntu 桌面捷徑、對應選單項目與還原工具
├── edit-etc-default-useradd/
│   ├── edit-etc-default-useradd.sh # 將 SHELL=/bin/zsh 寫入 /etc/default/useradd（新建帳號）
│   ├── useradd               # Kzhento 的 /etc/default/useradd
│   └── .zshrc                # Kzhento 的 ~/.zshrc（Starship 提示字元）
├── install-app/
│   ├── ppa.list              # 建置時啟用的額外 PPA
│   ├── curl.sh, git.sh, zsh.sh, patchsplit.sh
│   └── Installer.sh          # 桌面安裝程式（snap）設定
├── scripts/
│   └── download-release.*    # 下載 GitHub Release 的全部資產（sh / ps1 / cmd）
├── tests/                    # 分層煙霧測試（詳見 tests/README.md）
└── .github/                  # Issue/PR 範本、CI 工作流程、自動標籤
```

## 建置 ISO

### 準備工作

- 一台以 **root** 身份執行的 Linux 主機（需要 `chroot` 與掛載操作）。
- 下列指令：`xorriso`、`unsquashfs`、`mksquashfs`、`rsync`、`dd`、`awk`（在 Ubuntu/Kubuntu 上：`sudo apt-get install xorriso squashfs-tools rsync`）。
- Kubuntu 26.04.1 桌面基礎 ISO，需具備分層 squashfs 與 `casper/install-sources.yaml` 檔案。
- 至少 **25 GB** 可用磁碟空間（尖峰佔用約 23 GB）。

### 快速建置

```bash
# 1. 唯讀預檢：root、指令、基礎 ISO、空間、輸入檔案、版本一致性
sudo BASE_ISO=/path/to/kubuntu-26.04.1-desktop-amd64.iso ./build.sh --check

# 2. 建置 ISO
sudo BASE_ISO=/path/to/kubuntu-26.04.1-desktop-amd64.iso ./build.sh
```

成功後會在 `out/` 下產生 `kzhento-<VERSION>-amd64.iso` 及其 `kzhento-<VERSION>-amd64.md5`。除非設定 `KEEP_WORK=1`，否則 `work/` 下的中間檔案會被清除。

> **注意：** `BASE_ISO` 沒有預設值，上面兩條指令都必須明確提供。缺少時建置會在開始時直接停止並提示 `BASE_ISO is not set`，而不是報一個你從未見過的路徑。

### 建置模式

| 指令 | 說明 |
|---|---|
| `sudo ./build.sh` | 完整建置：解壓 ISO → 新增 PPA → 在 `chroot` 中安裝應用程式 → 品牌重塑 → 重新封裝 → 驗證 |
| `sudo ./build.sh --check` | 唯讀預檢。在進行任何 apt/PPA 或檔案系統變更之前結束 |
| `sudo ./build.sh --apps-only` | 僅執行 `install-app/*.sh` —— 適用於 `chroot` 內或正在執行的系統 |

### 環境變數

| 變數 | 預設值 | 用途 |
|---|---|---|
| `BASE_ISO` | *（必填，無預設值）* | 來源 Kubuntu 桌面 ISO；未設定時建置立即停止 |
| `VERSION` | `0.1.0` | 產品版本（寫入 ISO 名稱與 `os-release`） |
| `VOLID` | `Kzhento <VERSION> amd64` | ISO 磁碟區標籤（截斷為 32 個字元） |
| `WORK_DIR` | `<repo>/work` | 中間建置目錄 |
| `OUT_DIR` | `<repo>/out` | ISO 輸出目錄 |
| `PATCH_LAYERS` | `auto` | `auto` 或以空格分隔的待修改 casper 層檔案清單 |
| `KEEP_WORK` | `0` | 設為 `1` 以保留中間檔案供偵錯 |
| `SQUASHFS_COMP` | 沿用原值 | Squashfs 壓縮演算法（`zstd` 比 `xz` 快得多） |
| `SQUASHFS_BLOCK` | 沿用原值 | Squashfs 區塊大小（通常為 `131072`） |
| `WALLPAPER` | `Patak` | 設為預設的桌布 kpackage 名稱；內建的 Kubuntu 桌布無論如何都會被移除 |
| `SDDM_WALLPAPER` | `Path` | 登入畫面（SDDM Breeze 主題）使用的桌布 kpackage 名稱 |

若 `VERSION` 與 `edit-os-release/os-release` 中的版本不一致，建置腳本將拒絕執行，以確保品牌形象不會與版本號脫節。

### 預設 Shell

映像上的每個帳號都使用 **zsh**，Starship 提示字元由 `~/.zshrc` 初始化：

- `edit-terminal/edit-terminal.sh` 在 `chroot` 內執行並重寫 `/etc/passwd`：`root` 與所有一般帳號（uid ≥ 1000）的登入 shell 改為 `/bin/zsh`。系統帳號以及已固定為 `nologin`／`false` 的帳號維持不變。
- 同一腳本會把 `edit-etc-default-useradd/.zshrc` 安裝到 `/etc/skel/.zshrc` 以及每個既有的家目錄。原有 `.zshrc` 會保留為 `.zshrc.bak.<時間戳>`，新安裝檔案的 uid／gid 歸屬於對應帳號。
- `edit-etc-default-useradd/edit-etc-default-useradd.sh` 以 `SHELL=/bin/zsh` 整份覆寫 `/etc/default/useradd`（不合併），因此安裝程式、`useradd` 或 `adduser` 之後新建的帳號也預設使用 zsh。

兩個腳本亦可對真實系統或已解包的根目錄執行：`sudo ./edit-terminal/edit-terminal.sh [<root>]` 與 `sudo ./edit-etc-default-useradd/edit-etc-default-useradd.sh [<target>]`。兩者都不會被打包進最終映像。

## 使用 ISO

1. **寫入 USB 隨身碟**（請將 `/dev/sdX` 替換為你的實際裝置——此操作會清空該裝置）：

   ```bash
   sudo dd if=kzhento-<VERSION>-amd64.iso of=/dev/sdX bs=4M status=progress oflag=sync
   ```

2. **開機**目標機器並進入 UEFI 模式，選擇 USB 隨身碟。不支援傳統 BIOS 開機。
3. 選擇 **Try or Install KzhenTo**（若遇到顯示卡驅動問題則選擇 **KzhenTo (safe graphics)**）——GRUB 選單項目繼承自 ZhenTo——然後執行桌面安裝程式。

## 下載發行版

GitHub Release 的資產被分割為 1800 MB 的壓縮分卷，以低於單一檔案 2 GB 的限制。請依下列方式合併並驗證：

```bash
unzip kzhento-<VERSION>-amd64.iso.zip
sha256sum -c kzhento-<VERSION>-amd64.iso.sha256
```

儲存庫提供輔助腳本，可透過 GitHub CLI 下載某個發行版的**全部**資產（包含草稿）：

```bash
# 需要：gh auth login（下載草稿需要寫入權限）
./scripts/download-release.sh v0.1.0
./scripts/download-release.sh v0.1.0 zitzhen/Kzhento ./out   # 明確指定儲存庫與輸出目錄
```

Windows 使用者可使用 `scripts\download-release.ps1`（PowerShell）或 `scripts\download-release.cmd`。

## 測試

分層檢查依成本由低至高排列。較低層是 PR 的強制關卡，較高層在建置／發行期間作為補充驗收。

| 層級 | 指令 | 依賴 | 阻斷 PR |
|---|---|---|---|
| 單元測試／版本一致性 | `node --test tests/*.test.js` 與 `bash tests/check-version-consistency.sh` | Node.js 22+；無需 root、無需網路 | 是 |
| 預檢（mock） | `bash tests/preflight.test.sh` | bash；無需 root、無需網路 | 是 |
| 登入終端 | `bash tests/terminal.test.sh` | bash；無需 root、無需網路 | 是 |
| 預設桌布與移除桌布 | `bash tests/edit-wallpaper.test.sh` | bash；無需 root、無需網路（`id` 被 mock，目標為臨時目錄） | 是 |
| 登入畫面（SDDM） | `bash tests/sddm.test.sh` | bash；無需 root、無需網路（`id` 被 mock，目標為臨時目錄） | 是 |
| 桌面捷徑移除 | `bash tests/desktop-links.test.sh` | bash；無需 root、無需網路（`id` 被 mock，目標為臨時目錄） | 是 |
| 產物驗證 | `bash tests/verify-artifact.sh <iso> <version>` | `xorriso`、`unsquashfs`、`md5sum`、`sha256sum` | 否（在 build job 內阻斷建置） |
| VM 開機煙霧測試 | `bash tests/vm-smoke.sh <iso> [逾時秒數]` | `qemu-system-x86_64`、OVMF | 否（僅供參考） |

一次執行本機關卡檢查：

```bash
node --test tests/*.test.js
bash tests/check-version-consistency.sh
bash tests/preflight.test.sh
bash tests/terminal.test.sh
bash tests/edit-wallpaper.test.sh
bash tests/sddm.test.sh
bash tests/desktop-links.test.sh
```

詳情與安全注意事項請見 [tests/README.md](tests/README.md)。

## 持續整合

| 工作流程 | 觸發條件 | 用途 |
|---|---|---|
| `pr-check.yml` | 每次 Pull Request | 語法檢查、單元測試、版本一致性、shellcheck、actionlint、gitleaks、非 root 預檢 |
| `dco.yml` | push 與 PR | 強制 `Signed-off-by` 簽署（開發者來源認證 DCO） |
| `build-iso.yml` | `v*` 標籤或手動觸發 | 預檢 → 建置 → 上傳 ISO 產物，再驗證 → 分割 → 發佈草稿（`build` 與 `release` 是兩個 job，上傳失敗可只重跑發佈而不重建鏡像） |
| `vm-smoke.yml` | `v*` 標籤或手動觸發 | 參考性 QEMU + OVMF 開機檢查（`continue-on-error`） |
| `auto-label.yml` | PR 活動 | 自動新增標籤 |

## 參與貢獻

詳細流程請見[貢獻指南（簡體中文）](CONTRIBUTING_zh-cn.md)或 [Contributing Guide (English)](CONTRIBUTING.md)。

1. Fork https://github.com/zitzhen/Kzhento，從 `main` 建立分支。
2. 進行變更，並保持版本在 `build.sh`、`edit-os-release/os-release` 與 `.github/workflows/build-iso.yml` 三處一致。
3. 執行上述本機檢查。
4. 提交時附上 DCO 簽署：

   ```bash
   git commit -s -m "feat: describe your change"
   ```

   簽署郵件必須與提交作者／提交者郵件一致，且不得使用 GitHub 的 `noreply` 位址。
5. 發起 Pull Request。選擇[英文](.github/PULL_REQUEST_TEMPLATE/english.md)或[中文](.github/PULL_REQUEST_TEMPLATE/chinese.md)範本，並確保所有必要檢查皆通過。

歡迎透過 `.github/ISSUE_TEMPLATE/` 中的範本提交 Bug 回報與功能建議。

## 授權與致謝

本專案採用 **GNU Affero General Public License v3.0 only** 授權 —— 詳見 [LICENSE](LICENSE)。

由 **ZIT 小圳工作室** 建立。Kzhento 源自 [ZhenTo](https://github.com/zitzhen/zhenTo)；本儲存庫的程式碼複製自該專案，且未做任何修改。

- 作者／維護者： Oliver Lin <oliver@liuxiaozhen.dev>
- 貢獻者：請見 [CONTRIBUTORS](CONTRIBUTORS)
- 上游首頁：https://zitzhen.cn/
- 專案首頁：https://github.com/zitzhen/Kzhento
