# 開發計畫

1. **Research & POC** — Desktop 0.1.21 / Core 0.1.23 已確認。隔離 Core 傳輸 fixture、working guard、Desktop Mod 靜態載入，以及同一 Space 雙 Codex 經 App Server 原生佇列的真實往返、工作順序和草稿保留已驗證。後續門檻包括 App Server 啟動與連線生命週期、終端換程序與會話身份，以及原生焦點恢復和多行快捷鍵。Claude 先暫緩。
2. **架構確認** — 定案同一 Space 與跨 Space 的資料授權、首批 harness、可寫通訊資料的位置及保留策略。已定案維持嚴格草稿保護，Core 的逾時放行不符合要求。確認可依賴的投遞與答覆擷取介面後，再凍結 adapter 與重啟策略。
3. **V0.1** — 實作 Ask / Share、Auto / Manual、對話框、Incoming、Sidebar 標記與鍵盤入口、簡單狀態紀錄與模式設定。依已驗證的平台能力交付。
4. **驗收** — 測量兩段的忙碌等待、並行排程、Manual 接受/拒絕、Approve All 快照、Esc、會話換人或關閉、超時、結果未知時重啟、鍵盤和滑鼠、焦點恢復、安裝、更新及移除。
5. **後續版本** — Send as-is、MCP Integration、Discover、Broadcast。後續 MCP 設計再評估循環等待、重複提問與消耗上限。

## 開始實作的第一個切片

首批支援 Herdr Desktop 同一 Space 內、已連到可驗證 App Server 的兩個 Codex 會話。先交付由 Desktop 呼叫的最小通訊核心，包含兩段 Ask／Share、持久化工作紀錄與唯讀狀態查詢。沿用 Codex App Server JSON-RPC 及 Herdr Desktop Mod 入口。完整對話框、Manual 與側欄沿用上面的 V0.1 順序。

第一批 Windows 通訊核心與 PowerShell CLI 已實作。現階段由呼叫端提供原 App Server 端點並喚起恢復流程，Desktop Mod 入口沿用後續整合計畫。使用方式見 [README](../README.md)。

1. **會話配對。** 將使用者選中的 Desktop terminal 綁定到 Space、App Server 與原 thread ID。每段提交前重驗目標來源；舊終端換程序或目標移出原 Space 時保留紀錄並停止派送。
2. **兩段各自持久化。** 每段有穩定的 request ID、client message ID、目標 thread ID、提交狀態與已知 queue ID。意圖落盤後才進行首次提交。以單一寫入者處理工作紀錄及同一階段的狀態更新。
3. **恢復先查原收據。** 先查佇列，再查原會話的回合歷史；缺少 queue ID 時依 thread ID 與原 client message ID 查找。暫時查無保留未確認狀態。只有唯一且已完成的原回合具最終回答時，才產生一次回傳意圖。以相同方式查核回傳段。
4. **沿用 POC 驗收。** 在同一個 Space 測試兩段正常投遞、前一回合忙碌、成功收據被攔截、首次查無、逾時、客戶端重連與 App Server 重啟。驗收應包含原草稿完整保留、兩段各只有一個匹配回合，以及重新啟動恢復流程時既有收據會被重用。

實作期間同步驗證 Desktop 入口能如何取得持有原會話的 App Server，以及 Mod 熱重載、視窗關閉和 Core 重啟的生命週期。跨 Space 授權、其他 harness、資料保留期限與正式設定 UI 依後續階段定案。
