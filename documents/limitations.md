# Research & POC 驗證紀錄

後續以兩個真實 Codex 會話完成 Ask／Share。第一輪四段 Core 投遞均需診斷用的 Desktop Enter。第二輪在同一 Space 恢復原 Session，以 Codex App Server 原生佇列完成忙碌排隊、真實回答擷取和整輪草稿保留，不經 PTY 提交。需可連到 owning App Server；獨立 TUI 或其他 harness 的嚴格草稿保護仍待驗證。 [Core 投遞 POC](codex-poc.md) · [Codex 原生佇列 POC](codex-native-queue-poc.md)

工作區起初只有空的 `herdr-communicate/`，專案及直接父層未見 `AGENTS.md` 或 Git 工作樹。已從本機執行檔確認 **Herdr Desktop 0.1.21 / herdr-core 0.1.23**，比對兩個同名 Git tag。原規格所連的 `herdrdev/herdr` 為另一條 **TUI v0.9.5** 版本線。以下 Desktop 的實測在獨立配置和 Core session 執行，未改寫目前的 Desktop 佈局，也未向現有 Agent 送訊息。 [Desktop v0.1.21](https://github.com/herdrdev/herdr-app/releases/tag/v0.1.21) · [Core v0.1.23](https://github.com/herdrdev/herdr-core/tree/v0.1.23) · [TUI v0.9.5](https://github.com/herdrdev/herdr/releases/tag/v0.9.5)

| 驗證項目 | 證據層級 | 結果 |
| --- | --- | --- |
| 本機開發、安裝與連結 | Tested / documented | 安裝版的 `herdr-app check` 可載入並初始化唯讀 Mod。Desktop 的 Mod 以資料夾和 layout 設定載入，熱重載、更新、移除與實際安裝尚未驗證。 |
| Agent / Session 清單 | Tested / documented | Core 啟動並操作兩個固定 fixture，Desktop Mod 的 `agents()`、`focused()` 在 check 載入；真實 Agent 清單與跨 Space 顯示待測。 |
| Session identity | Documented | Core terminal address 可定址。重新啟動、保留終端、替換對話與同一地址重用的界線待測。 |
| Busy / Idle | Tested | fixture 透過 OSC 7501 回報狀態。Core 的 `--if idle` 實際拒絕 working 與原始 `done` 狀態。各真實 harness 的回報仍待測。 |
| 不打斷地提交 | Tested / unsupported | Core 0.1.23 在排隊後檢查狀態。它的 draft wait 有期限，介面沒有永不提交未送草稿的選項，同一個 idle guard 也沒有預期 conversation identity 參數。 |
| 精確擷取本次回答 | Tested / unsupported | 已以真實 Codex 的 rollout 對照 user 請求、assistant 最終回答和完成事件。Core 的 `read` 仍沒有通用的含作者及 turn 身分回答 API。 |
| 回傳及 Share | Tested | 隔離 fixture 與同一 Space 的雙 Codex 都已完成生成、擷取與送達。Claude 與使用者同時操作仍未實測。 |
| 動態 Sidebar Badge | Documented | Desktop sidebar 是 Mod，可以在自有 row UI 繪製。現有內建 Agents / sheet-side 沒有通用逐 Agent badge 注入點。推薦先用可選 layout 整合，保留原有個人配置。 |
| Badge 滑鼠點擊 | Documented | 自有 Mod row 原生 `.on_click` 可支援，內建 row 的外掛注入未支援。若不採 layout 整合，保留全域 Incoming 快捷鍵。 |
| Command Palette | Documented | `mod.json.palette` 載入帶關鍵字的項目。POC 含一個宣告，check 不驗證 palette 的 live discovery。 |
| 搜尋及 Tab | Documented / unsupported | Desktop palette 原始碼有 fuzzy 搜尋，未提供 Tab 自動補齊的鍵盤分支。目標選擇器可在自身對話框支援 Tab。 |
| 全域快捷鍵 | Documented | Windows 預設 `ctrl-shift-p` 打開 palette；可配置直接入口。與本機現有配置衝突及真實按鍵路由待測。 |
| Dialog 與焦點 | Documented | App 有原生 overlay 與 Esc 關閉。check 只檢查初始 Mod，實際打開、輸入、關閉及焦點恢復待測。 |
| Ctrl+Enter | 未驗證 | Desktop 使用 GUI 輸入，應實測鍵盤事件和多行 editor 的優先序。若有衝突，可評估其他直接提交鍵，保留 Send 按鈕。 |
| 無需修改 Herdr | 部分測試 | Mod 載入和 fixture 傳輸已使用公開介面。嚴格的草稿保護與逐 turn 擷取尚無完整原生證據。 |

Core 的條件檢查根據 harness 回報的原始狀態字，使用者介面呈現「Done」不能替代 Core `idle` 判定。Core 的 draft gate 會在期限後放行，所以本輪結果只證明 working 被拒絕。V0.1 的非打斷要求還需驗證草稿與程序身份；如公開介面不足，建議走上游的條件提交擴充。 [Core 0.1.23 輸入實作](https://github.com/herdrdev/herdr-core/blob/v0.1.23/crates/herdr-core/src/input.rs) · [Desktop palette 原始碼](https://github.com/herdrdev/herdr-app/blob/v0.1.21/defaults/frame/palette/main.js)

## 重現

Windows 以 Node 20 執行 `node poc/core-smoke.mjs <herdr-core.exe>`。腳本只對自建 fixture 送訊息，隔離 Core session 與設定，結束時關閉測試終端與 Core，並列印暫存證據路徑。這裡的 Codex 和 Claude 是 mock 標籤。將 `poc/desktop-mod` 複製到暫存路徑後，對副本執行 `herdr-app check <副本路徑>`，並以暫存路徑設定 `HERDR_APP_HOME` 與 `XDG_DATA_HOME`。check 會在傳入的 Mod 資料夾產生編輯器輔助檔。在本次 Windows 沙箱，執行 Node 腳本需要加 `--preserve-symlinks-main`。

## TUI 參考線

`node poc/windows-smoke.mjs <herdr.exe>` 以官方 v0.9.5 Windows binary 通過本機 link、action、popup 啟動與底層 pane 焦點、fixture 往返、metadata set/clear、unlink。測得 `agent.prompt` 接受 working 並拒絕 blocked。TUI 設定支援自訂 sidebar token 和 `plugin_action` 鍵綁定，token 個別點擊與 palette action 注入沒有對應公開介面。側欄實際渲染、終端 Ctrl+Enter、更新及 GitHub 安裝本輪未測。看過上游的 telegram-notify（事件 hook）、github-link-preview（pane 綁定）、dev-layout-bootstrap（layout action）範例。 [TUI Plugin 文件](https://herdr.dev/tui/docs/plugins/) · [Socket API](https://herdr.dev/tui/docs/socket-api/) · [Configuration](https://herdr.dev/tui/docs/configuration/) · [開源範例](https://github.com/ogulcancelik/herdr-plugin-examples/tree/18709cd)
