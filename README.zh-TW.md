# Herdr Communicate 0.1.0

[English](README.md) · 繁體中文

在 Herdr Desktop 的同一個本機 Space 裡，讓兩個相容的 Codex 會話交換資訊。工作中的 Codex 會先完成當前回合，終端裡的草稿會保留。

- **Ask** 向另一個 Codex 提問，並把回答帶回目前會話。
- **Share** 請目前的 Codex 整理指定資訊，再把摘要送到另一個會話。

## 安裝

需要 Windows、PowerShell 7.2 以上、Herdr Desktop，以及已登入且可從 PowerShell 執行的 Codex CLI。已驗證的組合是 Herdr Desktop 0.1.21、herdr-core 0.1.23、Codex CLI 0.179.0-alpha.5.1。此版本支援 Codex。

1. 下載並解壓縮 GitHub Release 的 **herdr-communicate-0.1.0.zip**。
2. 在 PowerShell 7 進入解壓後的 **herdr-communicate-0.1.0** 資料夾，執行下方指令。

   ~~~powershell
   .\install-desktop.ps1
   ~~~

3. 回到 Herdr Desktop，按 **Ctrl+Shift+P**，搜尋並開啟 **Communicate · Ask / Share**。

安裝器會自動啟動 Codex CLI 內建的本機 App Server，無需另外安裝或設定服務。更新時解壓新版並再次執行安裝器，即可沿用原設定。

## 第一次使用

1. 在本機 Space 開啟 **Communicate · Ask / Share**，點 **Open a Communicate Codex tab**。一般終端分頁和尚未連線的 Codex 分頁都可以開啟。
2. 在新分頁再次開啟 **Communicate · Ask / Share**，再點一次 **Open a Communicate Codex tab**。同一個 Space 現在有兩個可互相通訊的 Codex 分頁。
3. 切到要發出請求的分頁，再開啟 **Communicate · Ask / Share**。

已經有兩個連到同一本機服務的相容分頁時，可直接從其中一個發出請求。原本的 Codex 分頁和草稿可照常使用。

## 送出與查看結果

1. 選 **Ask** 或 **Share**。
2. 在 **Select a target Codex tab** 點選目標。也可在搜尋框輸入分頁名稱，再按 **Enter** 選取反白的分頁。名稱重複時，Communicate 會標示分頁或窗格的順序。
3. 清單會收起，並在選好的分頁旁顯示 **Selected**。要更換分頁時點 **Change**。輸入問題或要分享的資訊後，點 **Send**，或在內容欄按 **Ctrl+Enter**。
4. 重新開啟 Communicate 查看最近請求。**Delivered** 表示結果已送達。Ask 的結果在來源會話，Share 的結果在目標會話。

拖曳 **Herdr Communicate** 標題列可移動視窗，拖曳右下角外框的 **◢** 可調整大小。重新開啟時會沿用上次的位置與大小。

## 疑難排解

- **找不到 Communicate**。關閉再打開 Command Palette。若仍找不到，檢查安裝器輸出的資料夾是否在目前 Herdr 的設定目錄。
- **看不到目標分頁**。清單只顯示同一個本機 Space 裡、已連到 Communicate 的 Codex 分頁。請清除搜尋，或點 **Open a Communicate Codex tab** 開啟相容分頁。
- **顯示 Unconfirmed**。在原 Space 重新開啟 Communicate，讓它查回原請求。確認前請先保留原請求，避免手動發出相同內容。

### 選用安裝參數

如果 Herdr 使用自訂設定資料夾，可執行 **.\install-desktop.ps1 -AppHome 'C:\path\to\herdr-app'**。如已有相容的本機 App Server，可執行 **.\install-desktop.ps1 -EndpointFile 'C:\path\to\endpoint.json'**，設定檔須包含 **Endpoint** 和 **TokenFile**。

若要從自訂端點切回安裝器啟動的本機服務，執行 **.\install-desktop.ps1 -UseManagedServer**，再開啟新的 Communicate Codex 分頁。
