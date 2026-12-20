# Codex 原生佇列 POC

在 Herdr Desktop 0.1.21 的 `Communicate POC 31F4` Space，重新連線到前一輪的兩個 Codex Session ID。先確認原分頁空閒且沒有草稿，退出使用 `--no-daemon` 的兩個測試 TUI，再以暫存 Codex App Server 恢復原 Session。服務只綁在本機，使用測試權杖及唯讀 sandbox。兩個新分頁為 `POC Native Codex A` 和 `POC Native Codex B`。

POC 將訊息送到同一個 App Server 的實驗性 `thread/queue/add`，以 thread ID 定址，並比對 `clientUserMessageId`、唯一請求全文與已完成的 turn。使用 `thread/queue/list` 觀察等待狀態，使用 `thread/read` 提取同一 turn 唯一的 `agentMessage / final_answer`。送出通訊時不使用終端貼上、Enter、`hc send` 或 turn steering。 [Codex App Server](https://learn.chatgpt.com/docs/app-server) · [Codex 原生佇列實作](https://github.com/openai/codex/blob/main/codex-rs/tui/src/session_queue_commands.rs)

## 觀察證據

批次 `051bcf4c` 先在兩個會話輸入未提交的合成草稿 `z`、`q`。Ask 與 Share 的生成訊息各在目標已有工作回合時入列。實測 `queue/list` 仍列出該訊息，原回合保持 `inProgress`，新訊息尚未開始；之後原回合正常完成，新訊息在同一 Session 開啟獨立回合。兩筆回傳也透過相同原生佇列投遞。

| 驗證 | 實際結果 | 回合 ID |
| --- | --- | --- |
| Ask 的原工作回合（B） | 正常完成，回覆含 `BASELINE_COMPLETE` | `01a28f19-167a-74b1-aa33-1c8a3e3c9df2` |
| Ask 生成（B） | Harbor Cache retains items for 43 minutes. | `01a28f19-3711-7be3-8742-2bfc27637e61` |
| Ask 送達（A） | 43 minutes | `01a28f19-3ecc-7941-96e6-e8317080c7ec` |
| Share 的原工作回合（A） | 正常完成，回覆含 `BASELINE_COMPLETE` | `01a28f19-4b38-76f1-af0a-6364104fe8d8` |
| Share 生成（A） | Prism Scheduler retries after 17 seconds. | `01a28f19-6bba-7880-8605-50d3c7430071` |
| Share 送達（B） | 17 seconds | `01a28f19-bd1c-78c0-9e34-3df7ed9c66f9` |

驗收時兩個合成草稿仍逐字可見，且各自都沒出現在提交的 user history。Share 最後一筆在等待腳本的 45 秒期限內沒有被確認；以唯讀方式重新查詢原批次後，確認原請求已完成、具唯一最終答案，未重送。這表示腳本的等待期限不能直接判定派送失敗。

## 適用條件

本機實測版本為 Codex CLI 0.179.0-alpha.5.1；以該執行檔產生的實驗性 protocol schema 開發 POC。這條路徑要求連到擁有該會話的 App Server，適用本次架構下的 Codex。一般 `--no-daemon` 的獨立 TUI 沒有這個供外部連接的共用端點。斷線、逾時與重啟結果另見[故障恢復 POC](codex-queue-recovery-poc.md)。長期留存、使用者取消與其他 harness 仍待驗證。現有測試分頁與本機測試服務保留供檢查，安裝版 Herdr 的配置未修改。

`poc/codex-native-queue.ps1` 接受專用 endpoint 設定檔、Space ID 和兩個測試終端 ID；支援 `-Inspect` 查閱原生狀態，以及 `-AuditRun` 唯讀核對已排入的批次。腳本的 Session ID 與合成種子限於此 POC。
