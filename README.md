# devteam — OpenCode V2 跨專案開發 Agent 團隊

一組可直接安裝到 [OpenCode V2](https://opencode.ai/docs/) 的開發團隊 agent：全域或專案層級皆可安裝、任何程式開發專案皆可使用（角色語言中立，自動偵測技術棧），並支援單一窗口派工與自行點名兩種使用模式。

## 角色

| 角色 | 職責 |
|------|------|
| `devteam/lead` | 主控：理解需求、拆解任務並派工，彙整結果（小修改可自行處理） |
| `devteam/planner` | 實作計畫與任務拆解，寫入 `docs/plans/` 計畫檔供下游與審查對照 |
| `devteam/researcher` | 技術調查：程式碼、套件/API 文件、web，附出處（唯讀） |
| `devteam/implementer` | 依計畫寫碼，遵循專案技術棧與慣例 |
| `devteam/tester` | 撰寫與執行測試、重現 bug、補覆蓋率（僅動測試路徑） |
| `devteam/reviewer` | code review，嚴重度排序 findings 附檔案行號（唯讀） |
| `devteam/debugger` | 重現問題、二分定位、根因分析並提出修法 |
| `devteam/docs-writer` | README、ADR、changelog 與說明文件（僅動 Markdown／docs） |
| `devteam/release` | 建置、版本號、發佈流程（危險指令一律先確認） |
| `devteam/security` | 掃描漏洞、secret 外洩與依賴風險（唯讀） |

每個角色的限制分兩層：**permissions 機制**強制約束內建工具（唯讀角色拒絕 edit／shell／派工、tester 的「僅測試路徑」只限內建編輯工具、可執行 shell 的角色 `git push` 設為詢問），**提示詞約定**則是 system prompt 內的要求（如 tester 不改 production code）。注意範圍例外：shell 指令不受 edit 路徑規則限制；唯讀角色未限制的其他內建動作（如 webfetch、worktree 建立）預設允許，MCP 工具有各自的權限動作；`ask` 型詢問可能被先前「一律允許」的核准覆蓋。詳見[使用說明](docs/USAGE.md#權限行為機制強制與提示詞約定)。

## 安裝

套件本體是 `devteam/` 目錄（10 個 agent 檔 + 安裝器），可整包搬移到任何位置重複使用。

```bash
# macOS / Linux — 互動模式（詢問全域或專案、專案路徑、勾選角色）
bash devteam/install.sh

# 常用旗標
bash devteam/install.sh --global --set-default-agent     # 全域安裝 + lead 設為預設 agent
bash devteam/install.sh --project /path/to/repo --roles lead,reviewer,tester
bash devteam/install.sh --project /path/to/repo --uninstall --roles reviewer
```

```powershell
# Windows（PowerShell 內建，行為與 install.sh 相同，-Flag 與 --flag 皆可）
powershell -ExecutionPolicy Bypass -File devteam\install.ps1 -Global -SetDefaultAgent

# 只移除指定專案中的 implementer
.\devteam\install.ps1 -Project 'C:\path\to\repo' -Uninstall -Roles implementer
```

安裝行為：

- **層級**：全域 `~/.config/opencode/agents/devteam/`，或專案 `<repo>/.opencode/agents/devteam/`；互動模式選 [p]roject 後可輸入專案路徑（Enter = 當下目錄），或以 `--project <路徑>` 從任何位置直接指定
- **選角色**：互動模式輸入編號（如 `1,3,5`）或 Enter 全裝；只裝 lead 會提示缺隊友
- **補裝 / 升級**：重新執行安裝器即可追加其餘角色；內容相同的既有檔自動略過，內容不同則逐檔詢問覆蓋
- **default_agent**：安裝時可選擇是否把 `devteam/lead` 設為預設（寫入對應層級的 `opencode.json`）；不設定則新 session 維持內建 `build`
- **解除安裝**：使用原安裝器，加上 `--uninstall`（PowerShell 用 `-Uninstall`），並指定原本的安裝範圍。只有有安裝紀錄且未被修改的角色會直接移除；已修改或無安裝紀錄的角色會逐檔詢問。非互動執行時會保留這些檔案，並列出原因。

## 使用

- **單一窗口**：選用 `devteam/lead`，它會拆解任務並依序派工 planner → implementer → tester → reviewer（bug 派 debugger、文件派 docs-writer、發佈派 release），再彙整回報；planner 的計畫會寫入 `docs/plans/` 計畫檔，下游依 lead 給的路徑讀取原檔，reviewer 對照計畫檔審查；需要哪個角色沒安裝時 lead 會自行接手不中斷
- **自行點名**：`/agents`（或 `Shift+Tab`）直接切換到任一角色對話，像親自督工；權限跟著角色走，唯讀角色點名後也一樣唯讀
- 兩種模式可隨時混用；詳細用法與場景配方見[使用說明](docs/USAGE.md)

## 專案客製

- **覆寫角色**：在專案放 `.opencode/agents/devteam/<role>.md`，同名 ID 會與全域 merge，專案層可調整權限或提示
- **專案慣例**：角色的可攜規則會先讀專案的 `AGENTS.md` 與 instructions——各專案的框架細節、測試指令、發佈流程寫在那裡，不寫死在角色裡

## 文件

- 使用說明：[`docs/USAGE.md`](docs/USAGE.md)
- 設計文件：[`docs/superpowers/specs/2026-11-11-devteam-agents-design.md`](docs/superpowers/specs/2026-11-11-devteam-agents-design.md)
- 實作計畫：[`docs/superpowers/plans/2026-11-11-devteam-agents-plan.md`](docs/superpowers/plans/2026-11-11-devteam-agents-plan.md)

## 需求

- [OpenCode](https://opencode.ai) V2
- 安裝器：macOS/Linux 內建 bash；Windows 內建 PowerShell 5.1+（JSON 編輯優先使用 jq 或 python3，皆無時印出手動片段）
