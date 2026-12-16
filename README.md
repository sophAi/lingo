# Lingo

**Lingo** 是一款基於 [Dino](https://github.com/dino/dino)（`v0.5.1`，Vala + GTK4 + libadwaita + Meson）進行客製化改造的 Linux 桌面 XMPP 即時通訊軟體，目標提供經典類 Pidgin 的雙視窗與多分頁操作體驗，並針對現代 XMPP 伺服器（如 `chatterboxtown.us`）進行完整適配。

---

## 核心特色與規劃功能

### 1. 全鏈路加密能力
* **端對端加密（E2EE）**：內建 **OMEMO（XEP-0384）**、**OMEMO 加密媒體分享（XEP-0454）**、**OpenPGP** 與 **DTLS-SRTP 語音／視訊通話加密（XEP-0320）**。
* **傳輸通道加密**：支援 Direct TLS 與 STARTTLS。
* **本機靜態資料庫保護（規劃實作中）**：透過 **SQLCipher**（AES-256）保護 `qlite` 本機資料庫（涵蓋帳號、訊息索引、OMEMO / OpenPGP 金鑰庫），並整合 `libsecret` 管理金鑰。

### 2. 多媒體貼圖、傳檔與語音視訊
* **剪貼簿貼圖與傳檔**：支援 **XEP-0363（HTTP File Upload）** 與 **XEP-0066（OOB）**，可直接貼上截圖／照片或傳送檔案。
* **語音與視訊通話**：整合 **Jingle RTP（XEP-0166 / 0167）**、**ICE-UDP（XEP-0176）**、**STUN/TURN 自動探索（XEP-0215）** 與 GStreamer 音視訊管線。

### 3. 自動歷史紀錄與經典操作介面
* **合規 XHTML5 / XML 自動落盤（規劃實作中）**：自動將對話內容與本機永久快取的解密圖片／附件寫入標準 XHTML5 / XML 日誌檔（克服伺服器檔案暫存過期限制），並結合 **MAM（XEP-0313）** 與 **Message Carbons（XEP-0280）** 補齊多裝置離線訊息。
* **類 Pidgin 桌面體驗（規劃實作中）**：獨立聯絡人清單視窗與多分頁對話視窗設計。

---

## 快速安裝相依與建置（跨電腦部署）

本專案提供自動化依賴安裝與檢查腳本，適用於 **Debian / Ubuntu 24.04+ / Linux Mint 22.x**：

```bash
git clone https://github.com/sophAi/lingo.git
cd lingo

# 1. 安裝所有編譯與執行期相依套件（含 valac、GTK4、libadwaita、GStreamer、OMEMO、SQLCipher）
./scripts/install_deps.sh

# 2. 驗證本機工具鏈與 pkg-config 模組
./scripts/check_deps.sh

# 3. 設定與編譯
meson setup build
meson compile -C build

# 4. 啟動原型
./build/main/dino
```

> 若只想先檢視將要安裝的套件清單而不執行安裝，可執行：
> ```bash
> ./scripts/install_deps.sh --check-only
> ```

---

## 專案目錄結構

| 目錄 | 說明 |
| :--- | :--- |
| `qlite/` | SQLite / SQLCipher 資料庫抽象封裝層 |
| `xmpp-vala/` | Vala 實作的 XMPP 核心與各項 XEP 協定模組 |
| `libdino/` | 核心商業邏輯（帳號、聯絡人、訊息、MAM、檔案傳輸、通話） |
| `main/` | GTK4 / libadwaita 桌面使用者介面層 |
| `plugins/` | 模組化外掛（`omemo`、`openpgp`、`http-files`、`ice`、`rtp`、`notification-sound` 等） |
| `scripts/` | 跨機相依檢查（`check_deps.sh`）與自動化安裝腳本（`install_deps.sh`） |

---

## 上游致謝與授權條款

Lingo 基於上游專案 **[Dino](https://github.com/dino/dino)**（標籤 `v0.5.1`）進行開發與客製化，保留原始著作權聲明與授權條款：

```text
Dino - XMPP messaging app using GTK/Vala
Copyright (C) 2016-2025 Dino contributors

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <https://www.gnu.org/licenses/>.
```
