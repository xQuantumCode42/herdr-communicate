# Herdr Communicate 0.1.0

[English](README.md) · 繁體中文

在 Herdr Desktop 的同一個本機 Space 裡，讓 Codex 分頁交換資訊。工作中的 Codex 會先完成當前回合，終端裡的草稿會保留。

- **Ask** 向另一個 Codex 提問，並把回答帶回目前會話。
- **Share** 請目前的 Codex 整理指定資訊，再把摘要送到另一個會話。

## 安裝

需要 Windows、PowerShell 7.2 以上、Herdr Desktop，以及已登入且可從 PowerShell 執行的 Codex CLI。已驗證的組合是 Herdr Desktop 0.1.21、herdr-core 0.1.23、Codex CLI 0.179.0。

1. 下載並解壓縮 GitHub Release 的 **herdr-communicate-0.1.0.zip**。
2. 在 PowerShell 7 進入解壓後的 **herdr-communicate-0.1.0** 資料夾，執行下方指令。

   ~~~powershell
   .\install-desktop.ps1
   ~~~

3. 回到 Herdr Desktop 的本機 Space，打開分頁列上的 **＋** 選單。安裝後第一次打開時，稍等 Herdr 更新選單，再選 **Codex**。再做一次，在同一個 Space 開第二個 Codex 分頁。
4. 從任一新分頁按 **Ctrl+Shift+P**，開啟 **Communicate · Ask / Share**。

安裝時會一次設定好 Herdr 原生的 **＋ → Codex** 選單。之後從這個入口開啟的 Windows 本機 Codex 分頁，預設都能使用 Communicate。Codex 內建的服務會在需要時自動啟動。更新時解壓新版 ZIP 並再次執行安裝器，即可沿用原設定與請求紀錄。

安裝前已開啟的分頁會保留原會話和草稿。已連到 Communicate 的分頁可以繼續傳送。如果原本開的是一般 Codex 分頁，請從 **＋ → Codex** 開新分頁使用 Send，原分頁可留著繼續工作。

## 移除或重新安裝

在 ZIP 解壓後的資料夾，用 PowerShell 7 執行：

~~~powershell
.\uninstall-desktop.ps1
~~~

如果 Communicate 視窗有尚未送出的文字，先另存並關閉該視窗。移除後重新開啟 Command Palette，確認 **Communicate · Ask / Share** 已消失。**＋ → Codex** 會恢復原本的啟動方式。設定、請求紀錄和 Codex 終端草稿會保留。

要重新安裝，解壓 ZIP 並從解壓後的資料夾執行 **.\install-desktop.ps1**。從 **＋ → Codex** 在同一個本機 Space 開兩個新分頁。從任一分頁開啟 **Communicate · Ask / Share**，確認可以選到另一個分頁。

如果你曾指定自訂 Herdr 設定目錄，安裝和移除都請帶入同一個 **-AppHome**。

### 選用的 Pi Send POC 清理步驟

如果你曾另外安裝 **Communicate · Pi Send POC**，先等測試完成，再關閉該視窗。在檔案總管開啟 Herdr 設定目錄下的 **mods** 資料夾，預設是 **%USERPROFILE%\.config\herdr-app\mods**。只把 **communicate-pi-poc** 資料夾移到 **mods** 外。重新開啟 Command Palette，確認 **Communicate · Pi Send POC** 已消失。正式 Communicate 仍可使用。

## 送出與查看結果

1. 選 **Ask** 或 **Share**。
2. 在 **Select a target Codex tab** 點選目標。也可在搜尋框輸入分頁名稱，再按 **Enter** 選取反白的分頁。名稱重複時，Communicate 會標示分頁或窗格的順序。
3. 清單會收起，並在選好的分頁旁顯示 **Selected**。要更換分頁時點 **Change**。輸入問題或要分享的資訊後，點 **Send**，或在內容欄按 **Ctrl+Enter**。
4. 重新開啟 Communicate 查看最近請求。**Delivered** 表示結果已送達。Ask 的結果在來源會話，Share 的結果在目標會話。

拖曳 **Herdr Communicate** 標題列可移動視窗，拖曳右下角外框的 **◢** 可調整大小。重新開啟時會沿用上次的位置與大小。

## 疑難排解

- **找不到 Communicate**。關閉再打開 Command Palette。若仍找不到，檢查安裝器輸出的資料夾是否在目前 Herdr 的設定目錄。
- **看不到目標分頁或無法送出**。請清除搜尋，確認兩個分頁都是安裝後從 **＋ → Codex** 開啟，而且位於同一個本機 Space。在終端手動輸入 `codex` 時會沿用原有的 CLI 啟動方式。
- **Herdr 已有自訂 Codex 啟動命令**。安裝器會顯示設定檔位置。先備份該檔案，依安裝器提示移除自訂啟動命令，再執行一次安裝器。
- **顯示 Unconfirmed**。在原 Space 重新開啟 Communicate，讓它查回原請求。查不到原請求 ID 時會維持 **Unconfirmed**。請保留該筆請求，避免重複送出。

### 選用安裝參數

如果 Herdr 使用自訂設定資料夾，可執行 **.\install-desktop.ps1 -AppHome 'C:\path\to\herdr-app'**。如已有相容的本機 App Server，可執行 **.\install-desktop.ps1 -EndpointFile 'C:\path\to\endpoint.json'**，設定檔須包含 **Endpoint** 和 **TokenFile**。

若要從自訂端點切回 Codex 內建的本機服務，執行 **.\install-desktop.ps1 -UseManagedServer**，再從 **＋ → Codex** 開新分頁。
