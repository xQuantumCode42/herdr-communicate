# Codex 原生佇列的故障恢復 POC

在 Herdr Desktop 0.1.21 的 `Communicate POC 31F4` Space，沿用前一輪的兩個 Codex 會話（`t11` 和 `t12`）及兩個未提交的合成草稿 `z` 和 `q`。測試只向本機、經權杖驗證的 Codex App Server 提交訊息。中途沒有貼入文字、按下 Enter 或清理輸入框。

## 斷線與等待逾時

批次 `712803a0` 驗證 Ask 斷線與 Share 等待逾時。兩筆生成請求均先確認 App Server 已受理，並在另一個合成工作回合後排隊。

- Ask 斷開的是 POC 的 WebSocket 觀察端，App Server 與兩個 TUI 繼續運作。新連線用同一組 thread ID、queue ID 與 client message ID 查得原請求仍排隊，後來取得唯一的最終回答，並將 **43 分鐘**送回原會話。
- Share 的本地觀察期限設為 250 毫秒，約 308 毫秒時確認原請求仍排隊並結束短等待。隨後用原識別碼等待同一份回答，並將 **17 秒**送抵目標會話。
- 四筆通訊在各自的會話歷史中都恰有一個同 client ID 的使用者項目，原佇列項目消耗後為零。等待端故障期間沒有再次呼叫 `thread/queue/add` 提交同一個階段。
- 批次 `f617e76d` 交換故障與流程，再驗證 **Ask 等待逾時**和 **Share 斷線**。Ask 約 320 毫秒時結束短等待，後續查回並回傳 **43 分鐘**。Share 重連後仍可查到原佇列項目，後來一度顯示 `interrupted` 且有回答文字。當時沒有回傳；唯讀複查發現同一 turn 已更新為 `completed`，才用該回答送出 **17 秒**。兩筆原請求與兩筆回傳各只出現一次。

## App Server 重啟

批次 `0368cb3e` 先讓兩個會話各執行一個可中斷的合成回合，並確認 Ask、Share 各已受理且仍排隊，再停止專用 App Server 進程並用同端點、同版本、唯讀 sandbox 啟動替代進程。人工注入的重啟使兩個基準回合呈 `interrupted`；測試目標是它們後面的兩筆通訊。

1. 重新連線但尚未恢復會話時，兩個 thread 都是 `notLoaded`，各自的原 queue ID 和 client ID 仍可查到，歷史尚沒有對應使用者訊息。
2. 恢復原 Session ID 後，兩個 thread 一度呈 `active`，佇列與歷史都暫時找不到原請求。POC 保留原收據，沒有重送。稍後唯讀複查取得兩筆原請求的唯一完成回合，確認 App Server 自行接續處理原佇列項目。
3. 核對原回答後，Ask 的 **43 分鐘**和 Share 的 **17 秒**各送達一次。再次執行同批次的完成步驟，結果查的是既有收據，送出意圖與受理事件合計維持 **12 → 12**。
4. 前一批已完成的 Ask／Share 四個回合在重啟後仍可用原收據查回。一開始畫面尚未恢復時，草稿無法確認；之後核對兩個原分頁的輸入框，`z` 和 `q` 仍逐字可見，且從未出現在使用者訊息歷史。

| 流程 | 重啟前 queue ID | 恢復後生成 turn | 回傳 turn |
| --- | --- | --- | --- |
| Ask | `01a28f26-bd11-7e03-a156-f908c0d9c670` | `01a28f26-c4c1-7141-8dbd-0b79b624007b` | `01a28f28-3ae2-7220-b686-0facf7ec1855` |
| Share | `01a28f26-bd08-7363-8489-a20e531d2d9b` | `01a28f26-c446-73e2-b562-6d533eff410f` | `01a28f28-43b4-7761-ab84-c16ddbbe4157` |

## 暫時查無的處理

POC 在送出前先把 thread ID、client message ID 和意圖寫入本機 JSONL，收到 App Server 收據後保存 queue ID。恢復時先查 `thread/queue/list`，再查 `thread/read` 的回合歷史。兩者都暫時查無，或原回合尚未確認完成時，保留原收據並持續查詢，逾時後仍可唯讀查回。只在同一回合確認為 `completed` 且有唯一的最終回答時，才啟動回傳階段。client message ID 用於關聯；同一 RPC 反覆提交能由服務端去重的保證，本輪沒有驗證。 [Codex App Server](https://learn.chatgpt.com/docs/app-server) · [上游關於提交冪等性的議題](https://github.com/openai/codex/issues/67930)

重啟測試在收到收據後執行，資料保存在原儲存區。儲存區更換、斷電與跨機器還原仍未驗證。

## 送出後、讀取收據前斷線

批次 `3fc0ec22` 沿用同一個 Space 的 `t11` 和 `t12`，並保留原本的合成草稿 `z` 與 `q`。兩個請求都先落盤 thread ID、client message ID 與送出意圖，再單次寫入原生 `thread/queue/add` WebSocket frame。客戶端寫入完成後立即中止該連線，之後沒有在原連線讀取任何 frame。因此測試端沒有取得原始收據，本地寫入成功也不足以證明 App Server 已受理。

| 請求 | 原 client message ID | 重連後的觀察 | 最終唯讀複查 |
| --- | --- | --- | --- |
| Ask | `92f501ac-8436-4eda-a4c0-b5aea921311c` | 用原 ID 找到排隊項目，取得佇列 ID `01a28f2d-0a3b-7883-9a61-eee6f445e218` | 原 turn `01a28f2d-33d0-7882-a268-078eae0404f2` 的唯一回答為 **43 分鐘**。回傳 turn `01a28f2d-3bbd-7320-845f-c472dd507290` 也只有一筆。 |
| Share | `823ee43a-472f-4936-b71b-102afc0b5a98` | 佇列和回合歷史都查無此 ID。當時的合成工作回合後來正常完成。 | 約 45 秒觀察期結束及後續獨立稽核仍查無，維持**提交結果未確認**，沒有重新排隊或建立回傳。 |

兩個原請求各只有一筆送出意圖及一次 WebSocket 寫入。Ask 在歷史中只有一筆對應項目，Share 為零。兩份草稿最後仍逐字可見，且均未出現在提交歷史。這組結果確認原 client message ID 可以找回已可觀察的提交，也驗證查無時保留不確定狀態。它沒有建立伺服器接受後一定可查回或同 ID 重新提交的去重保證。

## 已確認受理後，成功收據在客戶端處理前遺失

批次 `efb99868` 沿用同一 Space 和兩個原 Codex 會話，各發出一筆**全新的**合成請求。故障注入層截下 App Server 的成功回應，保存隔離的測試證據；獨立唯讀連線在斷線前以原 client message ID 查到同一 queue ID。故障注入層隨後關閉原連線，提交端仍只有送出意圖、thread ID 和 client message ID。這是應用傳輸層的收據遺失模擬，成功回應曾到達故障注入層。

| 新請求 | 原 client message ID | 獨立觀察確認的 queue ID | 原回合及回傳 |
| --- | --- | --- | --- |
| Ask | `a23f60cf-2e5f-42a0-8773-e2433baec887` | `01a28f30-f6dd-7920-9b5d-7d40c1b76af2` | `01a28f31-2140-7f81-9c74-762e18f0b264` 查回 **43 分鐘**，回傳 `01a28f31-2f7f-7930-825f-71b9864a22bd`。 |
| Share | `4c551bbe-0a71-429b-ab9a-6924dd0d6156` | `01a28f31-3ccd-7f61-8765-6af0f485fc68` | `01a28f31-677f-79e3-8e4d-f30372d13742` 查回 **17 秒**，回傳 `01a28f31-6f97-7923-8530-198d853d0cee`。 |

重連後兩筆都只用 thread 範圍內的原 client message ID 匹配佇列，之後用同一個 ID 匹配原回合並驗證唯一最終回答。queue ID 只用來事後核對兩次觀察指向同一項目。原請求與兩筆回傳各只有一個使用者項目。兩份原草稿仍逐字可見且未被提交。前一批 `3fc0ec22` 的 Share 在唯讀複查中仍查無，原意圖維持未確認且未重送。

## 重現

`poc/codex-native-queue.ps1` 的 `-Recovery ReconnectAndTimeout` 測試 Ask 斷線、Share 逾時，`-Recovery TimeoutAndReconnect` 交換兩個情境。`-Recovery Restart` 會重啟原 POC 的本機服務並以原收據恢復；僅在專用合成會話上使用。`-Recovery BeforeReceipt` 在兩筆原請求的 WebSocket 寫入後、不讀取收據就斷線。`-Recovery AcceptedReceiptLost` 攔截成功收據並以獨立連線驗證受理，再斷線恢復。`-ReconcileRecoveryRun <批次 ID>` 只查詢；`-FinishRecoveryRun <批次 ID>` 以檔案鎖補齊經過驗證且尚未送出的回傳階段，已受理的階段直接查現有收據，只有回傳意圖而無收據時停止。本機證據保存在暫存目錄 `herdr-communicate-native-queue` 內，檔名為 `recovery-<批次 ID>.jsonl`。
