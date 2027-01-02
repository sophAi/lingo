# Lingo

**Lingo**（`v1.0.0`）是一款基於 [Dino](https://github.com/dino/dino)（`v0.5.1`，Vala + GTK4 + libadwaita + Meson）客製化開發的 Linux 桌面 XMPP 即時通訊軟體，提供經典類 Pidgin 的雙視窗、單一好友專注對話視窗、可切換仿 LINE 氣泡框模式與 MATE Panel 系統匣操作體驗，並針對 **Linux Mint MATE 27（Ubuntu 26.04 Resolute）** 與現代 XMPP 伺服器（如 `chatterboxtown.us`）進行完整適配。

---

## 核心特色與已實作功能

### 1. 全鏈路加密與 OMEMO 安全自動模式
* **端對端加密（E2EE）**：內建 **OMEMO（XEP-0384）**、**OMEMO 加密媒體分享（XEP-0454）**、**OpenPGP** 與 **DTLS-SRTP 語音／視訊通話加密（XEP-0320）**。
* **OMEMO 安全自動模式（`omemo_auto_fallback`）**：開啟預設啟用 OMEMO 的一對一對話時自動偵測遠端 PEP `devicelist`；若對方**從未啟用過 OMEMO** 且處於連線狀態，自動降級為未加密對話並顯示非阻擋提示，待對方日後啟用 OMEMO 時自動切回加密；若對方曾有 OMEMO 裝置紀錄則保留嚴格警告以防止降級攻擊。
* **傳輸通道加密**：支援 Direct TLS 與 STARTTLS。
* **本機靜態資料庫加密**：透過 **SQLCipher（AES-256）** 保護 `qlite` 本機資料庫（帳號、訊息索引、設定、對話與 OMEMO/OpenPGP 金鑰庫）。預設將 64-hex 金鑰保存於各 profile 目錄下的 `0600` 權限檔案 **`<storage_dir>/.db.key`**（例如 `~/.local/share/lingo-<profile>/.db.key`），開機自動啟動不會跳出 GNOME Keyring 解鎖提示，且整個 profile 資料夾可直接攜帶轉移；舊版已存於 GNOME Keyring（`libsecret`）的 profile 會在首次啟動時（先解鎖再搜尋）自動一次性遷移至 `.db.key`；若磁碟已有既有資料庫但無法取得金鑰，**嚴格拒絕產生／覆寫新金鑰**。仍支援透過 `LINGO_DB_KEY` 環境變數覆寫金鑰。
* **Profile 單實例鎖定與 OMEMO 狀態自癒**：啟動時於 `<storage_dir>/.instance.lock` 取得 `flock(2)` 鎖並設定 SQLite `PRAGMA busy_timeout = 5000`，防止重複啟動同一 profile 導致資料庫鎖定與 OMEMO 金鑰狀態毀損；當後續新訊息已正常解密時，自動清除過期的無法解密橫幅提示。

### 2. 類 Pidgin 經典立體介面、單一好友對話框、LINE 氣泡模式與全域快捷鍵
* **經典立體風格（`ui_classic_3d`，預設啟用）**：採用立體按鈕、銀灰邊框與內建 12 份 **Pidgin 16×16 彩色立體圖示**（`main/data/icons/pidgin/`），對話工具列精簡並同時顯示彩色圖示與簡短文字標籤（`插入`、`表情`、`注意！`、加密狀態）；可於偏好設定隨時切回現代扁平 Adwaita 風格。
* **經典雙視窗與單一好友專注對話視窗**：獨立好友清單視窗（`BuddyListWindow`，頂部僅保留目前登入帳號名稱）搭配專注單一好友的對話視窗（`MainWindow`，取消分頁切換）；頂部左上角顯示好友頭像（自動對齊右側按鈕高度並維持 1:1 比例）與「正在跟 `<好友暱稱>` 交談」（**左鍵雙擊**開啟對話詳情，停用右鍵選單），頂部右側保留 **其他對話未讀按鈕（`[🔔 N]`，僅於其他對話有未讀時動態顯示，單擊展開未讀清單 Popover 切換對話並附「顯示好友清單」捷徑）**、**Audio/Video Call** 與**搜尋**按鈕。支援線上狀態分級排序、狀態訊息設定、未讀徽章、**本機自訂好友暱稱**（同步套用於好友清單與對話框）、**刪除好友**與**隱藏未上線好友**選項。
* **仿 LINE 左右氣泡框模式（`chatbox_message_style`，可即時切換）**：偏好設定可於「經典條列 (Pidgin)」與「左右氣泡框 (LINE)」間免重啟即時切換；採用綠色送出氣泡（`#98e165`）／白色接收氣泡（`#ffffff`）、預設柔和藍灰對話底色（`#D8E4F0`），已收到對方已讀回條後於灰色時間（`HH:MM`）上方顯示「**已讀**」；群組聊天保留對方發言者小字，並提供獨立的 **「LINE 氣泡已讀／時間字體大小（`6–20 pt`）」** 設定。對話區採用非疊加式獨立垂直捲軸軌道（`overlay-scrolling = False`），捲軸不會遮擋右側氣泡或長行文字；兩種模式皆統一使用無氣泡框的置中 **`—— New ——`** 未讀分隔線（取得焦點後留存至切離視窗時消除）、無邊框貼圖、透明底色通話／檔案卡片，並取消游標懸停按鈕與整列反白，改由**統一右鍵選單**操作文字訊息、圖片、多圖相簿與一般檔案卡片。
* **背景顏色、對話桌布、不透明度、縮放與輸入框外觀**：偏好設定可獨立調整好友清單背景色與不透明度、對話區背景色與視窗不透明度、**對話區背景圖案**（支援「滿版填滿／完整置中／磁磚平鋪」，啟用桌布時「已讀」／時間／發言者自動加上半透明膠囊底色）、**對話輸入框背景顏色與不透明度（20%–100%，不影響輸入文字清晰度）** 與 **固定輸入框高度（1–10 行，內容超出時於框內垂直捲動）**；對話區支援全域記憶的 **`Ctrl + 滑鼠滾輪` 縮放（50%–250%、步進 ±10%，`Ctrl + 0` 還原 100%，文字與貼圖／圖片依比例縮放並顯示角落 1 秒百分比提示，亦可於偏好設定調整或重設）**；對話框底部輸入框與工具列周圍固定維持視窗預設灰底（Classic 3D 為 `#d8d8d8`、現代模式為 `@window_bg_color`），並加大色彩選擇視窗方便操作。
* **暗色系統主題可讀性強化**：表情面板（含系統 `Gtk.EmojiChooser`）在所有外觀模式下皆固定為白底深字（`#ffffff` / `#1e1e1e`），Classic 3D 模式下所有彈出選單（Popover）亦統一固定白底黑字；好友清單上線好友與群組名稱固定純黑、離線與副標固定清晰灰色，不受系統暗色佈景主題影響。
* **MATE Panel 系統匣常駐（SNI）**：使用系統 Pidgin 圖示提供常駐與新訊息閃動提示；支援「**啟動時預設縮小至系統匣**」（預設開啟）；點擊切換顯示好友清單，右鍵選單支援顯示好友清單、變更狀態、帳號設定、新訊息閃動、**重新啟動 Profile**、偏好設定與靜音切換。
* **介面字型、間距與日期分界線**：偏好設定提供可即時搜尋的系統字型下拉選單，可分別調整「好友清單」與「對話框」字型家族、字體大小（`pt`）與對話垂直間距，並支援一鍵重設；對話跨日時自動插入**日期分界線**。
* **全域快捷鍵（X11）**：偏好設定可自訂全域快捷鍵呼叫或隱藏視窗（對話視窗預設 `<Super>p` 並**置頂且自動聚焦輸入框**、好友清單預設 `<Super>b` 並**置頂且聚焦好友列**，視窗已在前景時再按一次即隱藏），內建按鍵擷取對話框、系統衝突偵測、清除與重設功能（移除原有單視窗選單快捷鍵以免干擾多開）。

### 3. 互動通知、自訂快顯樣式、頭像管理與多媒體相簿
* **自訂樣式浮動通知快顯（`CustomPopupNotifier`）**：於 X11 桌面提供無邊框、不搶焦點且不佔工作列的堆疊快顯視窗，支援偏好設定即時調整：
  * **背景顏色**（自動依背景亮度計算高對比文字色）與 **背景不透明度（15%–100%）**
  * **系統字型與字體大小（`pt`）**
  * **顯示位置**（右下／右上／左下／左上／上方置中／下方置中）與 **指定螢幕／跟隨滑鼠游標**
  * **同時顯示最大筆數（1–10 筆）**：從最新通知開始往前顯示，超過上限自動淘汰最舊項目
  * **顯示持續時間（1–60 秒）**：滑鼠停留於快顯上時暫停倒數
  * **預覽通知快顯**按鈕：可連續點擊即時測試樣式、堆疊順序與自動關閉秒數
  * 關閉自訂快顯時會無縫切回系統 **D-Bus 通知**，並維持套用最大筆數與顯示持續時間。
* **好友認證與注意提醒**：整合好友訂閱請求管理與 **XEP-0224「注意！」（Attention）** 按鈕及視窗／分頁提醒。
* **訊息收回（XEP-0424）**：支援 `urn:xmpp:message-retract:1` 收回已傳送的文字、圖片、貼圖與檔案訊息，即時移除對話列與孤立的日期分界線，並同步遮蔽該日 `.xhtml` 紀錄原文與清理快取媒體檔案。
* **自己與好友頭像**：支援 **XEP-0054（vCard）**／PEP 更新個人大頭貼（同步給遠端好友），並可自訂、恢復或儲存好友顯示頭像。
* **整合式表情面板、自訂表情包、GIF 動圖與省頻寬雙向同步**：
  * 將系統 Emoji 與自訂表情包合併為單一「**表情**」面板（**最近**／**Emoji**／各表情包分類，並於 Emoji 頁提供「更多…」開啟系統完整 `Gtk.EmojiChooser`），搭配精巧 6px 橫／直捲軸、固定白底深字（相容系統暗色主題）與背景縮圖快取；支援 PNG / WebP / JPG / GIF、目錄即時監控、**6 段預覽大小（48–128 px）** 以及靜態圖最佳化工具（`scripts/optimize_custom_emojis.py` 與偏好設定按鈕，保留 GIF 動畫並自動備份原檔）。
  * 點選表情插入輸入框游標處，可與文字混排及 `Backspace`/`Delete` 刪除，按 `Enter` 依序送出（支援 OMEMO 與 **XEP-0449 Stickers** 標記），對話框以無邊框貼圖呈現並支援 **GIF 動態播放**。
  * **表情雙向確認省頻寬（`urn:lingo:sticker-ref:0`）**：於 1 對 1 且對方**僅 1 個在線裝置**並支援此協定時（明文與 OMEMO 皆適用），送出前先以 `<iq>` 探測**分類＋檔名**（忽略檔案大小差異，1200ms 逾時保護）；若雙方命中，直接顯示本機圖檔並送出輕量引用訊息（**0 bytes HTTP 上傳與下載**）。若未命中、對方離線、多裝置在線或群組（MUC）則自動退回原傳檔，且接收端仍優先比對本機命中以跳過 HTTP 下載。
* **合併「插入」按鈕、多選傳檔與圖片燈箱相簿**：單擊「**插入**」開啟多選檔案視窗（支援所有檔案／圖片篩選），自動判斷圖片（無須手動切換貼圖模式，連續多張自動群組為相簿並支援燈箱放大瀏覽）或一般檔案；同時支援剪貼簿貼圖、**XEP-0363（HTTP File Upload）**、**XEP-0066（OOB）**、**Jingle RTP（XEP-0166 / 0167）**、**ICE-UDP（XEP-0176）** 與 **STUN/TURN（XEP-0215）** 語音／視訊通話。

### 4. 原始 Pidgin 音效與通話鈴聲通知
* **`notification-sound` 外掛（`libcanberra`）**：
  * 新訊息／檔案（`receive.wav`，含焦點對話選擇與連發防抖動）
  * 好友上線（`login.wav`，具備帳號連線後 12 秒防上線風暴靜默期與聯絡人去抖動）
  * 「注意！」提醒（`alert.wav`）
  * **語音／視訊通話音效**：來電鈴聲（`phone-incoming-call.oga`）、撥號回鈴（`phone-outgoing-calling.oga`）與拒接／忙線提示音（`phone-outgoing-busy.oga`）
* 優先使用系統 `/usr/share/sounds/purple/` 與 Freedesktop 音效主題，同時將 5 份原始 Pidgin `.wav`（`main/data/sounds/purple/`）與 3 份通話 `.oga`（`main/data/sounds/freedesktop/`）打包備援安裝至 `<datadir>/dino/sounds/`；偏好設定頁面可個別開關與即時試聽。

### 5. XHTML5 自動日誌、自訂路徑、備份還原與對話清理
* **XHTML5 / XML 自動歷史紀錄（`plugins/xhtml-logger`）**：自動依帳號／對象／日期寫入標準每日 `.xhtml` 文字日誌至 `logs/`，並本機保存媒體檔案；支援於偏好設定**自訂對話歷史存放路徑**（`history_logs_dir`，含目錄遷移與快速開啟資料夾）。
* **定期／手動加密打包備份（`MaintenanceManager`）**：執行 SQLCipher `PRAGMA wal_checkpoint(TRUNCATE);` 後將加密資料庫、`logs/`、選用 `files/` 附件與 `backup-manifest.txt` 打包為 `.tar.gz`，支援自訂備份資料夾與自動份數輪替（保留最近 N 份）。
* **非破壞性歷史紀錄還原**：支援從 `.tar.gz` 備份檔（含 Tar Slip 路徑防護、SQLCipher 金鑰解密或手動輸入原金鑰、訊息去重合併並保留現有新訊息與金鑰庫）或單一 `.xhtml` 日誌檔匯入還原，完成後即時重載畫面。
* **對話顯示天數視窗（`chatbox_display_days`）**：偏好設定可指定對話框預設僅載入最近 N 天的訊息（`0` 為全部顯示），搭配對話頂端「**載入更早的對話紀錄**」按鈕按需展開，**不會刪除任何歷史資料**。
* **對話清理與資料庫壓縮（`VACUUM`）**：支援依保留天數定期／手動清理過期對話，以及於好友清單右鍵對單一聯絡人執行「清除對話紀錄…」（可選清理前先自動備份、同時刪除未引用附件與 `.xhtml` 紀錄，並完整保留帳號與加密金鑰庫）。

---

## 快速安裝相依與建置（跨電腦部署）

本專案提供自動化依賴安裝與檢查腳本，適用於 **Debian / Ubuntu 24.04+ / Linux Mint 22.x & 27**：

```bash
git clone https://github.com/sophAi/lingo.git
cd lingo

# 1. 安裝所有編譯與執行期相依套件（含 valac、GTK4、libadwaita、GStreamer、OMEMO、SQLCipher、libcanberra、pidgin-data、libx11-dev）
./scripts/install_deps.sh

# 2. 驗證本機工具鏈與 pkg-config 模組
./scripts/check_deps.sh

# 3. 設定、編譯與執行單元測試
meson setup build
meson compile -C build
meson test -C build --print-errorlogs

# 4. 啟動 Lingo（可用 --profile 同時開啟多個獨立帳號設定檔進行測試）
./build/main/dino
./build/main/dino --profile alice
./build/main/dino --profile bob
```

> 若只想先檢視將要安裝的套件清單而不執行安裝，可執行：
> ```bash
> ./scripts/install_deps.sh --check-only
> ```

### 打包與安裝 `.deb` 套件（Linux Mint MATE 27）

可使用 `build_deb.sh` 產出適用於 **Linux Mint 27（MATE / Ubuntu 26.04 Resolute、`amd64`）** 的 Release `.deb` 安裝包：

```bash
# 完整清理建置、執行單元測試並打包至 dist/
./build_deb.sh --clean

# 安裝打包產出的 .deb
sudo apt install ./dist/lingo_*.deb

# 安裝後可從 MATE 應用程式選單啟動「Lingo」，或於終端機執行（亦支援 --profile 多開）
lingo
dino --profile alice
```

* 預設 `.deb` 版本號格式為 `1.0.0+lingo.<commit數>.<YYYYMMDD>.<short-sha>-1mint<ver>`（可透過 `--version` 或 `LINGO_DEB_VERSION` 覆寫）。
* 打包腳本會自動偵測 `/etc/os-release` 發行版版本（例如 `mint27` / `resolute`），淨化 `PATH`／環境變數以避免混入外部工具鏈，透過 `dpkg-shlibdeps` 自動推算執行期相依套件，移除開發用標頭與 VAPI，完整包含 7 個外掛、5 份 Pidgin 備援 `.wav` 與 3 份 Freedesktop 通話備援 `.oga` 音效，並宣告 `Provides/Conflicts/Replaces: dino-im`。
* 常用選項：`--version <ver>`、`--output-dir <dir>`、`--build-dir <dir>`、`--skip-tests`、`--no-strip`、`--clean`。

---

## 專案目錄結構

| 目錄 | 說明 |
| :--- | :--- |
| `qlite/` | SQLite / SQLCipher（AES-256）資料庫抽象封裝層、金鑰提供者與測試 |
| `xmpp-vala/` | Vala 實作的 XMPP 核心與各項 XEP 協定模組（含 XEP-0224、XEP-0054、XEP-0424 訊息收回、XEP-0449 貼圖、`lingo_sticker_ref.vala` 雙向表情探測協定等） |
| `libdino/` | 核心商業邏輯（帳號、聯絡人、訊息、收回、MAM、檔案傳輸、通話、`sticker_sync.vala` 表情比對同步、維護備份／還原／清理） |
| `main/` | GTK4 / libadwaita 雙視窗介面、單一好友對話框與 LINE 氣泡樣式、經典立體 CSS 與 Pidgin 圖示、X11 全域快捷鍵與自訂通知快顯、整合式表情面板與 GIF 動圖播放、SNI 系統匣、燈箱相簿與音效資產（`sounds/purple/`、`sounds/freedesktop/`） |
| `plugins/` | 模組化外掛（`omemo`、`openpgp`、`http-files`、`ice`、`rtp`、`notification-sound`、`xhtml-logger`） |
| `scripts/` | 跨機相依檢查（`check_deps.sh`）、自動化安裝腳本（`install_deps.sh`）與靜態表情最佳化腳本（`optimize_custom_emojis.py`） |
| `build_deb.sh` | 建置並打包 Linux Mint MATE 27（`amd64`，並自動偵測發行版代號）專用 `.deb` 安裝套件的腳本 |

---

## 上游致謝與授權條款

Lingo 基於上游專案 **[Dino](https://github.com/dino/dino)**（標籤 `v0.5.1`）進行開發與客製化，並整合源自 **Pidgin**（GPL-2.0+）的系統匣圖示習慣與原始音效資源，完整保留原始著作權聲明與授權條款：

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
