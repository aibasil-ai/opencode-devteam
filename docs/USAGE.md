# devteam 使用說明

安裝完成後（見 [README](../README.md)），這份文件說明日常怎麼用：兩種使用模式、每個角色的實際用法、派工時會發生什麼，以及常見場景的配方。

## 開始之前

1. 在目標專案開啟 `opencode`
2. 按 `/agents`（或 `Ctrl+X` → `A`）確認看得到 10 個 `devteam/*` agent
3. 選擇進入方式：選 `devteam/lead` 開團，或直接選某個角色督工
   - 若安裝時有把 lead 設為預設 agent，新 session 會自動以 lead 開場；沒設定的話新 session 是內建 `build`，要手動切

## 兩種使用模式

### 模式一：單一窗口（跟 lead 講話）

你只描述需求與驗收標準，lead 負責拆解、派工、彙整：

```text
你：我要做一個匯出 CSV 的功能，欄位格式照既有的 export module，做完要有測試。

lead：先派 planner 出計畫 →（計畫寫入 docs/plans/2026-11-14-export.md）
      派 implementer 依計畫實作 → 派 tester 補測試 → 派 reviewer 審查
      → 彙整：改了哪些檔、測試結果、review findings
```

特點：

- 每個成員在**乾淨的子 session** 跑，結果回報給 lead 彙整，過程你隨時可以插話調整
- 預設流程 planner → implementer → tester → reviewer，**小任務 lead 會自行裁剪**（直接做或跳過某段），不用每次走全套
- bug 派 debugger、文件派 docs-writer、發佈派 release（發佈動作一定先跟你確認）
- 某個角色沒安裝時，lead 會**自行接手**並跟你說明，任務不中斷
- 想盯緊一點，可以在需求裡直接說：「先出計畫給我確認再動工」，lead 會停在計畫階段等你點頭

### 模式二：自行點名（直接跟某個角色講話）

`/agents` 或 `Shift+Tab` 切換到任一角色，像親自督工——對話延續當下 session 的脈絡，且**權限跟著角色走**（唯讀角色點名後照樣唯讀）。兩種模式隨時混用：先跟 reviewer 直接討論，再叫 lead 接手派工。

## 各角色用法與範例 prompt

| 角色 | 什麼時候直接點名 | 範例 prompt |
|------|------------------|-------------|
| `lead` | 要開團、要彙整多段工作 | 「把這三個 issue 整理成一次開發計畫並執行」 |
| `planner` | 想先看計畫再動工 | 「針對支援多租戶寫一份實作計畫」 |
| `researcher` | 調查問題、查外部文件 | 「這個 repo 的錯誤處理集中在哪？附檔案行號」 |
| `implementer` | 你自己已經想清楚要改什麼 | 「照 docs/plans/2026-11-14-export.md 的任務 1 實作」 |
| `tester` | 補測試、重現 bug | 「為 src/export/ 補測試；先把這個 bug 寫成會失敗的測試」 |
| `reviewer` | 改完想被挑毛病 | 「review 我目前的改動」 |
| `debugger` | 有 bug 要找根因 | 「使用者回報匯出時中文變亂碼，找出根因並修掉」 |
| `docs-writer` | 文件落後於程式 | 「把這次的新功能寫進 README 與 CHANGELOG」 |
| `release` | 要發版 | 「版本升到 0.2.0，準備發佈」（每個危險指令都會先確認） |
| `security` | 上線前的安全檢查 | 「掃描 hardcode secret 與依賴風險」 |

## 派工時實際發生什麼

1. **計畫落盤**：planner 把完整計畫寫到 `docs/plans/<日期>-<主題>.md`（含脈絡、編號任務、每項的範圍／風險／驗收標準、待確認問題），回覆 lead 一個路徑與摘要——計畫是 repo 裡的檔案，你可以直接看、直接改
2. **一手交棒**：lead 派 implementer / tester / reviewer 時附上計畫檔路徑，三個角色各自讀原檔，lead 不轉述內容
3. **對照審查**：reviewer 除了就碼論碼，還會對照計畫檔的驗收標準，回報「符合／偏離」
4. **彙整回報**：lead 回報派了誰、收回什麼、下一步是什麼

## 常見場景配方

| 場景 | 做法 |
|------|------|
| 開發新功能 | 跟 lead 說需求＋驗收標準 → 走完整流程 |
| 快速小改 | 跟 lead 說，它會自行處理或直接派 implementer（跳過 planner） |
| 查怪 bug | 跟 lead 說症狀 → 派 debugger；或直接點名 debugger |
| 上線前總檢查 | 直接連點 reviewer → security，兩份報告自己看 |
| 只想討論設計 | 直接點名 planner 或 researcher，不動手 |
| 文件還債 | 直接點名 docs-writer |
| 發佈 | 直接點名 release，或交給 lead（它會先向你確認才發佈） |

## 權限行為（機制強制與提示詞約定）

| 角色 | 改檔 | shell | 派工 |
|------|------|-------|------|
| `lead` | ✓（`git push` 會先問） | ✓ | 僅 `devteam/*` |
| `planner` | 僅 `docs/plans/` | ✗ | ✗ |
| `researcher` / `reviewer` / `security` | ✗ | ✗ | ✗ |
| `implementer` / `debugger` | ✓ | ✓（`git push` 先問） | ✗ |
| `tester` | 僅測試路徑（內建編輯工具） | ✓（`git push` 先問） | ✗ |
| `docs-writer` | 僅 Markdown／docs（`.opencode/agents/devteam/**` 與 `devteam/**` 除外） | ✗ | ✗ |
| `release` | ✓ | 逐條詢問（`git status/log/diff` 免） | ✗ |

各項保證的強度不同：

- **機制強制**（permissions 規則，親自點名也生效）：唯讀角色的 edit／shell／派工被拒絕；tester 的內建編輯工具只能寫測試路徑；可執行 shell 的角色 `git push` 會詢問。
- **提示詞約定**（system prompt 內的要求，非機制強制）：如 tester 不改 production code、release 發佈前向你確認。
- **範圍例外**：shell 指令不受 edit 路徑規則限制，tester 仍可能透過 shell 寫非測試檔；唯讀角色未限制的其他內建動作（如 webfetch、worktree 建立）預設允許，MCP 工具有各自的權限動作；`ask` 詢問可能被先前「一律允許」的核准覆蓋，不再逐次提示。

## 專案客製

- **覆寫單一角色**：在專案放 `.opencode/agents/devteam/<role>.md`（同名 ID 與全域 merge），可調整權限或提示，例如讓 tester 額外允許某個非典型測試目錄
- **專案慣例**：每個角色動手前會先讀專案的 `AGENTS.md` 與 instructions——框架細節、測試指令、發佈流程寫在專案那邊，不用改角色檔

## 維護

- **升級角色**：更新套件後重跑安裝器；內容不同的既有檔會逐檔問你是否覆蓋，相同的自動略過
- **補裝角色**：重跑 `install.sh --project`（或 `--global`），勾選要追加的即可
- **移除**：指定原本的安裝範圍，再用 `--uninstall` 檢查整組角色，或用 `--uninstall --roles reviewer,security` 只檢查指定角色。PowerShell 可用 `-Uninstall -Roles 'reviewer,security'`。
  - 有安裝紀錄且內容未變的角色會直接移除；唯讀或無法安全移除的檔案會保留並提示原因。
  - 安裝後有改過的角色與沒有安裝紀錄的角色（例如自建或舊版安裝）會顯示不同原因，逐檔詢問。只有回答 `y` 才刪除。
  - 按 Enter、回答 `n` 或在非互動環境執行，都會保留需確認的檔案，並在結束時列出。檔案若在你回答前再次變更，也會保留，請確認最新內容後再執行。仍留在角色目錄的檔案會繼續被 OpenCode 載入。
  - 整組移除會檢查角色目錄中的直接子層 Markdown；OpenCode 也可能將放在這裡的 Markdown 筆記載入為角色。若只是筆記，建議放在角色目錄之外。

維護安裝器時，可執行 `pwsh -NoProfile -File devteam/tests/uninstall-regression.ps1` 在暫存專案跑回歸測試。加上 `-PrepareInteractive` 可產生需要用實際終端機回答提示的測試案例。

維護角色檔時，可執行 `pwsh -NoProfile -File devteam/tests/role-frontmatter-check.ps1` 檢查 `devteam/` 與 `.opencode/agents/devteam/` 角色副本一致與 frontmatter 形狀（30 項靜態檢查）。

## 小技巧

- **語言**：所有角色會跟隨你輸入的語言回覆（繁體中文等）
- **模型**：派工的子角色繼承父 session 當下選的 model，想省成本可在 `/models` 切換，或在專案層覆寫個別角色的 `model`；用 `/agents` 切換到主角色時，session 的 model 不會跟著換
- **計畫檔是溝通介面**：對計畫有意見，直接改 `docs/plans/` 裡的檔案再叫 lead 繼續，比在對話裡重述更精準
- **角色 description 就是最小使用手冊**：`/agents` 清單裡每個角色的一句話說明，就是該角色的觸發時機
