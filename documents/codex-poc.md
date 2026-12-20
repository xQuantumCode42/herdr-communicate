# 同一 Space 的雙 Codex 真實 POC

以本機 Herdr Desktop 0.1.21、herdr-core 0.1.23、Codex CLI 0.179.0-alpha.5.1 執行。專用 Space `Communicate POC 31F4` 中，`POC Codex` 為 A（`t5`），`POC Codex B` 為 B（`t8`）。兩者各有不同的合成背景資料，使用本機既有登入與 read-only sandbox。

## 完成的往返

測試批次 `03f7f56a`。兩個生成請求只描述詢問的主題，時長由生成端從先前種下的合成背景取得。

| 階段 | 實際回答 | Codex turn ID |
| --- | --- | --- |
| Ask 在 B 生成 | Harbor Cache retains items for 43 minutes. | `01a28f12-0dcc-77d0-92dd-518d2489e884` |
| Ask 回傳到 A | 43 minutes | `01a28f12-3af2-7791-a862-0c0be4838513` |
| Share 在 A 整理 | Prism Scheduler retries after 17 seconds. | `01a28f12-6710-7281-a7a5-696437ad1151` |
| Share 送到 B | 17 seconds | `01a28f12-953d-7211-8085-2701d14c524c` |

擷取器驗證 rollout 的 Session ID，在 user 訊息上尋找唯一請求標頭，定位其 `task_started` 到同一 turn 的 `task_complete`。只有一筆 `assistant / final_answer` 且內容和完成事件一致才接受。送達端也使用相同驗證。Codex rollout 形狀是目前版本的實測證據，尚未驗證其他版本或作為通用 harness 介面。

## 工作與草稿

- 四段都在獨立的測試輸入框放入一個合成的 `z`。派送條件拒絕該草稿，未送出，Core turn 未改變。核對仍是本次建立的草稿後，才清除並繼續運行。另一次獨立觀察中，Codex 回報 `idle` 時畫面仍有這筆草稿。
- 四段都觀察到 `working`，測試期間未對工作中的 Agent 提交第二筆。Core 以 `--if idle` 開始投遞；在隔離 fixture 的負向測試中已驗證 Core 自身會拒絕 working。
- 本機 Windows 的四段 Core 投遞皆回報 `not_started`，合成訊息留在輸入框。受監督的測試核對同一終端、PID、turn 和完整合成訊息後，用 Desktop 原生 Enter 提交一次，沒有重貼。這個診斷步驟僅適用於專用測試會話；正式版遇到結果未知的輸入不能盲目補按 Enter。
- 嚴格草稿保護仍是正式版的發布門檻。這次事先獨占兩個測試會話，畫面核對與輸入之間沒有原子限制。Core 仍可能在等待期限後放行草稿，因此這組結果沒有驗證使用者與程序同時操作下的無人監督派送。原生能力需在同一個提交操作內保證工作狀態和草稿條件，或採用已驗證不接觸既有 composer 的傳輸方式。

Claude 只完成開啟測試分頁與已授權的暫存資料夾信任，啟動後顯示登入過期。依最新範圍，後續往返只使用兩個 Codex 會話。

## 重現條件

`poc/codex-desktop-poc.ps1` 是受監督的測試腳本，需要同一 Space 裡兩個由測試者獨占、以合成種子啟動的 Codex 分頁，以及各自的 rollout 路徑。腳本會切換到測試分頁，並輸出每一段的 Session ID、turn ID、最終回答與使用的提交路徑。若畫面、工作狀態、PID 或請求關聯不符合預期，腳本停止。勿對一般工作會話執行這個測試腳本。
