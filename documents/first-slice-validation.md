# 第一個切片驗收

2026-12-20 以 Herdr Desktop 0.1.21、Core 0.1.23 和 Codex CLI 0.179.0-alpha.5.1，在原本的 `Communicate POC 31F4` Space 使用 `t11` 和 `t12` 驗收 Windows PowerShell 入口。

| 流程 | 本機 Request ID | 生成結果與回合 | 送達結果與回合 |
| --- | --- | --- | --- |
| Ask | `a445a0ab-6b1e-4eae-a523-13133e2ca0bd` | B 回答 **43 分鐘**，`01a28f39-ec2e-7530-99b3-801f1a2639b1` | A 確認收到，`01a28f3a-2cef-7053-88aa-f580a6b39015` |
| Share | `d81227dd-e88d-455c-90a6-f1382e23f0c6` | A 整理 **17 秒**，`01a28f3b-cecf-7d33-a208-0029a9bd1094` | B 確認收到，`01a28f3c-e348-7590-96c9-2e0db4051fdd` |

Ask 分開執行首次派送、`status -Live` 和 `resume`。查詢已能看見生成結果，本機紀錄的雜湊仍相同，且回傳段尚未建立。Share 在 CLI 的第一個等待期限內仍顯示回合執行中；重新連線後用原 client message ID 查回回答，再完成唯一的回傳段。

恢復驗收複製這兩份已完成的紀錄並移除兩段 queue ID，將回傳段設為未確認。兩份副本的 `status -Live` 都以原 client message ID 查到兩段原回合，沒有修改副本。對副本執行 `resume` 時取回原回傳回合，對原已完成紀錄重跑也沒有修改紀錄。在真實 App Server 另查一個從未提交的合成意圖，保留原 ID 和 `unconfirmed`，沒有開出回傳段。

原本兩個分頁的 `z`、`q` 草稿仍逐字可見，兩者均未出現在已提交的使用者訊息歷史。前一輪未確認 Share 的原 client message ID 仍查無，未提交替代請求。

本機回歸測試另涵蓋生成與送達的收據遺失、讀取後找不到原 ID、待處理階段不提前回傳、終端綁定改變時停止第二段，以及已完成請求的重入。第一階段的 CLI 由呼叫端啟動和恢復。長駐程序、Desktop Mod 入口及 App Server 自動配對仍待後續整合。

## 0.1.0 Desktop Mod 與發行包

- 解壓發行 ZIP 後，以內含的安裝指令安裝至暫存 Herdr App Home，通過 `herdr-app check`。ZIP 僅包含執行與安裝所需的檔案及使用者 README；未包含端點設定、權杖、工作紀錄或 POC。以暫存 Git 工作樹驗證已忽略 `release/`。
- 在本機 Herdr Desktop 原本的 Space 上，開啟了已安裝的原生 Palette 和 Communicate 表單。表單顯示來源 `t11`、同 Space 的目標 `t12`，以及重新開啟時的 **Delivered** 歷史。Windows UI 工具初始化失敗，因此本輪以 Herdr 的原生命令及截圖確認畫面，並直接呼叫表單使用的橋接入口驗證提交，未執行實體按鍵或點擊測試。
- 兩筆背景請求在表單關閉後完成。Ask `e6465e01-b5cf-4aae-903f-95773ad76065` 回傳 **43 分鐘**；Share `2b20c00c-487f-4bfe-ac50-7308944396d5` 分享 **17 秒**。從解壓的發行包重裝後，重用相同的 form ID 仍得到原紀錄，未寫出新的提交。
- 在隔離的發行包安裝中，以原請求 ID 和 client message ID 建立缺少 queue ID 的恢復副本，再啟動已安裝的背景執行程序。Ask 和 Share 都查回原回傳回合，分別為 `01a28f48-8f54-7523-806a-6fc8ccc9c296` 和 `01a28f48-91bc-7192-9ef9-7734d7ca461b`。兩份草稿仍逐字可見且未提交，上一輪未確認的 Share 仍查無且未重送。
- 目標選擇問題復現時，原測試 Space 只剩一個 PowerShell 分頁，原有 Codex 終端已結束。修正版顯示沒有來源 Codex 的原因、同 Space 找不到目標的處理步驟，以及明確的目標選取狀態。重新接回原兩個 Session ID 後，實機表單以 `t14` 為來源、`t13` 為可選目標。
- 全新隔離安裝使用無參數的安裝器啟動 Codex CLI 內建服務。以表單使用的 `new-tab` 橋接入口開啟兩個不同的 Codex thread，並用 `PrepareOnly` 確認兩個分頁可配對。初始化只寫入連線標記，沒有開始模型回合或投遞 Ask／Share。更新既有安裝時仍沿用原端點和工作紀錄。
