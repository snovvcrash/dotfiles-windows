# -- PSReadLine ----------------------------------------------------------------

if ($host.Name -eq 'ConsoleHost')
{
    Import-Module PSReadLine

    # Remove single command length limit (PowerShell 7+)
    Set-PSReadLineOption -AddToHistoryHandler $null

    # Complete predictions by delimiters
    Set-PSReadLineKeyHandler -Key Ctrl+RightArrow -Function ForwardWord
    Set-PSReadLineKeyHandler -Key Ctrl+LeftArrow -Function BackwardWord
    # Binding for moving through history by prefix
    Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
    Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
    Set-PSReadLineOption -HistorySearchCursorMovesToEnd:$true

    # -- Always start the tab in the EN layout ---------------------------------
    # PSReadLine 2.4.5 bug (github.com/PowerShell/PSReadLine/issues/1393): if the
    # session's first keypresses happen under the RU layout, Ctrl+key chords are
    # mistranslated for the whole session (Ctrl+D inserts "^D"). Sessions that
    # start in EN are immune, and layout switches afterwards work fine both ways,
    # so force EN once at startup. Alt+Shift to RU whenever needed.
    if ($env:WT_SESSION) {
        Add-Type -Namespace Win32 -Name Kb -MemberDefinition @'
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr LoadKeyboardLayout(string klid, uint flags);
[DllImport("user32.dll")] public static extern IntPtr GetKeyboardLayout(uint tid);
'@
        $fgPid = [uint32]0
        $fg = [Win32.Kb]::GetForegroundWindow()
        $fgTid = [Win32.Kb]::GetWindowThreadProcessId($fg, [ref]$fgPid)
        if ((Get-Process -Id $fgPid -ErrorAction SilentlyContinue).ProcessName -eq 'WindowsTerminal') {
            $cur = [Win32.Kb]::GetKeyboardLayout($fgTid)
            if (($cur.ToInt64() -band 0xFFFF) -eq 0x0419) {
                $en = [Win32.Kb]::LoadKeyboardLayout('00000409', 1)
                [void][Win32.Kb]::PostMessage($fg, 0x50, [IntPtr]::Zero, $en)
            }
        }
    }

    # -- WT: same-directory new tabs ---------------------------------------
    # 1) Report the CWD to WT on every prompt (OSC 9;9) - makes Duplicate Tab
    #    (Ctrl+Shift+D) and duplicate split panes open here:
    #    learn.microsoft.com/windows/terminal/tutorials/new-tab-same-directory
    # 2) Track the last CWD in a file and cd into it at tab startup - WT's
    #    plain + button always opens the profile's startingDirectory (not
    #    remappable), so this makes + land in the same directory too.
    $global:__WtBasePrompt = $function:prompt
    function global:prompt {
        $loc = $ExecutionContext.SessionState.Path.CurrentLocation
        $out = ''
        if ($loc.Provider.Name -eq 'FileSystem') {
            $out += "$([char]27)]9;9;`"$($loc.ProviderPath)`"$([char]27)\"
            try {
                Set-Content -Path (Join-Path $env:LOCALAPPDATA 'wt-last-cwd') `
                    -Value $loc.ProviderPath -ErrorAction Stop
            } catch { }
        }
        $out += & $global:__WtBasePrompt
        $out
    }
    if ($env:WT_SESSION) {
        $wtLastCwd = Join-Path $env:LOCALAPPDATA 'wt-last-cwd'
        if (Test-Path $wtLastCwd) {
            $wtTarget = (Get-Content $wtLastCwd -Raw).Trim()
            if ($wtTarget -and (Test-Path -LiteralPath $wtTarget)) {
                Set-Location -LiteralPath $wtTarget
            }
        }
    }

    # ^C is cancel line
    Set-PSReadLineKeyHandler -Key 'Ctrl+c','Ctrl+с' -Function CancelLine
    # ^D is exit
    Set-PSReadLineKeyHandler -Key 'Ctrl+d','Ctrl+в','Shift+Ctrl+в' -Function DeleteCharOrExit
    # ^A is go to the beginning of line
    Set-PSReadLineKeyHandler -Key 'Ctrl+a','Ctrl+ф','Shift+Ctrl+ф' -Function BeginningOfLine
    # ^E is go to the end of line
    Set-PSReadLineKeyHandler -Key 'Ctrl+e','Ctrl+у','Shift+Ctrl+у' -Function EndOfLine

    # Cursor is solid and not blinking
    Set-PSReadLineOption -ExtraPromptLineCount 0
    [Console]::Write("`e[2 q")

    # -- PSFzf -----------------------------------------------------------------

    #Install-Module PSFzf
    #winget upgrade junegunn.fzf
    Import-Module PSFzf
    $env:FZF_DEFAULT_OPTS = '--no-height'

    # Override PSFzf's history search
    function Invoke-FzfHistoryClean {
        $line = $null; $cursor = 0
        [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$line, [ref]$cursor)
        $hist = (Get-PSReadLineOption).HistorySavePath
        if (-not (Test-Path $hist)) { return }
        $all = [System.IO.File]::ReadAllLines($hist)
        $seen = @{}
        $items = New-Object System.Collections.Generic.List[string]
        for ($i = $all.Count - 1; $i -ge 0; $i--) {
            $l = $all[$i].TrimEnd()
            if ($l.Length -eq 0 -or $seen.ContainsKey($l)) { continue }
            $seen[$l] = $true
            $items.Add($l)
        }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $n = 0
        $sel = $items | ForEach-Object {
            $_
            if ((++$n % 200) -eq 0 -and $sw.ElapsedMilliseconds -lt 500) { Start-Sleep -Milliseconds 40 }
        } | fzf --query="$line" --scheme=history --bind=ctrl-r:toggle-sort
        [Console]::Write("`e[2 q")  # fzf resets cursor style on exit - re-assert
        if ($LASTEXITCODE -eq 0 -and $sel) {
            [Microsoft.PowerShell.PSConsoleReadLine]::Replace(0, $line.Length, "$sel")
        }
    }
    Set-PSReadLineKeyHandler -Key 'Ctrl+r' -ScriptBlock { Invoke-FzfHistoryClean }
    Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+t'

    # Cyrillic twins for the same physical keys under RU
    Set-PSReadLineKeyHandler -Key 'Ctrl+е','Shift+Ctrl+е' -ScriptBlock { Invoke-FzfPsReadlineHandlerProvider }
    Set-PSReadLineKeyHandler -Key 'Ctrl+к','Shift+Ctrl+к' -ScriptBlock { Invoke-FzfPsReadlineHandlerHistory }

    # Override default tab completion
    # PSFzf appends a space to non-directory completions even mid-line, which
    # doubles up when a space already follows the cursor - collapse it.
    Set-PSReadLineKeyHandler -Key Tab -ScriptBlock {
        $lineBefore = $null; $cursorBefore = 0
        [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$lineBefore, [ref]$cursorBefore)
        Invoke-FzfTabCompletion
        $line = $null; $cursor = 0
        [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$line, [ref]$cursor)
        if ($line -ne $lineBefore) {
            # PSFzf leaves a doubled space in two cases: mid-line completions
            # (appends ' ' when a space already follows the cursor), and Ctrl-C
            # aborts (its empty-output bug replaces the token with a lone ' ',
            # doubling with the preceding space). Esc-cancels insert nothing.
            $doubleAtCursor = ($cursor -gt 0 -and $cursor -lt $line.Length -and $line[$cursor] -eq ' ' -and $line[$cursor - 1] -eq ' ')
            $doubleAtEnd = ($cursor -eq $line.Length -and $line.Length -ge 2 -and $line[$line.Length - 1] -eq ' ' -and $line[$line.Length - 2] -eq ' ')
            if ($doubleAtCursor -or $doubleAtEnd) {
                [Microsoft.PowerShell.PSConsoleReadLine]::BackwardDeleteChar()
            }
        }
    }

    # -- Ctrl-key mirror for the RU layout -------------------------------------
    # KEEP THIS LAST: it snapshots the current bindings and copies every
    # Ctrl+<latin> FUNCTION binding onto the Cyrillic twin of the same
    # physical key (w=ц, x=ч, z=я, v=м, r=к, t=е, s=ы, l=д, y=н ...) so
    # hotkeys keep working while the RU layout is active. Script-bound
    # handlers (PSFzf) are skipped - their twins are registered explicitly
    # above, because Get-PSReadLineKeyHandler does not expose scriptblocks.
    # New Ctrl+letter bindings added after this loop get no Cyrillic twin.
    $cyrlTwin = @{
        a='ф'; b='и'; c='с'; d='в'; e='у'; f='а'; g='п'; h='р'; i='ш'; j='о'
        k='л'; l='д'; m='ь'; n='т'; o='щ'; p='з'; q='й'; r='к'; s='ы'; t='е'
        u='г'; v='м'; w='ц'; x='ч'; y='н'; z='я'
    }
    $fnParam = (Get-Command Set-PSReadLineKeyHandler).Parameters['Function']
    $validFn = ($fnParam.Attributes |
        Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] }).ValidValues
    foreach ($h in Get-PSReadLineKeyHandler -Bound) {
        if ($h.Key -cmatch '^Ctrl\+([a-z])$' -and $validFn -ccontains $h.Function) {
            $twin = $cyrlTwin[$Matches[1]]
            if (-not $twin) { continue }
            foreach ($chord in @("Ctrl+$twin", "Shift+Ctrl+$twin")) {
                Set-PSReadLineKeyHandler -Key $chord -Function $h.Function
            }
        }
    }

    # -- History (all sessions) --------------------------------------------
    Remove-Item Alias:history -ErrorAction SilentlyContinue
    function history {
        [CmdletBinding()]
        param(
            [Parameter(Position = 0)][int]$Last = 0,
            [switch]$Plain
        )
        $path = (Get-PSReadLineOption).HistorySavePath
        if (-not (Test-Path $path)) { return }
        $every = @(Get-Content $path)
        $total = $every.Count
        $lines = if ($Last -gt 0 -and $total -gt $Last) { @($every[($total - $Last)..($total - 1)]) }
                 else { $every }
        if ($Plain) { return $lines }
        $start = $total - $lines.Count + 1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            '{0,6}  {1}' -f ($start + $i), $lines[$i]
        }
    }

    # -- ArgumentCompleter ---------------------------------------------------------
    function Get-SSHHosts {
        $configFile = "$env:USERPROFILE\.ssh\config"
        if (Test-Path $configFile) {
            Get-Content $configFile | 
                Select-String -Pattern "^Host\s+(.+)$" | 
                ForEach-Object { $_.Matches.Groups[1].Value.Split(' ') } |
                Where-Object { $_ -notmatch '[*?]' } |
                Sort-Object -Unique
        }
    }

    Register-ArgumentCompleter -CommandName ssh, scp, sftp -Native -ScriptBlock {
        param($wordToComplete, $commandAst, $cursorPosition)
        $hosts = Get-SSHHosts
        $hosts | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object {
            [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
        }
    }
}

# -- Cmdlets -------------------------------------------------------------------

function Restart-Process {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, ValueFromPipeline, Position = 0)]
        [string[]]$Name,

        [switch]$Force,

        [int]$TimeoutSec = 5
    )
    process {
        foreach ($n in $Name) {
            $n = $n -replace '\.exe$', ''
            foreach ($p in Get-Process -Name $n -ErrorAction SilentlyContinue) {
                $path = $p.Path
                if (-not $PSCmdlet.ShouldProcess("$($p.Name) ($($p.Id))", 'Restart')) { continue }

                $closed = $false
                if (-not $Force) {
                    if ($p.CloseMainWindow()) {
                        $closed = $p.WaitForExit($TimeoutSec * 1000)
                    }
                }
                if (-not $closed) {
                    if ($Force) {
                        $p | Stop-Process -Force
                        $p.WaitForExit($TimeoutSec * 1000) | Out-Null
                    }
                    else {
                        Write-Warning "$($p.Name) ($($p.Id)) did not close gracefully. Use -Force to kill it"
                        continue
                    }
                }
                if ($path) { Start-Process -FilePath $path }
            }
        }
    }
}

# -- Aliases -------------------------------------------------------------------

# Git

Function GitStatus {git status $args}
Set-Alias -Name gs -Value GitStatus

Function GitAdd {git add $args}
Set-Alias -Name ga -Value GitAdd

Function GitDiff {git diff $args}
Set-Alias -Name gd -Value GitDiff

Function GitLog {git log --pretty=format:'%C(yellow)%h %C(red)%ad%C(green)%d %C(reset)%s %C(blue)[%an]' --graph --date=short}
Set-Alias -Name glo -Value GitLog

# Sublime Text

Function SublText {subl $args}
Set-Alias -Name s -Value SublText
