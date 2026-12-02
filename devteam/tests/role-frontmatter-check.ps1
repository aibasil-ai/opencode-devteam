# 角色 frontmatter 靜態檢查（純文字解析，不啟動 OpenCode、無外部依賴，pwsh 7 與 Windows PowerShell 5.1 皆可執行）。
# 檢查項：
#   1. devteam/*.md 與 .opencode/agents/devteam/*.md 逐檔一致（不一致列出檔名）。
#   2. tester：edit 的廣域 deny 在所有 edit allow 之前（行號比較）；不再有 **/*test*；
#      有根層 tests/** 與 **/*.test.* 類的 edit allow 模式。
#   3. docs-writer：.opencode/agents/devteam/** 與 devteam/** 的 edit deny 在所有 edit allow 之後；有根層 README* 的 edit allow。
#   4. 每個角色檔有 description／mode／permissions 頂層鍵，且無停用頂層鍵
#      （temperature、top_p、prompt、permission、tools、disable、maxSteps 為 V2 legacy 欄位；
#       model 在 V2 是合法欄位，本專案自主禁用，一併擋下）。
#      停用判定只看 frontmatter 內第 0 欄的「鍵:」；正文出現這些字不算。
# 規則／形狀檢查以來源目錄（devteam/）為準；副本一致性由檢查項 1 把關。
[CmdletBinding()]
param(
    # 來源套件目錄，預設 <repo 根>/devteam
    [string]$SourceDir,
    # 安裝副本目錄，預設 <repo 根>/.opencode/agents/devteam
    [string]$InstalledDir
)

$ErrorActionPreference = 'Stop'

# ---- 路徑解析：預設相對 repo 根（腳本固定位於 devteam/tests/）----

$repoRoot = $PSScriptRoot
while ($repoRoot) {
    if (Test-Path -LiteralPath (Join-Path $repoRoot '.git')) { break }
    $parent = Split-Path -Parent $repoRoot
    if ($parent -eq $repoRoot) { $repoRoot = $null; break }
    $repoRoot = $parent
}
if (-not $repoRoot) {
    # 找不到 .git 時，退回「腳本上兩層」的固定版面假設。
    $repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}

function Resolve-Directory([string]$Value, [string]$Default) {
    if (-not $Value) { $Value = $Default }
    if (-not [IO.Path]::IsPathRooted($Value)) { $Value = Join-Path $PWD.ProviderPath $Value }
    [IO.Path]::GetFullPath($Value)
}

$SourceDir = Resolve-Directory $SourceDir (Join-Path $repoRoot 'devteam')
$InstalledDir = Resolve-Directory $InstalledDir (Join-Path $repoRoot '.opencode/agents/devteam')

$requiredFields = @('description', 'mode', 'permissions')
# 停用欄位：temperature／top_p／prompt／permission／tools／disable／maxSteps 為 V2 legacy 欄位；
# model 在 V2 是合法欄位，本專案自主禁用，與 legacy 欄位一併擋下。
$disabledFields = @('model', 'temperature', 'top_p', 'prompt', 'permission', 'tools', 'disable', 'maxSteps')
$topKeyPattern = '^([A-Za-z][A-Za-z0-9_-]*)\s*:(\s|$)'

# ---- 解析輔助 ----

function Remove-QuotePair([string]$Value) {
    $v = $Value.Trim()
    if ($v.Length -ge 2 -and (
            ($v.StartsWith('"') -and $v.EndsWith('"')) -or
            ($v.StartsWith("'") -and $v.EndsWith("'")))) {
        $v.Substring(1, $v.Length - 2)
    } else {
        $v
    }
}

function ConvertTo-UnixNewlines([string]$Text) {
    ($Text -replace "`r`n", "`n") -replace "`r", "`n"
}

# 解析角色檔：回傳頂層鍵（鍵 -> 首次出現的檔案行號）與 permissions 規則清單。
function Read-RoleFrontmatter([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "找不到檔案：$Path" }
    $lines = [IO.File]::ReadAllLines($Path)
    if ($lines.Count -lt 2 -or $lines[0].Trim() -ne '---') {
        throw '第 1 行不是 frontmatter 開頭「---」'
    }
    $close = -1
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq '---') { $close = $i; break }
    }
    if ($close -lt 1) { throw '找不到 frontmatter 結尾「---」' }
    $content = @()
    if ($close -gt 1) { $content = @($lines[1..($close - 1)]) }

    $topKeys = @{}
    $perms = New-Object System.Collections.ArrayList
    $current = $null
    $inPerms = $false
    for ($i = 0; $i -lt $content.Count; $i++) {
        $line = $content[$i]
        $lineNumber = $i + 2   # $content[0] 對應檔案第 2 行
        if ($line -match $topKeyPattern) {
            $key = $Matches[1]
            if (-not $topKeys.ContainsKey($key)) { $topKeys[$key] = $lineNumber }
            $inPerms = ($key -eq 'permissions')
            $current = $null
            continue
        }
        if (-not $inPerms) { continue }
        if ($line -match '^\s*-\s*action\s*:\s*(.+?)\s*$') {
            $current = @{
                Action   = Remove-QuotePair $Matches[1]
                Resource = $null
                Effect   = $null
                Line     = $lineNumber
            }
            [void]$perms.Add($current)
            continue
        }
        if ($null -ne $current) {
            if ($null -eq $current.Resource -and $line -match '^\s*resource\s*:\s*(.+?)\s*$') {
                $current.Resource = Remove-QuotePair $Matches[1]
            } elseif ($null -eq $current.Effect -and $line -match '^\s*effect\s*:\s*(.+?)\s*$') {
                $current.Effect = Remove-QuotePair $Matches[1]
            }
        }
    }
    @{
        TopKeys = $topKeys
        Perms   = @($perms)
    }
}

# ---- 檢查引擎（沿用 uninstall-regression.ps1 的 PASS/FAIL 風格）----

$script:passed = 0
$script:failed = 0

# 注意：參數刻意命名為 $CheckName，避免與檢查內容引用的迴圈變數（如 $name、$resource）
# 在 PowerShell 大小寫不敏感的動態範圍下互相遮蔽。
function Invoke-Check([string]$CheckName, [scriptblock]$Test) {
    try {
        & $Test
        $script:passed++
        Write-Host "PASS  $CheckName"
    } catch {
        $script:failed++
        Write-Host "FAIL  ${CheckName}: $($_.Exception.Message.Trim())"
    }
}

Write-Host 'devteam 角色 frontmatter 檢查（純靜態文字，不啟動 OpenCode）'
Write-Host "來源：$SourceDir"
Write-Host "副本：$InstalledDir"
Write-Host ''

# ---- 目錄存在 ----

Invoke-Check '來源目錄存在' {
    if (-not (Test-Path -LiteralPath $SourceDir -PathType Container)) { throw "找不到來源目錄：$SourceDir" }
}
Invoke-Check '安裝目錄存在' {
    if (-not (Test-Path -LiteralPath $InstalledDir -PathType Container)) { throw "找不到安裝目錄：$InstalledDir" }
}

# ---- 檔案清單 ----

$sourceFiles = @()
$installedFiles = @()
if (Test-Path -LiteralPath $SourceDir -PathType Container) {
    $sourceFiles = @(Get-ChildItem -LiteralPath $SourceDir -Filter '*.md' -File |
        Where-Object { $_.Name -like '*.md' } | ForEach-Object { $_.Name })
}
if (Test-Path -LiteralPath $InstalledDir -PathType Container) {
    $installedFiles = @(Get-ChildItem -LiteralPath $InstalledDir -Filter '*.md' -File |
        Where-Object { $_.Name -like '*.md' } | ForEach-Object { $_.Name })
}
$sourceSet = @{}
foreach ($n in $sourceFiles) { $sourceSet[$n] = $true }

# ---- 檢查項 1：來源與安裝副本逐檔一致 ----

foreach ($name in ($sourceFiles | Sort-Object)) {
    Invoke-Check "副本一致 $name" {
        $sourcePath = Join-Path $SourceDir $name
        $installedPath = Join-Path $InstalledDir $name
        if (-not (Test-Path -LiteralPath $installedPath -PathType Leaf)) { throw '安裝副本缺少此檔' }
        $sourceBytes = [IO.File]::ReadAllBytes($sourcePath)
        $installedBytes = [IO.File]::ReadAllBytes($installedPath)
        if ($sourceBytes.Length -eq $installedBytes.Length) {
            $identical = $true
            for ($i = 0; $i -lt $sourceBytes.Length; $i++) {
                if ($sourceBytes[$i] -ne $installedBytes[$i]) { $identical = $false; break }
            }
            if ($identical) { return }
        }
        $sourceText = ConvertTo-UnixNewlines ([IO.File]::ReadAllText($sourcePath))
        $installedText = ConvertTo-UnixNewlines ([IO.File]::ReadAllText($installedPath))
        if ($sourceText -ceq $installedText) { throw '內容相同，僅行尾（CRLF/LF）不同' }
        $sourceLines = @($sourceText -split "`n")
        $installedLines = @($installedText -split "`n")
        $firstDiff = -1
        for ($i = 0; $i -lt [Math]::Max($sourceLines.Count, $installedLines.Count); $i++) {
            $a = if ($i -lt $sourceLines.Count) { $sourceLines[$i] } else { $null }
            $b = if ($i -lt $installedLines.Count) { $installedLines[$i] } else { $null }
            if ($a -cne $b) { $firstDiff = $i + 1; break }
        }
        throw "內容不同（第 $firstDiff 行起不同；來源 $($sourceLines.Count) 行 / 副本 $($installedLines.Count) 行）"
    }
}

Invoke-Check '安裝目錄無多餘 .md' {
    $extras = @($installedFiles | Where-Object { -not $sourceSet.ContainsKey($_) } | Sort-Object -Unique)
    if ($extras.Count -gt 0) { throw ('安裝目錄多出：' + ($extras -join '、')) }
}

# ---- 檢查項 4：基本形狀（description／mode／permissions，無停用頂層鍵）----

foreach ($name in ($sourceFiles | Sort-Object)) {
    Invoke-Check "基本形狀 $name" {
        $info = Read-RoleFrontmatter (Join-Path $SourceDir $name)
        $haveKeys = @($info.TopKeys.Keys)
        $missing = @($requiredFields | Where-Object { $haveKeys -notcontains $_ })
        if ($missing.Count -gt 0) { throw ('缺少欄位：' + ($missing -join '、')) }
        $disabled = @($disabledFields | Where-Object { $haveKeys -contains $_ })
        if ($disabled.Count -gt 0) {
            $detail = $disabled | ForEach-Object { "$_（第 $($info.TopKeys[$_]) 行）" }
            throw ('使用停用欄位（temperature/top_p/prompt/permission/tools/disable/maxSteps 為 V2 legacy；model 為本專案自主禁用）：' + ($detail -join '、'))
        }
    }
}

# ---- 檢查項 2：tester 規則順序 ----

Invoke-Check 'tester：edit 廣域 deny 在所有 edit allow 之前' {
    $info = Read-RoleFrontmatter (Join-Path $SourceDir 'tester.md')
    $edits = @($info.Perms | Where-Object { $_.Action -eq 'edit' })
    $allows = @($edits | Where-Object { $_.Effect -eq 'allow' })
    $wideDeny = @($edits | Where-Object { $_.Effect -eq 'deny' -and $_.Resource -eq '*' })
    if ($wideDeny.Count -eq 0) { throw '找不到 edit 廣域 deny（resource「*」、effect deny）' }
    $denyLine = $wideDeny[0].Line
    foreach ($a in $allows) {
        if ($a.Line -lt $denyLine) {
            throw "edit allow「$($a.Resource)」（第 $($a.Line) 行）在廣域 deny（第 $denyLine 行）之前"
        }
    }
    if ($allows.Count -eq 0) { throw '沒有任何 edit allow 規則' }
}

Invoke-Check 'tester：無 **/*test* 規則' {
    $info = Read-RoleFrontmatter (Join-Path $SourceDir 'tester.md')
    $bad = @($info.Perms | Where-Object { $_.Resource -eq '**/*test*' })
    if ($bad.Count -gt 0) {
        $detail = $bad | ForEach-Object { "action=$($_.Action) effect=$($_.Effect)（第 $($_.Line) 行）" }
        throw ('仍有 **/*test* 規則：' + ($detail -join '、'))
    }
}

Invoke-Check 'tester：有根層 tests/** 的 edit allow' {
    $info = Read-RoleFrontmatter (Join-Path $SourceDir 'tester.md')
    $hit = @($info.Perms | Where-Object { $_.Action -eq 'edit' -and $_.Effect -eq 'allow' -and $_.Resource -eq 'tests/**' })
    if ($hit.Count -eq 0) {
        $near = @($info.Perms | Where-Object { $_.Resource -eq 'tests/**' })
        if ($near.Count -gt 0) {
            throw "存在 tests/** 規則但不是 edit allow（action=$($near[0].Action) effect=$($near[0].Effect)）"
        }
        throw '找不到根層 tests/** 的 edit allow（僅 **/tests/** 不算根層）'
    }
}

Invoke-Check 'tester：有 **/*.test.* 類的 edit allow' {
    $info = Read-RoleFrontmatter (Join-Path $SourceDir 'tester.md')
    # 「類模式」：以 **/*. 開頭且內含 .test. 或 .spec. 段（如 **/*.test.*、**/*.test.ts、**/*.spec.tsx）。
    $hit = @($info.Perms | Where-Object {
            $_.Action -eq 'edit' -and $_.Effect -eq 'allow' -and
            $_.Resource -like '**/*.*' -and $_.Resource -match '\.(test|spec)\.'
        })
    if ($hit.Count -eq 0) {
        throw '找不到 **/*.test.* 類的 edit allow 模式（如 **/*.test.*、**/*.test.ts）'
    }
}

# ---- 檢查項 3：docs-writer 規則順序 ----

foreach ($resource in @('.opencode/agents/devteam/**', 'devteam/**')) {
    Invoke-Check "docs-writer：$resource deny 在所有 edit allow 之後" {
        $info = Read-RoleFrontmatter (Join-Path $SourceDir 'docs-writer.md')
        $edits = @($info.Perms | Where-Object { $_.Action -eq 'edit' })
        $allows = @($edits | Where-Object { $_.Effect -eq 'allow' })
        $deny = @($edits | Where-Object { $_.Effect -eq 'deny' -and $_.Resource -eq $resource })
        if ($deny.Count -eq 0) { throw "找不到 edit deny（resource $resource）" }
        $denyLine = $deny[0].Line
        foreach ($a in $allows) {
            if ($a.Line -gt $denyLine) {
                throw "edit allow「$($a.Resource)」（第 $($a.Line) 行）在 $resource deny（第 $denyLine 行）之後"
            }
        }
    }
}

Invoke-Check 'docs-writer：有根層 README* 的 edit allow' {
    $info = Read-RoleFrontmatter (Join-Path $SourceDir 'docs-writer.md')
    $hit = @($info.Perms | Where-Object { $_.Action -eq 'edit' -and $_.Effect -eq 'allow' -and $_.Resource -eq 'README*' })
    if ($hit.Count -eq 0) {
        $near = @($info.Perms | Where-Object { $_.Resource -eq 'README*' })
        if ($near.Count -gt 0) {
            throw "存在 README* 規則但不是 edit allow（action=$($near[0].Action) effect=$($near[0].Effect)）"
        }
        throw '找不到根層 README* 的 edit allow（僅 **/README* 不算根層）'
    }
}

# ---- 總結 ----

Write-Host ''
Write-Host "總計：$passed 項通過，$failed 項失敗"
Write-Host "Total: $passed passed, $failed failed"
if ($failed -gt 0) { exit 1 }
exit 0
