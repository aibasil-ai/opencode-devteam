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
$Script:RolesArg = ''
$Script:Uninstall = $false
$Script:SetDefault = $false
$Script:AgentsDir = ''
$Script:Config = ''
$Script:AllRoles = @()
$Script:RoleDesc = @()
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
    $files = Get-ChildItem -Path $Script:ScriptDir -Filter *.md -File -ErrorAction SilentlyContinue
    if (-not $files) { throw "error: no agent files (*.md) found in $Script:ScriptDir" }
    foreach ($f in ($files | Sort-Object Name)) {
        $d = ''
        foreach ($line in (Get-Content -Path $f.FullName -Encoding UTF8)) {
            if ($line -match '^description:\s*(.*)$') { $d = $Matches[1]; break }
        }
        $Script:AllRoles += $f.BaseName
        $Script:RoleDesc += $d
    }
}

function Test-ArrayContains($want) {
    foreach ($x in $Script:AllRoles) { if ($x -eq $want) { return $true } }
    return $false
}

function Resolve-Scope {
    if (-not $Script:Scope) {
        $ans = Read-Host "Install scope - [g]lobal ($GlobalAgents) or [p]roject (current directory)?"
        if ($ans -match '^[gG]') { $Script:Scope = 'global' }
        elseif ($ans -match '^[pP]') { $Script:Scope = 'project' }
        else { throw "error: no scope selected (use -Global or -Project)" }
    }
    if ($Script:Scope -eq 'global') {
        $Script:AgentsDir = Join-Path $GlobalAgents 'devteam'
        $Script:Config = $GlobalConfig
    } else {
        if (-not $Script:ProjectDir) {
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
        $Script:AgentsDir = Join-Path $proj '.opencode/agents/devteam'
        $Script:Config = Join-Path $proj 'opencode.json'
    }
}

function Show-RoleMenu {
    Write-Host 'Available roles:'
    for ($i = 0; $i -lt $Script:AllRoles.Count; $i++) {
        Write-Host ("  {0}) {1} {2}" -f ($i + 1), $Script:AllRoles[$i].PadRight(13), $Script:RoleDesc[$i])
    }
}

function Parse-Selection {
    if ($Script:RolesArg) {
        foreach ($id in ($Script:RolesArg -split ',')) {
            $id = $id.Trim()
            if (-not $id) { throw "error: empty role id in -Roles" }
            if (-not (Test-ArrayContains $id)) {
                throw "error: unknown role '$id'. valid roles: $($Script:AllRoles -join ', ')"
            }
            $Script:Selected += $id
        }
        return
    }
    if ([Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected) {
        # unusual host state; fall through to interactive menu
    }
    if (-not [Environment]::UserInteractive) {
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

function Copy-Role($id) {
    $src = Join-Path $Script:ScriptDir "$id.md"
    $dst = Join-Path $Script:AgentsDir "$id.md"
    if (Test-Path $dst) {
        if ((Get-FileHash $src).Hash -eq (Get-FileHash $dst).Hash) {
            Write-Host "  ${id}: already installed, skipped"
            return
        }
        $ans = Read-Host "  ${id}: overwrite? [y/N]"
        if ($ans -notmatch '^[yY]') { Write-Host "  ${id}: skipped"; return }
    }
    New-Item -ItemType Directory -Force -Path $Script:AgentsDir | Out-Null
    Copy-Item -Path $src -Destination $dst -Force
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
    } elseif ([Environment]::UserInteractive) {
        $ans = Read-Host "Set 'devteam/lead' as the default agent? [y/N]"
        if ($ans -match '^[yY]') { $proceed = $true }
    }
    if (-not $proceed) { return }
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
    if (-not (Test-Path $Script:AgentsDir)) {
        Write-Host "nothing to uninstall at $($Script:AgentsDir)"
        return
    }
    if ($Script:RolesArg) {
        foreach ($id in ($Script:RolesArg -split ',')) {
            $id = $id.Trim()
            $f = Join-Path $Script:AgentsDir "$id.md"
            if (Test-Path $f) { Remove-Item -Path $f -Force; Write-Host "  ${id}: removed" }
            else { Write-Host "  ${id}: not installed" }
        }
        $left = @(Get-ChildItem -Path $Script:AgentsDir -Force)
        if ($left.Count -eq 0) { Remove-Item -Path $Script:AgentsDir -Force; Write-Host "removed $($Script:AgentsDir)" }
    } else {
        Remove-Item -Path $Script:AgentsDir -Recurse -Force
        Write-Host "removed $($Script:AgentsDir)"
    }
}

function Main {
    # manual $args scan so both -Flag and --flag spellings work
    for ($i = 0; $i -lt $args.Count; $i++) {
        $t = (($args[$i] -replace '^-+', '').ToLower()) -replace '[-_]', ''
        switch ($t) {
            'global' { $Script:Scope = 'global' }
            'project' {
                $Script:Scope = 'project'
                if ($i + 1 -lt $args.Count -and $args[$i + 1] -notmatch '^-') {
                    $Script:ProjectDir = $args[$i + 1]; $i++
                }
            }
            'roles' {
                if ($i + 1 -lt $args.Count) { $Script:RolesArg = $args[$i + 1]; $i++ }
                else { throw "error: -Roles requires an argument" }
            }
            'setdefaultagent' { $Script:SetDefault = $true }
            'uninstall' { $Script:Uninstall = $true }
            'help' { Show-Usage; return }
            'h' { Show-Usage; return }
            default { throw "error: unknown argument: $($args[$i])" }
        }
    }
    Load-Roles
    Resolve-Scope
    if ($Script:Uninstall) {
        Remove-Roles
        Write-Host 'done.'
        return
    }
    Parse-Selection
    if ($Script:Selected.Count -eq 1 -and $Script:Selected[0] -eq 'lead') {
        Write-Host 'warning: lead installed without team members'
    }
    Write-Host "Installing into: $($Script:AgentsDir)"
    foreach ($id in $Script:Selected) { Copy-Role $id }
    Set-DefaultAgentConfig
    Write-Host 'done.'
}

Main
