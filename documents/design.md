# 技術選型與設計建議

## Host

建議優先採用 Desktop 原生 JavaScript Mod（QuickJS / GPUI）與 herdr-core 的 `hc` 介面。可沿用 Desktop 的 palette、keys、dialog 及側欄元件，且 Mod 不需要額外 Node 執行環境。Node 僅用於本輪的 Windows 測試腳本。先用 CLI 明確驗證 schema、argv 與錯誤形狀，再評估是否有理由增加 Core RPC client。正式版載入時檢查所需 Core 功能與版本。

Desktop 原始碼使用 `agents()`、`terminals()`、`focused()`、`openOverlay()`、`hc()`。調查了 bundled `agents` 和 `prompt` 的 UI 模式，以及社群 Visible Files 的單鍵 popup 用法。Mod 的 `mod.json` 可以宣告帶關鍵字的 palette 項目，`keys.json` 可綁定 app command。自訂 Mod command 需要有已顯示的接收器，因此先驗證 palette 和快捷鍵可直接打開指定表單，避免為了路由命令增加常駐畫面。側欄先以可選的 layout 整合驗證每個 Agent row 的信封和點擊範圍。 [Desktop 0.1.21 Mod 說明](https://github.com/herdrdev/herdr-app/blob/v0.1.21/defaults/AGENTS.md) · [agents 原始碼](https://github.com/herdrdev/herdr-app/blob/v0.1.21/defaults/mods/agents/main.js) · [Visible Files](https://herdr.dev/mods/cunderw/herdr-mods--visible-files/)

## 身分、佇列和傳輸

雙 Codex 的優先方案是已通過實測的 App Server 原生佇列。在同一 server 上以 thread ID 和 client message ID 定址，等待前一 turn 完成後生成，透過 thread history 驗證最終回答與送達。這條路徑保留終端 composer，並跳過 Core 的 PTY 輸入與草稿逾時限制。目前只驗證已連到共用 App Server 的 Codex。故障恢復須保存原收據，跨佇列和歷史複查；暫時查無時不重新提交。下方 Core 路徑保留作為早期研究紀錄。 [Codex 原生佇列 POC](codex-native-queue-poc.md) · [故障恢復 POC](codex-queue-recovery-poc.md)

提交前持久化 thread ID、client message ID 和送出意圖。若在取得收據前斷線，依原 ID 查佇列與歷史；只有確認到同一請求及其最終結果後才回傳。查無時保存未確認狀態，避免以重送製造重複請求。雙 Codex 實測分別觀察到原 Ask 可查回，以及原 Share 查無。

- Request 儲存 id、kind、來源和目標識別、instruction、mode、status、result、createdAt、completedAt、error。顯示名稱與 harness 作為紀錄快照。識別至少綁定 Core 實例與 terminal address，並在每次生成、讀取與送達前重新核對可用的原生會話識別。address 只能定位終端，復原、換程序或同一 harness 開新對話時需能確定仍是當初選定的會話。
- 狀態依序為 awaiting acceptance（Manual）、queued、processing、waiting for delivery、delivered，終止狀態為 rejected、failed、cancelled。Incoming 開啟時擷取 request ID 快照，接受/拒絕以仍在等待接受為條件；Approve All 使用該快照的剩餘 ID。Sidebar 從同一狀態派生計數。
- 單一 worker 按建立順序領取可執行的階段，忙碌端點暫緩，避免一筆等待堵住其他可執行請求。對同一終端序列化以 Reserve、生成、讀取或送達為界的階段；跨終端等待時不持有鎖。採 `hc send --if idle`，由 Core 在輸入佇列內再次檢查回報狀態。只在確定零輸入的錯誤下重新排隊。送出結果不明時保留失敗狀態供檢查，避免重啟後重複提交。草稿和身份的邊界見 limitations。
- `hc send --wait` 用於觀察這次提交後的 turn，並檢查 `started`、`wait.ended`、`wait.reason`、`wait.status`、turn 與目標身分。等待完成和內容擷取是兩件事。POC 用唯一標記驗證 fixture 的輸出，再送交另一端；真實 Agent 要先證明能驗證屬於該 turn 的最終回答。優先驗證 harness 可用的結構化回應，再評估經過實測的回應檔案交接。畫面尾端截取不足以驗證回答作者及內容完整性。
- 全域模式適用小型 Mod 持久儲存。通訊紀錄先評估單寫入者與本機檔案的原子更新，保留每次外部操作的意圖和結果。用實測確認 Mod 關閉、熱重載和整個視窗退出的生命週期，再決定 worker 是否需要獨立於視窗。未確定送出結果的工作進入 failed，等候尚未開始的工作經身分、期限重新驗證後才可繼續。 [Core 0.1.23 輸入佇列](https://github.com/herdrdev/herdr-core/blob/v0.1.23/crates/herdr-core/src/input.rs) · [等待結果](https://github.com/herdrdev/herdr-core/blob/v0.1.23/crates/herdr-core/src/wait.rs)

建議第一輪真實驗證限定同一台機器與同一 Space、使用無敏感資料的兩個既有測試會話。跨 Space 政策與正式可支援的 harness 需先定案。交付 payload 附上來源、類型、Request ID、參考用途，並保持原來的權限流程。傳送時輸入會被提交給接收 Agent，可能引發一次新 turn，應驗證提示能讓接收端只吸收參考內容。文字標記本身沒有隔離能力。
