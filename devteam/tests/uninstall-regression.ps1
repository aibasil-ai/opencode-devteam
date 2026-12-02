[CmdletBinding()]
param(
    [ValidateSet('All', 'Bash', 'PowerShell7', 'WindowsPowerShell')]
    [string]$Runner = 'All',
    [switch]$PrepareInteractive
)

$ErrorActionPreference = 'Stop'
$onWindows = [IO.Path]::DirectorySeparatorChar -eq '\'
$tempRoot = if ($onWindows) {
    Join-Path $env:LOCALAPPDATA 'Temp/opencode'
} else {
    Join-Path ([IO.Path]::GetTempPath()) 'opencode'
}
$runRoot = Join-Path $tempRoot ('devteam-uninstall-' + [guid]::NewGuid().ToString('N'))
$package = Join-Path $runRoot 'package'
$source = Split-Path -Parent $PSScriptRoot
$unrecordedReason = 'no (?:valid )?(?:installation |install )?(?:record|receipt)|not (?:recorded|tracked|managed)|unrecorded|untracked|missing.{0,35}(?:record|receipt)|無紀錄|沒有.{0,6}紀錄|未記錄'

function Get-ApplicationPath([string]$Name) {
    $command = Get-Command -Name $Name -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($command) { $command.Source }
}

$bash = if ($onWindows) {
    foreach ($programFiles in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $programFiles) { continue }
        $candidate = Join-Path $programFiles 'Git/bin/bash.exe'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { $candidate; break }
    }
} else { Get-ApplicationPath 'bash' }

$runners = @(
    @{ Name = 'Bash'; Path = $bash }
    @{ Name = 'PowerShell7'; Path = (Get-ApplicationPath 'pwsh') }
    @{ Name = 'WindowsPowerShell'; Path = $(if ($onWindows) { Get-ApplicationPath 'powershell.exe' }) }
)
$active = @()
foreach ($engine in $runners) {
    if ($Runner -ne 'All' -and $Runner -ne $engine.Name) { continue }
    if (-not $engine.Path) {
        Write-Host "SKIP $($engine.Name): executable not found"
        continue
    }
    $active += $engine
}
if ($active.Count -eq 0) { throw 'No requested installer runner is available.' }

function ConvertTo-NativeArgument([string]$Value) {
    # .NET Framework (Windows PowerShell 5.1) only provides Arguments.
    '"' + (($Value -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}

function ConvertTo-BashPath([string]$Path) {
    if (-not $onWindows) { return $Path }
    $pathWithSlashes = $Path.Replace('\', '/')
    if ($pathWithSlashes -match '^([a-zA-Z]):(/.*)$') {
        return '/' + $Matches[1].ToLowerInvariant() + $Matches[2]
    }
    return $pathWithSlashes
}

function Invoke-Installer {
    param(
        [hashtable]$Engine,
        [string]$Project,
        [string[]]$Options,
        [string]$InputText = ''
    )
    $start = New-Object System.Diagnostics.ProcessStartInfo
    $start.FileName = $Engine.Path
    $start.WorkingDirectory = $Project
    $start.UseShellExecute = $false
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    if ($Engine.Name -eq 'Bash') {
        $start.EnvironmentVariables.Remove('BASH_ENV')
        $scriptPath = ConvertTo-BashPath (Join-Path $package 'install.sh')
        $cli = @($scriptPath, '--project', (ConvertTo-BashPath $Project)) + $Options
    } else {
        # Rebuild the child edition's module path instead of inheriting the caller's.
        $start.EnvironmentVariables.Remove('PSModulePath')
        # Splat strings to retain explicitly empty role lists across PS versions.
        $scriptPath = Join-Path $package 'install.ps1'
        $quoted = @($scriptPath, '--project', $Project) + $Options |
            ForEach-Object { "'" + $_.Replace("'", "''") + "'" }
        $command = '$ErrorActionPreference = ''Stop''; $ProgressPreference = ''SilentlyContinue''; ' +
            '$scriptPath, $installerArgs = @(' + ($quoted -join ', ') + '); ' +
            'try { & $scriptPath @installerArgs 6>&1 } catch { [Console]::Error.WriteLine($_.ToString()); exit 1 }'
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
        $cli = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded)
    }
    if ($start.PSObject.Properties['ArgumentList']) {
        foreach ($arg in $cli) { $start.ArgumentList.Add($arg) }
    } else {
        $start.Arguments = ($cli | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' '
    }
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $start
    try {
        [void]$process.Start()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        try {
            if ($InputText) { $process.StandardInput.Write($InputText) }
            $process.StandardInput.Close()
        } catch [System.IO.IOException] {
            # A child that exits early may already have closed stdin.
        }
        if (-not $process.WaitForExit(30000)) {
            $process.Kill()
            [void]$process.WaitForExit(5000)
            throw 'Installer timed out with redirected stdin.'
        }
        @{
            Code = $process.ExitCode
            Text = $stdout.GetAwaiter().GetResult() + "`n" + $stderr.GetAwaiter().GetResult()
        }
    } finally {
        $process.Dispose()
    }
}

function New-Project([string]$Name) {
    $project = Join-Path $runRoot $Name
    [void](New-Item -Path (Join-Path $project '.opencode/agents/devteam') -ItemType Directory -Force)
    $project
}

function Target([string]$Project, [string]$Relative) {
    Join-Path (Join-Path $Project '.opencode/agents/devteam') $Relative
}

function Get-Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

function Assert-Absent([string]$Path) {
    if (Test-Path -LiteralPath $Path) { throw "Expected removal: $Path" }
}

function Assert-Intact([string]$Path, [string]$Hash) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Unexpected removal: $Path" }
    if ((Get-Hash $Path) -ne $Hash) { throw "Unexpected content change: $Path" }
}

function Assert-Success([hashtable]$Result) {
    if ($Result.Code -ne 0) { throw "Exit code $($Result.Code): $($Result.Text.Trim())" }
}

function Assert-Message([hashtable]$Result, [string]$Pattern) {
    if ($Result.Text -notmatch $Pattern) {
        throw "Expected output matching /$Pattern/: $($Result.Text.Trim())"
    }
}

function Install-Fixture([hashtable]$Engine, [string]$Project, [string]$Roles) {
    Assert-Success (Invoke-Installer $Engine $Project @('--roles', $Roles))
    foreach ($role in ($Roles -split ',')) {
        Assert-Intact (Target $Project "$role.md") (Get-Hash (Join-Path $package "$role.md"))
    }
}

function Assert-FreshRemoval([hashtable]$Engine, [string]$Project, [bool]$Selective) {
    Install-Fixture $Engine $Project 'debugger,reviewer'
    $options = @('--uninstall')
    if ($Selective) { $options += @('--roles', 'reviewer') }
    Assert-Success (Invoke-Installer $Engine $Project $options)
    Assert-Absent (Target $Project 'reviewer.md')
    if ($Selective) {
        Assert-Intact (Target $Project 'debugger.md') (Get-Hash (Join-Path $package 'debugger.md'))
    } else {
        Assert-Absent (Target $Project 'debugger.md')
    }
}

function Assert-ProtectedRoles([hashtable]$Engine, [string]$Project, [bool]$Selective) {
    Install-Fixture $Engine $Project 'debugger,reviewer'
    if ($Selective) { Install-Fixture $Engine $Project 'release' }
    $protected = @('debugger', 'planner', 'researcher')
    Add-Content -LiteralPath (Target $Project 'debugger.md') -Value '# Locally edited'
    Copy-Item -LiteralPath (Join-Path $package 'planner.md') -Destination (Target $Project 'planner.md')
    Set-Content -LiteralPath (Target $Project 'researcher.md') -Value '# Self-managed role'
    # Re-installing an identical unrecorded file must not claim ownership of it.
    Install-Fixture $Engine $Project 'planner'
    $before = @{}
    foreach ($role in $protected) { $before[$role] = Get-Hash (Target $Project "$role.md") }

    $options = @('--uninstall')
    if ($Selective) { $options += @('--roles', 'debugger,planner,reviewer,researcher') }
    # This really is redirected stdin: affirmative input must not grant consent.
    $result = Invoke-Installer $Engine $Project $options -InputText "y`nY`ny`n"
    Assert-Success $result
    Assert-Absent (Target $Project 'reviewer.md')
    foreach ($role in $protected) {
        Assert-Intact (Target $Project "$role.md") $before[$role]
        Assert-Message $result "\b$role\b"
    }
    if ($Selective) {
        Assert-Intact (Target $Project 'release.md') (Get-Hash (Join-Path $package 'release.md'))
    }
    Assert-Message $result 'modif|chang|edit|hash|differ|修改|變更'
    Assert-Message $result $unrecordedReason
    if ($result.Text -match '\[y/N\]') { throw 'Redirected stdin unexpectedly triggered a confirmation prompt.' }
}

function Assert-SelectedCustomRole([hashtable]$Engine, [string]$Project) {
    # This role ID exists in the target, not in the installer package.
    $role = Target $Project 'local-helper.md'
    Set-Content -LiteralPath $role -Value "# Local helper"
    $before = Get-Hash $role
    $result = Invoke-Installer $Engine $Project @('--uninstall', '--roles', 'local-helper') -InputText "y`n"
    Assert-Success $result
    Assert-Intact $role $before
    Assert-Message $result '\blocal-helper\b'
    Assert-Message $result $unrecordedReason
    if ($result.Text -match '\[y/N\]') { throw 'Redirected stdin unexpectedly triggered a confirmation prompt.' }
}

function Assert-OtherFiles([hashtable]$Engine, [string]$Project, [bool]$Selective) {
    Install-Fixture $Engine $Project 'reviewer'
    # Top-level Markdown is a role candidate even without frontmatter.
    $otherFiles = @('notes.md', 'notes.txt', 'nested/reviewer.md', 'tester.md/keep.txt')
    $hashes = @{}
    foreach ($relative in $otherFiles) {
        $file = Target $Project $relative
        [void](New-Item -Path (Split-Path -Parent $file) -ItemType Directory -Force)
        Set-Content -LiteralPath $file -Value "Keep $relative"
        $hashes[$relative] = Get-Hash $file
    }
    $options = @('--uninstall')
    if ($Selective) { $options += @('--roles', 'reviewer,tester') }
    $result = Invoke-Installer $Engine $Project $options
    Assert-Success $result
    Assert-Absent (Target $Project 'reviewer.md')
    foreach ($relative in $otherFiles) {
        Assert-Intact (Target $Project $relative) $hashes[$relative]
    }
    if (-not $Selective) {
        Assert-Message $result '\bnotes\b'
        Assert-Message $result $unrecordedReason
    }
}

function Assert-InvalidSelection([hashtable]$Engine, [string]$Project, [string]$List) {
    Install-Fixture $Engine $Project 'reviewer,debugger'
    $before = @{}
    foreach ($file in (Get-ChildItem -LiteralPath (Target $Project '.') -Force -File)) {
        $before[$file.Name] = Get-Hash $file.FullName
    }
    $result = Invoke-Installer $Engine $Project @('--uninstall', '--roles', $List)
    foreach ($name in $before.Keys) {
        Assert-Intact (Target $Project $name) $before[$name]
    }
    if ($result.Code -eq 0) { throw 'Invalid role list was not rejected.' }
    Assert-Message $result 'role|select|invalid|empty|unknown|argument|角色|清單|選擇|空白|無效'
}

function Assert-CaseDuplicateSelection([hashtable]$Engine, [string]$Project) {
    Install-Fixture $Engine $Project 'reviewer,debugger'
    $reviewer = Target $Project 'reviewer.md'
    $before = Get-Hash $reviewer
    $result = Invoke-Installer $Engine $Project @('--uninstall', '--roles', 'reviewer,REVIEWER')
    Assert-Intact (Target $Project 'debugger.md') (Get-Hash (Join-Path $package 'debugger.md'))
    if ($result.Code -ne 0) {
        Assert-Intact $reviewer $before
        return
    }
    Assert-Absent $reviewer
    $outcomes = [regex]::Matches($result.Text, '(?im)^\s*reviewer(?:\.md)?\s*:\s*(?:removed|deleted|not installed|not found|已移除|已刪除|未安裝|找不到)')
    if ($outcomes.Count -gt 1) { throw "Repeated outcomes for reviewer: $($result.Text.Trim())" }
}

function Assert-RecordCollision([hashtable]$Engine, [string]$Project) {
    $foreignRecord = Target $Project '.devteam-install-reviewer.sha256'
    Set-Content -LiteralPath $foreignRecord -Value 'Local inventory notes, not written by the installer.'
    $before = Get-Hash $foreignRecord
    # Installing may report a conflict; it must not overwrite the unrelated file.
    $null = Invoke-Installer $Engine $Project @('--roles', 'reviewer')
    Assert-Intact $foreignRecord $before
    Assert-Success (Invoke-Installer $Engine $Project @('--uninstall'))
    Assert-Intact $foreignRecord $before
}

function Set-ReadOnly([string]$Path, [bool]$Enabled) {
    $file = Get-Item -LiteralPath $Path -Force
    $file.IsReadOnly = $Enabled
}

function Assert-ReadOnlyRemoval([hashtable]$Engine, [string]$Project) {
    Install-Fixture $Engine $Project 'reviewer'
    $role = Target $Project 'reviewer.md'
    $control = Target $Project 'read-only-control.txt'
    $before = Get-Hash $role
    Set-Content -LiteralPath $control -Value 'Read-only control'
    try {
        Set-ReadOnly $role $true
        Set-ReadOnly $control $true
        # On Unix, a writable parent may allow unlinking a read-only file.
        $normallyRemovable = $true
        try { [IO.File]::Delete($control) }
        catch [System.UnauthorizedAccessException], [System.IO.IOException] { $normallyRemovable = $false }
        $result = Invoke-Installer $Engine $Project @('--uninstall', '--roles', 'reviewer')
        Assert-Success $result
        if (-not $normallyRemovable -or (Test-Path -LiteralPath $role)) {
            Assert-Intact $role $before
            if (-not (Get-Item -LiteralPath $role).IsReadOnly) { throw 'Read-only attribute was cleared.' }
            Assert-Message $result '\breviewer\b'
            Assert-Message $result 'read.?only|could not.{0,25}remove|cannot.{0,25}remove|not.{0,15}writable|permission|denied|唯讀|不能.{0,10}移除|無法.{0,10}移除|權限'
        }
    } finally {
        foreach ($file in @($role, $control)) {
            if (Test-Path -LiteralPath $file -PathType Leaf) { Set-ReadOnly $file $false }
        }
    }
}

function New-InteractiveFixture([hashtable]$Engine, [string]$Project, [bool]$Selective) {
    Install-Fixture $Engine $Project 'debugger,implementer,reviewer,tester'
    # The response is mapped to the role shown, not the order of the prompts.
    foreach ($role in @('debugger', 'implementer', 'reviewer')) {
        Add-Content -LiteralPath (Target $Project "$role.md") -Value '# Locally edited'
    }
    foreach ($role in @('planner', 'researcher', 'release')) {
        Copy-Item -LiteralPath (Join-Path $package "$role.md") -Destination (Target $Project "$role.md")
    }
    Install-Fixture $Engine $Project 'planner'
    if ($Selective) { Install-Fixture $Engine $Project 'security' }
    $nested = Target $Project 'nested'
    [void](New-Item -Path $nested -ItemType Directory)
    Set-Content -LiteralPath (Join-Path $nested 'tester.md') -Value '# Nested file'
    Set-Content -LiteralPath (Target $Project 'notes.md') -Value 'Notes without frontmatter'
    Set-Content -LiteralPath (Target $Project 'notes.txt') -Value 'Keep'
    $options = '--uninstall'
    if ($Selective) { $options += ' --roles debugger,implementer,planner,reviewer,researcher,release,tester' }
    if ($Engine.Name -eq 'Bash') {
        $scriptPath = (ConvertTo-BashPath (Join-Path $package 'install.sh')).Replace("'", "'\''")
        $projectPath = (ConvertTo-BashPath $Project).Replace("'", "'\''")
        Write-Host "bash '$scriptPath' --project '$projectPath' $options"
    } else {
        $executable = if ($Engine.Name -eq 'PowerShell7') { 'pwsh' } else { 'powershell.exe' }
        $scriptPath = (Join-Path $package 'install.ps1').Replace("'", "''")
        $projectPath = $Project.Replace("'", "''")
        Write-Host "$executable -NoProfile -ExecutionPolicy Bypass -File '$scriptPath' --project '$projectPath' $options"
    }
    $editedPath = (Target $Project 'implementer.md').Replace("'", "''")
    Write-Host "At the implementer prompt only, run in a second PowerShell terminal:"
    Write-Host "  Add-Content -LiteralPath '$editedPath' -Value '# Edited after confirmation prompt'; Get-FileHash -LiteralPath '$editedPath'"
}

$passed = 0
$failed = 0
$keepFixtures = $false
try {
    [void](New-Item -Path $package -ItemType Directory -Force)
    # Use an unchanging package snapshot even when both installers are being edited.
    foreach ($name in @('install.sh', 'install.ps1')) {
        Copy-Item -LiteralPath (Join-Path $source $name) -Destination $package
    }
    Get-ChildItem -LiteralPath $source -Filter '*.md' -File |
        Copy-Item -Destination $package
    if ($PrepareInteractive) {
        Write-Host 'Run each command in a real terminal for its shell (no pipelines):'
        foreach ($engine in $active) {
            foreach ($mode in @('full', 'selected')) {
                New-InteractiveFixture $engine (New-Project "$($engine.Name) $mode") ($mode -eq 'selected')
            }
        }
        Write-Host 'Answer debugger=y, planner=Y, reviewer=n, researcher=Enter, release=yes.'
        Write-Host 'At implementer, wait for [y/N], edit in the second terminal as shown above, then answer y in the first terminal.'
        Write-Host 'Expect implementer to retain the hash from after the edit; the summary must explain that its contents changed or could not be reverified.'
        Write-Host 'Each protected role must have its own [y/N] prompt; tester must not prompt. A scope/role-menu prompt is unexpected.'
        Write-Host 'Expect debugger, planner, tester absent; reviewer, researcher, release unchanged.'
        Write-Host 'For notes.md, expect an unrecorded-role prompt in full mode (press Enter), and no prompt in selected mode; it must stay in both.'
        Write-Host 'In selected mode, security must remain unchanged and must not prompt.'
        Write-Host 'notes.txt and nested/tester.md must remain unchanged without prompts.'
        Write-Host 'Verify retained roles appear with a reason in the uninstall output.'
        Write-Host "Inspect .opencode/agents/devteam under each project; clean up when done: $runRoot"
        $keepFixtures = $true
    } else {
        $cases = [ordered]@{
            'fresh full' = { Assert-FreshRemoval $engine $project $false }
            'fresh selected' = { Assert-FreshRemoval $engine $project $true }
            'protected full' = { Assert-ProtectedRoles $engine $project $false }
            'protected selected' = { Assert-ProtectedRoles $engine $project $true }
            'selected custom role' = { Assert-SelectedCustomRole $engine $project }
            'other files full' = { Assert-OtherFiles $engine $project $false }
            'other files selected' = { Assert-OtherFiles $engine $project $true }
            'mixed known and misspelled role' = { Assert-InvalidSelection $engine $project 'reviewer,revewier' }
            'invalid role text' = { Assert-InvalidSelection $engine $project 'reviewer,bad role' }
            'trailing empty item' = { Assert-InvalidSelection $engine $project 'reviewer,' }
            'middle empty item' = { Assert-InvalidSelection $engine $project 'reviewer,,debugger' }
            'whitespace item' = { Assert-InvalidSelection $engine $project 'reviewer, ,debugger' }
            'whitespace list' = { Assert-InvalidSelection $engine $project '   ' }
            'explicit empty list' = { Assert-InvalidSelection $engine $project '' }
            'case-duplicate role' = { Assert-CaseDuplicateSelection $engine $project }
            'ordinary file at receipt path' = { Assert-RecordCollision $engine $project }
            'read-only role' = { Assert-ReadOnlyRemoval $engine $project }
        }
        foreach ($engine in $active) {
            foreach ($name in $cases.Keys) {
                try {
                    $project = New-Project "$($engine.Name) $name"
                    & $cases[$name]
                    $passed++
                    Write-Host "PASS $($engine.Name) $name"
                } catch {
                    $failed++
                    Write-Host "FAIL $($engine.Name) ${name}: $($_.Exception.Message)"
                }
            }
        }
        Write-Host "Total: $passed passed, $failed failed. Interactive cases require -PrepareInteractive and real terminals."
    }
} finally {
    if (-not $keepFixtures -and (Test-Path -LiteralPath $runRoot)) {
        Remove-Item -LiteralPath $runRoot -Recurse -Force
    }
}
if ($failed) { exit 1 }
