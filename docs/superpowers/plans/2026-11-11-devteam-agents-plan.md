# devteam 開發團隊 Agent 套件 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

> **歷史註記：** 本文件為 2026-11-11 的歷史實作計畫，其中角色 frontmatter 範本、規則清單與驗證行數是當時快照；現行角色規則以 `devteam/*.md`（套件來源）為準，照本文件重跑驗證指令可能與現況不符。

**Goal:** 建立可安裝於 OpenCode V2 全域或專案層級的 `devteam/` agent 團隊套件（10 個 agent + 跨平台安裝器），支援選擇性安裝、補充安裝與升級。

**Architecture:** 套件即目錄——10 個 agent Markdown 檔放在 `devteam/`，安裝器以「自己所在目錄」為套件來源，把選取的檔案複製到 `~/.config/opencode/agents/devteam/`（全域）或 `<project>/.opencode/agents/devteam/`（專案），並可選擇性把 `default_agent: "devteam/lead"` 寫入對應層級的 `opencode.json`。

**Tech Stack:** OpenCode V2 agent Markdown frontmatter（`description`/`mode`/`color`/`permissions`）；`install.sh`（bash，JSON 編輯依序嘗試 jq → python3 → 印出片段）；`install.ps1`（PowerShell 5.1+，原生 JSON cmdlet）。

**Spec:** `docs/superpowers/specs/2026-11-11-devteam-agents-design.md`

## Global Constraints

- Agent 檔一律放在 `devteam/<role>.md`，ID 即 `devteam/<role>`；不得使用會覆寫內建（`build`/`plan`/`general`/`explore`）或使用者既有 agent 的 ID。
- Frontmatter 只用 V2 欄位：`description`、`mode`、`color`、`permissions`。**禁止** legacy 欄位：`temperature`、`top_p`、`prompt`、`permission`、`tools`、`disable`、`maxSteps`。**不得**寫 `model:`（繼承 session 模型）。
- Permissions 為有序規則、last match wins：先寫廣域 deny，再寫例外 allow。
- System prompt 以英文撰寫，結尾固定加語言規則：「Always reply in the same language the user used in their last message (for example Traditional Chinese), including all headings and findings.」
- 每個 prompt 開頭必含可攜規則：「Before acting, detect the project's stack, read AGENTS.md and project instructions, and follow existing conventions.」
- 安裝器：UI 文字用英文；絕不讀寫目的地 `agents/devteam/` 以外的既有檔案；覆蓋既有檔一律逐檔詢問；內容相同自動略過。
- `git push` 在所有可執行 shell 的角色上一律 `effect: ask`。
- 兩支腳本行為一致：旗標 `--global`、`--project [path]`、`--roles id[,id...]`、`--set-default-agent`、`--uninstall [--roles id[,id...]]`、`--help`。

## Review Focus

1. **Permission 規則順序**（last match wins）：tester 的 edit 全域 deny 必須在 5 條測試路徑 allow 之前，否則 tester 反而完全不能改測試檔 → Task 4 以 grep 行號順序驗證。
2. **部分安裝與補裝**：只裝 lead 要警告缺隊友；重跑安裝器追加角色時，內容相同的既有檔必須自動略過而不是反覆詢問 → Task 6 功能測試。
3. **opencode.jsonc 誤改**：使用者設定若是 `.jsonc`（含註解），程式化編輯會破壞格式，必須走「印出片段」路徑且不寫入 → Task 6 以 jsonc fixture 驗證。
4. **首次安裝時設定檔不存在**：需建立含 `$schema` 的最小合法 `opencode.json`，而非留下一個空/壞檔 → Task 6 以 HOME sandbox 驗證。
5. **Windows 等價性**：`install.ps1` 與 `install.sh` 的旗標解析（`-Global` 與 `--global` 皆可）、`~/.config/opencode` 路徑、UTF-8 輸出（`[Console]::OutputEncoding`）必須一致；本機無 pwsh 時以 parity checklist 驗證並留待使用者在 Windows 實測 → Task 7。

## File Structure

```text
devteam/
├── docs/superpowers/specs/2026-11-11-devteam-agents-design.md   （已存在）
├── docs/superpowers/plans/2026-11-11-devteam-agents-plan.md     （本計畫）
└── devteam/                        ← 套件本體（可整包搬移）
    ├── lead.md        ├── tester.md      ├── install.sh
    ├── planner.md     ├── reviewer.md    └── install.ps1
    ├── researcher.md  ├── debugger.md
    ├── implementer.md ├── docs-writer.md
    └── security.md    └── release.md
```

每個 agent 檔負責一件事：frontmatter 定義身分與權限，body 定義行為。安裝器負責把檔案放到目的地與 `default_agent` 設定；安裝器以腳本自身目錄為套件來源（`$(dirname "$0")` / `$PSScriptRoot`）。

## 共用資產（各任務引用，不重複寫）

**Frontmatter 範本**（順序固定：description → mode → color → permissions）：

```yaml
---
description: <見角色表，一字不改>
mode: <all，lead 為 primary>
color: <見角色表>
permissions: <見角色表>
---
```

**角色表**（description / mode / color / permissions 一覽，YAML 即最終內容）：

```yaml
# devteam/lead.md
description: 開發團隊主控：理解需求、拆解任務並派工給 devteam 成員，彙整結果（小修改可自行處理）
mode: primary
color: "#f59e0b"
permissions:
  - action: subagent
    resource: "*"
    effect: deny
  - action: subagent
    resource: "devteam/*"
    effect: allow
  - action: shell
    resource: "git push*"
    effect: ask

# devteam/planner.md
description: 規劃者：探索程式碼後產出實作計畫與任務拆解（唯讀，不改檔）
mode: all
color: "#3b82f6"
permissions:
  - action: edit
    resource: "*"
    effect: deny
  - action: shell
    resource: "*"
    effect: deny
  - action: subagent
    resource: "*"
    effect: deny

# devteam/researcher.md
description: 研究者：調查程式碼、查套件與 API 文件、web 搜尋，附出處（唯讀）
mode: all
color: "#06b6d4"
permissions:
  - action: edit
    resource: "*"
    effect: deny
  - action: shell
    resource: "*"
    effect: deny
  - action: subagent
    resource: "*"
    effect: deny

# devteam/implementer.md
description: 實作者：依計畫寫碼，遵循專案技術棧與慣例
mode: all
color: "#22c55e"
permissions:
  - action: shell
    resource: "git push*"
    effect: ask
  - action: subagent
    resource: "*"
    effect: deny

# devteam/tester.md
description: 測試者：撰寫與執行測試、重現 bug、補覆蓋率（僅動測試路徑）
mode: all
color: "#eab308"
permissions:
  - action: edit
    resource: "*"
    effect: deny
  - action: edit
    resource: "**/tests/**"
    effect: allow
  - action: edit
    resource: "**/test/**"
    effect: allow
  - action: edit
    resource: "**/spec/**"
    effect: allow
  - action: edit
    resource: "**/__tests__/**"
    effect: allow
  - action: edit
    resource: "**/*test*"
    effect: allow
  - action: shell
    resource: "git push*"
    effect: ask
  - action: subagent
    resource: "*"
    effect: deny

# devteam/reviewer.md
description: 審查者：code review，依嚴重度排序 findings 並附檔案行號（唯讀）
mode: all
color: "#a855f7"
permissions:
  - action: edit
    resource: "*"
    effect: deny
  - action: shell
    resource: "*"
    effect: deny
  - action: subagent
    resource: "*"
    effect: deny

# devteam/debugger.md
description: 除錯者：重現問題、二分定位、根因分析並提出修法
mode: all
color: "#ef4444"
permissions:
  - action: shell
    resource: "git push*"
    effect: ask
  - action: subagent
    resource: "*"
    effect: deny

# devteam/docs-writer.md
description: 文件者：維護 README、ADR、changelog 與說明文件（僅動 Markdown／docs）
mode: all
color: "#64748b"
permissions:
  - action: edit
    resource: "*"
    effect: deny
  - action: edit
    resource: "**/*.md"
    effect: allow
  - action: edit
    resource: "**/*.mdx"
    effect: allow
  - action: edit
    resource: "**/*.txt"
    effect: allow
  - action: edit
    resource: "**/docs/**"
    effect: allow
  - action: edit
    resource: "**/README*"
    effect: allow
  - action: edit
    resource: "**/CHANGELOG*"
    effect: allow
  - action: shell
    resource: "*"
    effect: deny
  - action: subagent
    resource: "*"
    effect: deny

# devteam/release.md
description: 發佈者：建置、版本號、changelog 與發佈流程（危險指令會先確認）
mode: all
color: "#f97316"
permissions:
  - action: shell
    resource: "*"
    effect: ask
  - action: shell
    resource: "git status"
    effect: allow
  - action: shell
    resource: "git log*"
    effect: allow
  - action: shell
    resource: "git diff*"
    effect: allow
  - action: subagent
    resource: "*"
    effect: deny

# devteam/security.md
description: 安全審計：掃描漏洞、secret 外洩與依賴風險（唯讀）
mode: all
color: "#14b8a6"
permissions:
  - action: edit
    resource: "*"
    effect: deny
  - action: shell
    resource: "*"
    effect: deny
  - action: subagent
    resource: "*"
    effect: deny
```

**Body 共用骨架**（每個 agent 的英文 prompt 依序包含，僅第 3 點各角色不同）：

1. 一句角色使命（who you are + what you own）。
2. 可攜規則（Global Constraints 第 5 條原文）。
3. 角色工作流程（下方各角色 outline）。
4. 輸出格式期望（見各角色 outline 最後一條）。
5. 語言規則（Global Constraints 第 4 條原文）。

**各角色 body 第 3、4 點 outline**（implementer 據此撰寫英文 prompt）：

- **lead**：(a) 對話釐清、小修、彙整自己做；重大或隔離的工作派 subagent（乾淨 context）。(b) 預設流程 planner → implementer → tester → reviewer，小任務可裁剪；bug 派 debugger、文件派 docs-writer、發佈派 release 且發佈動作須先向使用者確認。(c) 以 description 挑人；只能啟動 `devteam/*` 成員。(d) 韌性：目標角色未安裝時自行完成該工作並告知使用者，不中斷任務。(e) 回報格式：派了誰、收回什麼、下一步是什麼。
- **planner**：先探索 codebase（結構、慣例、相關程式碼），可查 web 補充設計脈絡；產出編號任務清單，每項含範圍、將改動的檔案、風險、驗收標準。計畫寫入 `docs/plans/` 計畫檔（僅允許編輯該路徑），以檔案路徑交棒給下游角色。
- **researcher**：程式碼問題以 file:line 引用回答；外部問題用 webfetch/websearch 查官方文件；明確區分「事實」與「推論」。
- **implementer**：以滿足驗收標準的最小改動實作；遵循既有風格；改完執行相關的 build/test 檢查；回報改動檔案清單與驗證方式。
- **tester**：只在測試路徑寫測試；重現 bug 時先寫出會失敗的測試再交給修復流程；執行測試並回報結果摘要；不改 production code（需要時回報 lead）。
- **reviewer**：審查 diff 或指定範圍；findings 依 Critical/High/Medium/Low 排序，每條附 file:line；涵蓋正確性、回歸、安全、風格；唯讀——只觀察，不提出修改動作以外的變更。
- **debugger**：先重現；二分或最小化定位；以證據說明根因因果鏈；提出最小修法並可實作（含重現測試）。
- **docs-writer**：只動 Markdown／docs 路徑；遵循該專案既有文件風格；程式內 docstring 的修改不在職掌內，需回報 lead 轉派。
- **release**：逐條解釋即將執行的指令（多數 shell 指令會觸發確認）；未經使用者明確同意不得 push/publish；回報產物清單。
- **security**：掃描漏洞、外洩 secret、依賴風險；findings 依嚴重度排序附 file:line 與修補建議；可用 websearch 查 CVE／官方公告。

**安裝器 CLI 合約**（Task 6/7 共用，Task 8 依賴）：

```text
install.sh [--global | --project [path]] [--roles id[,id...]] [--set-default-agent]
           [--uninstall [--roles id[,id...]]] [--help]
```

- 角色選單與 `--roles` 驗證的來源：glob 套件目錄下 `*.md`；選單標籤取每檔 frontmatter 中第一行 `^description: `（後接原字串）。
- 目的地：全域 `~/.config/opencode/agents/devteam/`；專案 `<path>/.opencode/agents/devteam/`（`--project` 無值 = 目前目錄）。
- 設定檔位置：全域 `~/.config/opencode/opencode.json`；專案 `<path>/opencode.json`（專案根目錄）。
- 複製規則：目的地無檔 → 複製；內容相同 → 印出 `already installed, skipped`；內容不同 → 逐檔問 `overwrite? [y/N]`。
- `default_agent`：僅當 lead 已存在（本次選取或目的地已有）且目標設定檔尚未含 `default_agent` 時——互動模式問 y/N，非互動模式只在給了 `--set-default-agent` 時設定。
- 設定檔處理：優先編輯已存在的 `opencode.json`；存在 `opencode.jsonc` → 不寫入，印出手動片段；兩者皆無 → 建立含 `"$schema": "https://opencode.ai/config.json"` 與 `default_agent` 的最小 `opencode.json`。bash 的 JSON 編輯依序嘗試 `jq` → `python3` → 印出片段。
- 只裝 lead 而未選任何其他角色時，印出 `warning: lead installed without team members` 後繼續。
- `--uninstall`：刪除目的地 `devteam/` 下對應檔（無 `--roles` = 整組），目錄清空後一併移除。

---

### Task 1: 套件骨架 + lead

**Files:**
- Create: `devteam/lead.md`
- Test: 下方 grep 驗證指令

**Interfaces:**
- Consumes: 無（首個任務）
- Produces: `devteam/` 目錄與 `devteam/lead.md`（Task 6 的選單來源之一）

- [x] **Step 1: git init 與基準提交**

```bash
cd /Users/turnps/Desktop/AI/devteam && git init
git add docs && git commit -m "docs: devteam design spec"
```

- [x] **Step 2: 撰寫 `devteam/lead.md`**

Frontmatter 用共用資產的 lead 區塊原文；body 依 lead 的 outline 撰寫英文 prompt（含共用骨架 5 點）。

- [x] **Step 3: 驗證 frontmatter**

```bash
grep -n "mode:" devteam/lead.md                 # 期望：mode: primary
grep -n "effect:" devteam/lead.md               # 期望：恰 3 行；subagent deny 行號 < devteam/* allow 行號
grep -c "^model:" devteam/lead.md               # 期望：0
grep -n "^description:" devteam/lead.md         # 期望：恰 1 行
```

- [x] **Step 4: Commit**

```bash
git add devteam/lead.md && git commit -m "feat(devteam): lead orchestrator agent"
```

### Task 2: 唯讀偵察組 — planner、researcher

**Files:**
- Create: `devteam/planner.md`、`devteam/researcher.md`

**Interfaces:**
- Consumes: 共用資產（frontmatter 範本、角色表、body 骨架）
- Produces: 兩個唯讀 agent 檔

- [x] **Step 1: 撰寫兩檔**（frontmatter 原文照抄角色表；body 依各自 outline）

- [x] **Step 2: 驗證唯讀權限**

```bash
for f in devteam/planner.md devteam/researcher.md; do
  grep -c "effect: deny" "$f"    # 期望：3（edit/shell/subagent）
  grep -c "effect: allow" "$f"   # 期望：0
  grep -n "action: edit" "$f"    # 期望：恰 1 行，且 effect: deny
done
```

- [x] **Step 3: Commit**

```bash
git add devteam/planner.md devteam/researcher.md
git commit -m "feat(devteam): read-only planner and researcher agents"
```

### Task 3: 實作組 — implementer、debugger

**Files:**
- Create: `devteam/implementer.md`、`devteam/debugger.md`

**Interfaces:**
- Consumes: 共用資產
- Produces: 兩個可編輯程式的 agent 檔

- [x] **Step 1: 撰寫兩檔**（frontmatter 照抄角色表；body 依各自 outline）

- [x] **Step 2: 驗證權限形狀**

```bash
for f in devteam/implementer.md devteam/debugger.md; do
  grep -n "effect: ask" "$f"      # 期望：恰 1 行，resource 為 git push*
  grep -n "action: subagent" "$f" # 期望：恰 1 行，effect: deny
  grep -c "action: edit" "$f"     # 期望：0（edit 預設開放，不寫規則）
done
```

- [x] **Step 3: Commit**

```bash
git add devteam/implementer.md devteam/debugger.md
git commit -m "feat(devteam): implementer and debugger agents"
```

### Task 4: 品質組 — tester、reviewer

**Files:**
- Create: `devteam/tester.md`、`devteam/reviewer.md`

**Interfaces:**
- Consumes: 共用資產
- Produces: tester（限測試路徑編輯）與 reviewer（唯讀）

- [x] **Step 1: 撰寫兩檔**（frontmatter 照抄角色表——tester 的 deny edit 必須在 5 條 allow 之前；body 依各自 outline）

- [x] **Step 2: 驗證規則順序與形狀**

```bash
grep -n "action: edit" devteam/tester.md   # 期望：6 行；第 1 行 effect: deny（行號最小），其餘 5 行 effect: allow
grep -n "effect: ask" devteam/tester.md    # 期望：恰 1 行（git push*）
grep -c "effect: deny" devteam/tester.md   # 期望：2（edit、subagent）
grep -c "effect: deny" devteam/reviewer.md # 期望：3
grep -c "effect: allow" devteam/reviewer.md # 期望：0
```

- [x] **Step 3: Commit**

```bash
git add devteam/tester.md devteam/reviewer.md
git commit -m "feat(devteam): tester and reviewer agents"
```

### Task 5: 支援組 — docs-writer、release、security

**Files:**
- Create: `devteam/docs-writer.md`、`devteam/release.md`、`devteam/security.md`

**Interfaces:**
- Consumes: 共用資產
- Produces: 三個支援角色（至此 10 個 agent 檔齊備）

- [x] **Step 1: 撰寫三檔**（frontmatter 照抄角色表；body 依各自 outline）

- [x] **Step 2: 驗證形狀**

```bash
grep -n "action: edit" devteam/docs-writer.md   # 期望：7 行；第 1 行 deny，其餘 6 行 allow（md/mdx/txt/docs/README/CHANGELOG）
grep -c "effect: deny" devteam/docs-writer.md   # 期望：3（edit、shell、subagent）
grep -n "effect: ask" devteam/release.md        # 期望：恰 1 行，resource 為 *
grep -n "effect: allow" devteam/release.md      # 期望：3 行（git status、git log*、git diff*）
grep -c "effect: deny" devteam/security.md      # 期望：3
ls devteam/*.md | wc -l                          # 期望：10
```

- [x] **Step 3: Commit**

```bash
git add devteam/docs-writer.md devteam/release.md devteam/security.md
git commit -m "feat(devteam): docs-writer, release, security agents"
```

### Task 6: 安裝器 install.sh

**Files:**
- Create: `devteam/install.sh`（`chmod +x`）
- Test: 下方功能測試指令

**Interfaces:**
- Consumes: `devteam/*.md`（Tasks 1–5；選單標籤讀 frontmatter 第一行 `^description: `）
- Produces: CLI 合約（見共用資產）供 Task 8 使用

- [x] **Step 1: 撰寫 `devteam/install.sh`**

以函式組織：`usage`、`parse_args`、`list_roles`（glob `*.md` + 讀 description）、`parse_selection`（互動輸入如 `1,3,5` 或 Enter=全部；`--roles` 用角色 ID 並驗證，未知 ID 報錯並列出合法值）、`copy_role`（複製/略過/逐檔覆蓋詢問）、`configure_default_agent`（jq → python3 → 印片段；`.jsonc` 只印不寫；無設定檔則建立含 `$schema` 的最小 `opencode.json`）、`uninstall`、`main`。`set -euo pipefail`；UI 文字英文；lead-only 時印 warning 後繼續；`chmod +x devteam/install.sh`。

- [x] **Step 2: 語法檢查**

```bash
bash -n devteam/install.sh && echo OK
```

- [x] **Step 3: 功能測試——專案安裝／補裝略過／覆蓋詢問／解除**

```bash
TMP=$(mktemp -d)
bash devteam/install.sh --project "$TMP" --roles planner
test -f "$TMP/.opencode/agents/devteam/planner.md" && echo PASS1
bash devteam/install.sh --project "$TMP" --roles planner | grep -q "already installed" && echo PASS2
printf '\n<!-- changed -->\n' >> devteam/planner.md
echo n | bash devteam/install.sh --project "$TMP" --roles planner >/dev/null
grep -q "changed" "$TMP/.opencode/agents/devteam/planner.md" && echo FAIL3a || echo PASS3a
echo y | bash devteam/install.sh --project "$TMP" --roles planner >/dev/null
grep -q "changed" "$TMP/.opencode/agents/devteam/planner.md" && echo PASS3b || echo FAIL3b
git checkout -- devteam/planner.md
bash devteam/install.sh --project "$TMP" --roles reviewer
bash devteam/install.sh --project "$TMP" --uninstall --roles planner
test -f "$TMP/.opencode/agents/devteam/reviewer.md" && test ! -e "$TMP/.opencode/agents/devteam/planner.md" && echo PASS4b
bash devteam/install.sh --project "$TMP" --uninstall
test ! -e "$TMP/.opencode/agents/devteam" && echo PASS4
```

- [x] **Step 4: 功能測試——HOME sandbox 的全域安裝與 default_agent**

```bash
TH=$(mktemp -d)
HOME="$TH" bash devteam/install.sh --global --roles lead --set-default-agent
test -f "$TH/.config/opencode/agents/devteam/lead.md" && echo PASS5
grep -q '"default_agent": "devteam/lead"' "$TH/.config/opencode/opencode.json" && echo PASS6
TH2=$(mktemp -d); mkdir -p "$TH2/.config/opencode"
printf '{\n  // comment\n  "model": "x/y"\n}\n' > "$TH2/.config/opencode/opencode.jsonc"
HOME="$TH2" bash devteam/install.sh --global --roles lead --set-default-agent >/dev/null
grep -q "default_agent" "$TH2/.config/opencode/opencode.jsonc" && echo FAIL7 || echo PASS7
```

- [x] **Step 5: 功能測試——lead-only 警告**

```bash
bash devteam/install.sh --project "$(mktemp -d)" --roles lead | grep -q "warning" && echo PASS8
```

- [x] **Step 6: Commit**

```bash
git add devteam/install.sh && git commit -m "feat(devteam): cross-platform installer (bash)"
```

### Task 7: 安裝器 install.ps1

**Files:**
- Create: `devteam/install.ps1`

**Interfaces:**
- Consumes: 同 Task 6
- Produces: Windows 等價安裝器（同一 CLI 合約）

- [x] **Step 1: 撰寫 `devteam/install.ps1`**

與 install.sh 同流程同訊息；旗標解析自行掃 `$args`（`-Global` 與 `--global` 皆可：去除開頭連字號後比對）；路徑用 `$PSScriptRoot`（套件來源）與 `~/.config/opencode/agents/devteam/`（全域）；開頭設 `[Console]::OutputEncoding = [System.Text.Encoding]::UTF8`；讀檔用 `Get-Content -Encoding UTF8`；JSON 用 `ConvertFrom-Json`/`ConvertTo-Json -Depth 100`；`.jsonc` 只印片段不寫入。

- [x] **Step 2: parity 檢查**

```bash
grep -c "PSScriptRoot" devteam/install.ps1          # 期望：≥1
grep -n "OutputEncoding" devteam/install.ps1        # 期望：≥1 行
grep -n '"\$schema"' devteam/install.ps1            # 期望：≥1 行（建立最小設定檔用）
```

- [x] **Step 3: pwsh 可用時執行與 Task 6 等價的功能測試**

```bash
if command -v pwsh >/dev/null; then
  TMP=$(mktemp -d)
  pwsh -NoProfile -File devteam/install.ps1 --project "$TMP" --roles planner
  test -f "$TMP/.opencode/agents/devteam/planner.md" && echo PASS-PS1
  pwsh -NoProfile -File devteam/install.ps1 --project "$TMP" --uninstall
  test ! -e "$TMP/.opencode/agents/devteam" && echo PASS-PS2
else
  echo "pwsh not available — Windows 驗證留待使用者在 Windows 執行"
fi
```

- [x] **Step 4: Commit**

```bash
git add devteam/install.ps1 && git commit -m "feat(devteam): installer for Windows (PowerShell)"
```

### Task 8: 整合驗證與實際安裝

**Files:**
- Test: 下方結構檢查與端到端安裝

**Interfaces:**
- Consumes: Tasks 1–7 全部產物與 CLI 合約

- [x] **Step 1: 全套件結構檢查**

```bash
for f in devteam/*.md; do
  grep -q "^description:" "$f" && grep -q "^mode:" "$f" && grep -q "^color:" "$f" && grep -q "^permissions:" "$f" || echo "MISSING FIELD: $f"
  grep -qE "^(model|temperature|top_p|prompt|permission|tools|disable|maxSteps):" "$f" && echo "BAD FIELD: $f"
done; echo SWEEP-DONE
```

期望：無 `MISSING FIELD`、無 `BAD FIELD`。

- [x] **Step 2: 端到端全量安裝／解除**

```bash
TMP=$(mktemp -d)
bash devteam/install.sh --project "$TMP"
ls "$TMP/.opencode/agents/devteam/" | wc -l        # 期望：10
bash devteam/install.sh --project "$TMP" --uninstall
test ! -e "$TMP/.opencode/agents/devteam" && echo E2E-PASS
```

- [x] **Step 3: 實際安裝（詢問使用者層級）**

在 session 中問使用者要裝全域還是本專案；互動執行 `bash devteam/install.sh`（不帶旗標），依其選擇完成；`default_agent` 由安裝器互動詢問。

- [x] **Step 4: 使用者在 TUI 驗收**

請使用者開 `opencode` 執行 `/agents`：應見 10 個 `devteam/*` agent；既有 agent 與內建不受影響；新 session 預設為 `devteam/lead`（若有設定）。

- [x] **Step 5: Commit（如有修正）**

```bash
git add -A && git commit -m "fix(devteam): integration fixes from end-to-end run"
```
