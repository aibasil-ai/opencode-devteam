# devteam installer — installs the devteam OpenCode V2 agent team (Windows).
# The package is this script's own directory: every *.md next to it is a role.
# Usage: install.ps1 [-Global | -Project [path]] [-Roles id,id...] [-SetDefaultAgent]
#                    [-Uninstall [-Roles id,id...]] [-Help]
# (Both -Flag and --flag spellings are accepted.)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

$Script:ScriptDir = $PSScriptRoot
$GlobalAgents = Join-Path $HOME '.config/opencode/agents'
$GlobalConfig = Join-Path $HOME '.config/opencode/opencode.json'

$Script:Scope = ''
$Script:ProjectDir = ''
$Script:RolesSpecified = $false
$Script:Uninstall = $false
$Script:SetDefault = $false
$Script:AgentsDir = ''
$Script:ScopeRoot = ''
$Script:Config = ''
$Script:AllRoles = @()
$Script:RoleDesc = @()
$Script:Requested = @()
$Script:Selected = @()

function Show-Usage {
@"
Usage: install.ps1 [-Global | -Project [path]] [-Roles id,id...] [-SetDefaultAgent]
                   [-Uninstall [-Roles id,id...]] [-Help]

Installs the devteam agent team into OpenCode (global or project scope).
Without flags, the installer asks interactively.
"@
}

function Load-Roles {
    $Script:AllRoles = @()
    $Script:RoleDesc = @()
    $files = Get-ChildItem -LiteralPath $Script:ScriptDir -Filter *.md -File -ErrorAction SilentlyContinue
    if (-not $files) { throw "error: no agent files (*.md) found in $Script:ScriptDir" }
    foreach ($f in ($files | Sort-Object Name)) {
        $d = ''
        foreach ($line in (Get-Content -LiteralPath $f.FullName -Encoding UTF8)) {
            if ($line -match '^description:\s*(.*)$') { $d = $Matches[1]; break }
        }
        $Script:AllRoles += $f.BaseName
        $Script:RoleDesc += $d
    }
}

function Test-Interactive {
    # Read-Host needs a real console; redirected stdin (CI, piped input) must not hang
    return ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected)
}

function Parse-RoleIds($list) {
    $Script:Requested = @()
    foreach ($part in (([string[]]$list -join ',') -split ',')) {
        $id = $part.Trim()
        if (-not $id) { throw "error: empty role id in -Roles" }
        if ($id -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9_-]*\z') { throw "error: invalid role id '$id' in -Roles" }
        if ($Script:Requested -ccontains $id) { continue }
        if ($Script:Requested -contains $id) { throw "error: conflicting role ID casing in -Roles: $id" }
        $Script:Requested += $id
    }
}

function Resolve-Scope {
    if (-not $Script:Scope) {
        if (-not (Test-Interactive)) { throw "error: no scope selected (use -Global or -Project)" }
        $ans = Read-Host "Install scope - [g]lobal ($GlobalAgents) or [p]roject (current directory)?"
        if ($ans -match '^[gG]') { $Script:Scope = 'global' }
        elseif ($ans -match '^[pP]') { $Script:Scope = 'project' }
        else { throw "error: no scope selected (use -Global or -Project)" }
    }
    if ($Script:Scope -eq 'global') {
        $Script:ScopeRoot = (Get-Item -LiteralPath $HOME -Force).FullName
        $Script:AgentsDir = Join-Path $GlobalAgents 'devteam'
        $Script:Config = $GlobalConfig
    } else {
        if (-not $Script:ProjectDir -and (Test-Interactive)) {
            $p = Read-Host 'Project path [Enter = current directory]'
            if ($p) {
                $p = $p.Trim()
                if ($p.StartsWith('~')) { $p = $p -replace '^~', $HOME }
                $Script:ProjectDir = $p
            }
        }
        $proj = if ($Script:ProjectDir) { $Script:ProjectDir } else { (Get-Location).Path }
        if (-not (Test-Path -LiteralPath $proj -PathType Container)) {
            throw "error: project path does not exist: $proj"
        }
        $Script:ScopeRoot = (Get-Item -LiteralPath $proj -Force).FullName
        $Script:AgentsDir = Join-Path $Script:ScopeRoot '.opencode/agents/devteam'
        $Script:Config = Join-Path $proj 'opencode.json'
    }
}

function Get-PathItem($path) {
    try { Get-Item -LiteralPath $path -Force -ErrorAction Stop }
    catch [System.Management.Automation.ItemNotFoundException] { return }
}

function Assert-SafeAgentsDir {
    # The chosen project/home is the root; do not follow links below it.
    $components = if ($Script:Scope -eq 'global') { '.config', 'opencode', 'agents', 'devteam' }
                  else { '.opencode', 'agents', 'devteam' }
    $path = $Script:ScopeRoot
    $root = Get-PathItem $path
    if (!$root -or !$root.PSIsContainer -or ($root.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "error: unsafe role directory: $path"
    }
    foreach ($component in $components) {
        $path = Join-Path $path $component
        $item = Get-PathItem $path
        if ($item -and (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
            throw "error: unsafe role directory: $path"
        }
    }
}

function Show-RoleMenu {
    Write-Host 'Available roles:'
    for ($i = 0; $i -lt $Script:AllRoles.Count; $i++) {
        Write-Host ("  {0}) {1} {2}" -f ($i + 1), $Script:AllRoles[$i].PadRight(13), $Script:RoleDesc[$i])
    }
}

function Parse-Selection {
    if ($Script:RolesSpecified) {
        foreach ($id in $Script:Requested) {
            $role = $Script:AllRoles -eq $id
            if (-not $role) {
                throw "error: unknown role '$id'. valid roles: $($Script:AllRoles -join ', ')"
            }
            $Script:Selected += $role[0]
        }
        return
    }
    if (-not (Test-Interactive)) {
        Write-Host 'non-interactive: installing all roles (use -Roles to choose)'
        $Script:Selected = $Script:AllRoles
        return
    }
    Show-RoleMenu
    $input_ = Read-Host 'Select roles by number (e.g. 1,3,5) or press Enter for all'
    $input_ = $input_.Replace(' ', '')
    if (-not $input_ -or $input_.ToLower() -eq 'all') {
        $Script:Selected = $Script:AllRoles
        return
    }
    foreach ($n in ($input_ -split ',')) {
        $num = 0
        if (-not [int]::TryParse($n, [ref]$num)) { throw "error: invalid selection: $n" }
        if ($num -lt 1 -or $num -gt $Script:AllRoles.Count) { throw "error: selection out of range: $n" }
        $Script:Selected += $Script:AllRoles[$num - 1]
    }
}

function Get-RoleHash($path) {
    (Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
}

function Get-InstallRecord($path) {
    # Shared with install.sh: a version prefix, lowercase SHA-256, and one LF.
    try {
        $item = Get-PathItem $path
        if (!$item -or $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $item.Length -ne 84) { return }
        $text = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($path))
        if ($text -cmatch '\Adevteam-install-v1 ([0-9a-f]{64})\n\z') { $Matches[1] }
    } catch { return }
}

function Assert-SafeRoleFile($path) {
    $item = Get-PathItem $path
    if ($item -and ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "error: unsafe role file: $path"
    }
    $item
}

function New-InstallTempFile([byte[]]$content) {
    $path = Join-Path $Script:AgentsDir ('.devteam-write.' + [guid]::NewGuid().ToString('N'))
    $stream = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        try { $stream.Write($content, 0, $content.Length) }
        finally { $stream.Dispose() }
    } catch {
        [IO.File]::Delete($path)
        throw
    }
    $path
}

function Move-InstallTempFile($temp, $target, $replace) {
    if ($replace) {
        [IO.File]::Replace($temp, $target, [NullString]::Value)
    } else {
        [IO.File]::Move($temp, $target)
    }
}

function Write-InstallRecord($record, $hash, $prior) {
    if (!$prior) { throw 'unrecognized install record' }
    Assert-SafeAgentsDir
    $temp = New-InstallTempFile ([Text.Encoding]::ASCII.GetBytes("devteam-install-v1 $hash`n"))
    try {
        Assert-SafeAgentsDir
        if ($prior -ceq 'missing') {
            if (Get-PathItem $record) { throw 'install record appeared' }
            Move-InstallTempFile $temp $record $false
        } else {
            if ((Get-InstallRecord $record) -cne $prior) { throw 'install record changed' }
            Move-InstallTempFile $temp $record $true
        }
    } finally {
        Assert-SafeAgentsDir
        [IO.File]::Delete($temp)
    }
}

function Copy-Role($id) {
    $src = Join-Path $Script:ScriptDir "$id.md"
    $dst = Join-Path $Script:AgentsDir "$id.md"
    $record = Join-Path $Script:AgentsDir ".devteam-install-$id.sha256"
    Assert-SafeAgentsDir
    $before = $null
    if (Assert-SafeRoleFile $dst) {
        $before = Get-RoleHash $dst
        if ((Get-RoleHash $src) -ceq $before) {
            Write-Host "  ${id}: already installed, skipped"
            return
        }
    }
    $prior = if (Get-PathItem $record) { Get-InstallRecord $record } else { 'missing' }
    if ($before) {
        $ans = Read-Host "  ${id}: overwrite? [y/N]"
        if ($ans -notmatch '^[yY]') { Write-Host "  ${id}: skipped"; return }
    }
    Assert-SafeAgentsDir
    [IO.Directory]::CreateDirectory($Script:AgentsDir) | Out-Null
    $temp = New-InstallTempFile ([IO.File]::ReadAllBytes($src))
    try {
        $hash = Get-RoleHash $temp
        Assert-SafeAgentsDir
        $current = Assert-SafeRoleFile $dst
        if ($before) {
            if (!$current -or (Get-RoleHash $dst) -cne $before) {
                Write-Host "  ${id}: skipped (existing content changed or could not be reverified)"
                return
            }
            Move-InstallTempFile $temp $dst $true
        } else {
            if ($current) { throw "error: role file appeared: $dst" }
            Move-InstallTempFile $temp $dst $false
        }
    } finally {
        Assert-SafeAgentsDir
        [IO.File]::Delete($temp)
    }
    try {
        Write-InstallRecord $record $hash $prior
    } catch {
        Write-Warning "${id}: could not safely record installed content"
    }
    Write-Host "  ${id}: installed"
}

function Show-Snippet($path) {
    Write-Host "Could not safely edit $path. Add this manually to the top-level object:"
    Write-Host '    "default_agent": "devteam/lead"'
}

function Edit-Json($path) {
    try {
        $obj = Get-Content -Path $path -Raw -Encoding UTF8 | ConvertFrom-Json
        $obj | Add-Member -NotePropertyName default_agent -NotePropertyValue 'devteam/lead' -Force
        $obj | ConvertTo-Json -Depth 100 | Set-Content -Path $path -Encoding UTF8
        Write-Host "default_agent set in $path"
        return
    } catch {
        Show-Snippet $path
    }
}

function Set-DefaultAgentConfig {
    $hasLead = $Script:Selected -contains 'lead'
    if (-not $hasLead -and -not (Test-Path (Join-Path $Script:AgentsDir 'lead.md'))) { return }
    if ((Test-Path $Script:Config) -and ((Get-Content -Path $Script:Config -Raw -Encoding UTF8) -match '"default_agent"')) {
        Write-Host "default_agent already set in $($Script:Config)"
        return
    }
    $proceed = $false
    if ($Script:SetDefault) {
        $proceed = $true
    } elseif (Test-Interactive) {
        $ans = Read-Host "Set 'devteam/lead' as the default agent? [y/N]"
        if ($ans -match '^[yY]') { $proceed = $true }
    }
    if (-not $proceed) {
        Write-Host "default_agent not set (pass -SetDefaultAgent to set it)"
        return
    }
    $jsonc = $Script:Config -replace '\.json$', '.jsonc'
    if (Test-Path $jsonc) { Show-Snippet $jsonc; return }
    if (-not (Test-Path $Script:Config)) {
        New-Item -ItemType Directory -Force -Path (Split-Path $Script:Config) | Out-Null
        '{"$schema": "https://opencode.ai/config.json", "default_agent": "devteam/lead"}' |
            Set-Content -Path $Script:Config -Encoding UTF8
        Write-Host "created $($Script:Config)"
        return
    }
    Edit-Json $Script:Config
}

function Remove-Roles {
    Assert-SafeAgentsDir
    $names = @()
    if ($Script:RolesSpecified) {
        foreach ($id in $Script:Requested) {
            $name = "$id.md"
            $packaged = Get-PathItem (Join-Path $Script:ScriptDir $name)
            $installed = Get-PathItem (Join-Path $Script:AgentsDir $name)
            if ((!$packaged -or $packaged.PSIsContainer) -and
                (!$installed -or $installed.PSIsContainer -or ($installed.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
                throw "error: unknown role '$id' (not packaged or installed in this scope)"
            }
            $names += $name
        }
    }
    if (-not (Get-PathItem $Script:AgentsDir)) {
        Write-Host "nothing to uninstall at $($Script:AgentsDir)"
        return
    }
    if (!$Script:RolesSpecified) {
        $names = @(foreach ($item in (Get-ChildItem -LiteralPath $Script:AgentsDir -Force)) {
            if ($item.Name -clike '?*.md' -and
                (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) { $item.Name }
        })
    }
    $kept = @()
    $interactive = Test-Interactive
    foreach ($name in $names) {
        $id = $name.Substring(0, $name.Length - 3)
        # PowerShell path cmdlets can treat a literal backslash as a separator on Unix.
        if ($name.Contains('\')) { $kept += "${id}: unsafe role file name"; continue }
        $f = Join-Path $Script:AgentsDir $name
        $item = Get-PathItem $f
        if (!$item) { Write-Host "  ${id}: not installed"; continue }
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $kept += "${id}: not a regular role file"
            continue
        }
        try { $before = Get-RoleHash $f }
        catch { $kept += "${id}: content could not be verified before deletion"; continue }
        $record = Join-Path $Script:AgentsDir ".devteam-install-$id.sha256"
        $expected = Get-InstallRecord $record
        $automatic = $expected -and $before -ceq $expected
        $remove = $automatic
        $reason = if ($expected) { 'modified since installation' } else { 'no valid install record (custom or older install)' }
        if (!$remove -and $interactive) {
            try {
                $ans = Read-Host "  ${id}: $reason; delete? [y/N]"
                $remove = $null -ne $ans -and $ans.Trim() -cmatch '\A[yY]\z'
            } catch { $interactive = $false }
        }
        if (!$remove) { $kept += "${id}: $reason"; continue }
        Assert-SafeAgentsDir
        if ($automatic -and (Get-InstallRecord $record) -cne $expected) {
            $kept += "${id}: install record changed or could not be reverified before deletion"
            continue
        }
        # Recheck just before removing; this is not an atomic check-and-delete.
        $unchanged = $false
        try {
            $item = Assert-SafeRoleFile $f
            $unchanged = $item -and (Get-RoleHash $f) -ceq $before
        } catch {}
        if (!$unchanged) { $kept += "${id}: content changed or could not be reverified before deletion"; continue }
        if ($item.IsReadOnly) { $kept += "${id}: role file is read-only; file attributes were not changed"; continue }
        try {
            [IO.File]::Delete($f)
        } catch {
            $kept += "${id}: could not safely remove role file ($($_.Exception.GetBaseException().Message))"
            continue
        }
        if ($expected -and (Get-InstallRecord $record) -ceq $expected) {
            try { [IO.File]::Delete($record) }
            catch { Write-Warning "${id}: could not remove install record" }
        }
        Write-Host "  ${id}: removed"
    }
    if ($kept.Count) {
        Write-Host 'Kept roles:'
        foreach ($entry in $kept) { Write-Host "  $entry" }
    }
    Assert-SafeAgentsDir
    try {
        [IO.Directory]::Delete($Script:AgentsDir, $false)
        Write-Host "removed $($Script:AgentsDir)"
    } catch [System.IO.IOException] { } # A nonempty directory is intentionally left in place.
}

function Main([object[]]$CliArgs) {
    # manual scan so both -Flag and --flag spellings work
    # ($args must be passed in: inside a function it only holds that function's own args)
    for ($i = 0; $i -lt $CliArgs.Count; $i++) {
        $t = (($CliArgs[$i] -replace '^-+', '').ToLower()) -replace '[-_]', ''
        switch ($t) {
            'global' { $Script:Scope = 'global' }
            'project' {
                $Script:Scope = 'project'
                if ($i + 1 -lt $CliArgs.Count -and $CliArgs[$i + 1] -notmatch '^-') {
                    $Script:ProjectDir = $CliArgs[$i + 1]; $i++
                }
            }
            'roles' {
                if ($i + 1 -ge $CliArgs.Count) { throw "error: -Roles requires an argument" }
                Parse-RoleIds $CliArgs[$i + 1]
                $Script:RolesSpecified = $true
                $i++
            }
            'setdefaultagent' { $Script:SetDefault = $true }
            'uninstall' { $Script:Uninstall = $true }
            'help' { Show-Usage; return }
            'h' { Show-Usage; return }
            default { throw "error: unknown argument: $($CliArgs[$i])" }
        }
    }
    Resolve-Scope
    if ($Script:Uninstall) {
        Remove-Roles
        Write-Host 'done.'
        return
    }
    Load-Roles
    Parse-Selection
    if ($Script:Selected.Count -eq 1 -and $Script:Selected[0] -eq 'lead') {
        Write-Host 'warning: lead installed without team members'
    }
    Write-Host "Installing into: $($Script:AgentsDir)"
    foreach ($id in $Script:Selected) { Copy-Role $id }
    Set-DefaultAgentConfig
    Write-Host 'done.'
}

# $args is the script-level argument list; inside a function it would be empty
Main $args
