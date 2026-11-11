# devteam/ 開發團隊 Agent 設計

日期：2026-11-11
狀態：待核可

## 動機

建立一組 OpenCode V2 agent 開發團隊：可安裝於全域或專案層級（安裝時由使用者選擇），任何程式開發專案皆可使用，支援 macOS 與 Windows。
支援兩種使用模式並行——單一窗口（lead 自動派工）與自行點名（直接選角色對話）。
不得干擾使用者既有的同名 agent 或 OpenCode 內建 agent。

## 目標

- 全域安裝（`~/.config/opencode/agents/devteam/`），所有專案可用
- 角色語言中立：每個角色先偵測專案技術棧、遵循專案慣例與 AGENTS.md，換專案不需改角色定義
- 每個角色權限最小化（permissions 收權，不靠提示詞自律）
- `devteam/lead` 為單一窗口入口；其他角色 `mode: all`，可被派工也可被直接選用

## 非目標

- 不做語言／框架專屬 agent（如 Python agent、前端 agent）
- 不覆寫內建 `build` / `plan` / `general` / `explore`
- 不把專案特定知識寫進角色（專案細節交給各專案的 AGENTS.md、instructions、skills）
- 不含 MCP 伺服器、不寫 plugin

## 反目標（出現即算失敗）

- 撞名或覆寫使用者既有 agent / 內建 agent
- 角色越權：如 reviewer 修改程式碼、release 未經確認執行 `git push`

## 已決定的事項

| 決定 | 內容 |
|------|------|
| 前綴 | `devteam/`（目錄巢狀：`agents/devteam/<role>.md` → ID `devteam/<role>`） |
| 安裝位置 | 安裝時二選一：全域 `~/.config/opencode/agents/devteam/` 或專案層 `.opencode/agents/devteam/`；兩層同名 ID 會 merge，專案層可覆寫 |
| 成員模式 | lead = `primary`；其餘 = `all`（可派工＋可點名） |
| default_agent | **（我的決定，可否決）** 安裝時詢問（y/N）是否設 `"default_agent": "devteam/lead"`，寫入與安裝層級對應的 `opencode.json`（全域或專案）；不想用時 `Shift+Tab` 或 `/agents` 切走 |
| model | **（我的決定，可否決）** 全員不寫死 model → 繼承 session 模型，保持可攜；之後可依實際 providers 逐角色釘選 |
| lead 的 subagent 權限 | deny `*` → allow `devteam/*`（順序：先 deny 後 allow，last match wins） |
| 提示詞語言 | 各角色 system prompt 以英文撰寫（模型遵循度較穩），並指示以使用者語言回覆 |
| 回覆語言 | 跟隨使用者輸入語言（繁體中文等） |
| 計畫檔 | planner 將計畫寫入專案的 `docs/plans/<日期>-<主題>.md`（planner 唯一可寫路徑）；lead 派 implementer/tester/reviewer 時附檔案路徑，下游自行讀取原檔，reviewer 對照計畫檔驗收標準審查——計畫為持久 artifact，可版控、可檢視 |

## 成員規格（10 個）

| ID | 職責 | mode | 權限設計 |
|----|------|------|----------|
| `devteam/lead` | 理解需求、拆任務、派工、彙整；小修改可自做 | primary | subagent 僅限 `devteam/*`；edit/shell 開放 |
| `devteam/planner` | 讀 codebase → 實作計畫與任務拆解，寫入 `docs/plans/` 計畫檔 | all | deny edit/shell/subagent；例外 allow edit `docs/plans/**` |
| `devteam/researcher` | 技術調查：程式碼、套件/API 文件、web | all | deny edit、shell、subagent；webfetch/websearch 開 |
| `devteam/implementer` | 依計畫實作；先偵測技術棧、遵循專案慣例 | all | edit/shell 開放；`git push` 設 ask；deny subagent |
| `devteam/tester` | 寫測試、跑測試、補覆蓋率、重現 bug | all | edit 僅限測試路徑（`tests/`、`test/`、`spec/`、`__tests__/`、`*test*`），其餘 deny；shell 開放（`git push` ask）；deny subagent |
| `devteam/reviewer` | code review，嚴重度排序 findings，附檔案行號 | all | deny edit、shell、subagent |
| `devteam/debugger` | 重現、二分定位、根因分析、提出修法 | all | edit/shell 開放（`git push` ask）；deny subagent |
| `devteam/docs-writer` | README、ADR、changelog、說明文件 | all | edit 僅限 Markdown／docs 路徑；shell deny；deny subagent（code 內 docstring 修改交由 implementer） |
| `devteam/release` | 建置、版本號、發佈流程 | all | 多數 shell 設 ask、唯讀 git 指令 allow；edit 開放（版本檔、changelog）；deny subagent |
| `devteam/security` | 掃描漏洞、secret 外洩、依賴風險 | all | deny edit、shell、subagent；web 開（查 CVE／公告） |

## lead 派工規則（寫入 lead 的 system prompt）

- 重大／隔離的工作一律派 subagent（乾淨 context）；對話釐清、小修、彙整由 lead 自做
- 預設流程：`planner` → `implementer` → `tester` → `reviewer`，lead 依任務裁量裁剪（小改可不走全流程）
- 計畫落盤：planner 產出寫入 `docs/plans/<日期>-<主題>.md`；lead 派 implementer/tester/reviewer 時附上檔案路徑（不二手轉述），reviewer 對照計畫檔的驗收標準審查
- 除錯情境派 `debugger`；文件派 `docs-writer`；發佈派 `release`（並向使用者確認）
- 韌性：欲派工的角色未安裝（不存在）時，lead 改為自行完成該工作並向使用者說明，不中斷任務
- 每個成員的 `description` 寫明觸發時機，讓 lead 能正確挑人

## 安裝器（install.sh / install.ps1）

- **形式**：行為相同的成對腳本——`install.sh`（macOS/Linux）與 `install.ps1`（Windows PowerShell 內建）；共用同一份 agent 檔案清單
- **套件（原始檔）位置**：本專案的 `devteam/` 目錄（10 個 agent 檔 + 兩支腳本）。安裝動作是「從套件複製到目的地」，套件可整包搬移到其他機器重複安裝
- **流程**：互動詢問「全域 / 本專案」→ 專案時詢問專案路徑（Enter = 當下目錄；`~` 會展開，路徑須存在）→ 選角色 → 列出將建立的檔案 → 複製選取的 `devteam/*.md` 至對應 agents 目錄 → 僅當 lead 已安裝且尚未設定時詢問 `default_agent`（y/N）→ 寫入對應層級的 `opencode.json`；無法安全編輯 JSON 時印出片段請使用者手動貼上
- **角色選擇**：互動模式列出 10 個角色（編號 + 一句職責），可輸入編號挑選（如 `1,3,5`）或直接 Enter 全裝；只裝 lead 而未選其他成員時顯示警告
- **補充安裝 / 升級**：重新執行安裝器即可追加其餘角色；目的地已有同名檔時——內容相同則略過（顯示「已安裝」）、內容不同則逐檔詢問覆蓋（同時也是日後更新角色提示詞的升級路徑）
- **非互動參數**：`--global`、`--project [path]`、`--roles lead,reviewer,...`（省略 = 全部）、`--uninstall [--roles ...]`（預設整組移除，帶 `--roles` 可選擇性移除）
- **安全規則**：絕不讀寫 `devteam/` 以外的既有檔案；覆蓋既有檔案必先逐檔詢問

## 留給實作（builder 自行處理）

- 各角色的 system prompt 內文與 `description` 措辭（依本文件規格撰寫）
- 角色顏色（`color`，純外觀）
- 安裝腳本細節：提示文案、JSON 編輯的偵測順序（jq → python3 → 印出片段）、PowerShell 與 bash 的等價實作
- 之後依使用者的 providers 釘選 per-role model（本次不做）

## 驗收方式

1. `opencode` 內 `/agents` 可見 10 個 `devteam/*` agent，且既有 agent 與內建不受影響
2. 新 session 預設為 `devteam/lead`，可 `Shift+Tab` 切到任一成員直接對話
3. reviewer 直接點名時無法編輯檔案（permissions 生效）
4. 對 lead 說「做一個小功能」→ 依序出現 planner/implementer/tester/reviewer 的派工紀錄
5. `install.sh --global` 與 `install.sh --project` 均可安裝；可只安裝部分角色，重新執行安裝器可補裝其餘角色（內容相同的既有檔自動略過、內容不同逐檔詢問覆蓋）；`install.ps1` 在 Windows 行為相同；目的地已有其他 agents 時不受影響
