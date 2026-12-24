<# : AutoCleanup_Shutdown (single file: batch + PowerShell)
@echo off
setlocal
title AutoCleanup_Shutdown
rem Double-click: closes open programs and deletes files automatically, no questions.
rem Then shuts the PC down, only when cleanup and the Claude Code update had no problems.
rem Preview only (nothing changed): run "AutoCleanup_Shutdown.bat preview" from a command prompt.
set "CLEANUP_SELF=%~f0"
set "CLEANUP_ARGS="
if /i "%~1"=="preview" set "CLEANUP_ARGS=-Preview"
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([ScriptBlock]::Create([IO.File]::ReadAllText($env:CLEANUP_SELF, [Text.Encoding]::UTF8))) %CLEANUP_ARGS%"
set "CLEANUP_EXIT=%errorlevel%"
if /i "%~1"=="preview" goto waitkey
rem Exit code 77 = no problems and not cancelled: shut down (see $ShutdownExitCode below).
if "%CLEANUP_EXIT%"=="77" goto poweroff
rem Finished: delete this batch file itself and close the window.
(goto) 2>nul & del /f /q "%~f0" & exit
:poweroff
rem Delete this batch file (one retry after a second), and shut down only once it is really gone.
rem Keep this on one line: cmd can no longer read this file after deleting it.
(goto) 2>nul & del /f /q "%~f0" & (if exist "%~f0" (ping -n 2 127.0.0.1 >nul & del /f /q "%~f0")) & (if exist "%~f0" (echo This batch file could not be deleted, so the PC was not shut down. & echo Please delete the file and turn off this PC manually. & pause) else ("%SystemRoot%\System32\shutdown.exe" /s /f /t 0 || (echo Shutdown failed. Please turn off this PC manually. & pause))) & exit
:waitkey
echo.
pause
exit /b
#>
<#
  교육장 PC 클렌징 도구 - 메인 스크립트
  - 더블클릭용 AutoCleanup_Shutdown.bat 에서 호출됩니다. 사전 설정 없이 바로 실행됩니다.
  - 흐름: 프로그램 종료 -> Claude 계정 정리 -> 파일 및 시작프로그램 정리 -> 검증 -> CLI 업데이트 -> 이상 없으면 PC 종료
  - AutoCleanup.bat 에 "이상 없으면 PC 종료" 만 더한 버전입니다. 정리 기능을 고칠 때는 두 파일을 함께 고치세요.
  - Windows PowerShell 5.1 기준으로 작성 (PowerShell 7 에서도 동작)

  옵션
    -Preview       : 삭제하지 않고 목록만 표시 (AutoCleanup_Shutdown.bat preview)
#>
[CmdletBinding()]
param(
    [switch]$Preview
)

Set-StrictMode -Off
$ErrorActionPreference = 'Continue'

# ======================================================================
#  설정 (필요하면 여기만 고치세요)
# ======================================================================
# 지우면 안 되는 폴더/파일 (그 안의 모든 것 포함). %USERPROFILE% 같은 환경변수 사용 가능
$ProtectPaths = @(
    # '%USERPROFILE%\Desktop\강의자료'
    # 'C:\교육자료'
)
# 종료하면 안 되는 프로그램 (작업 관리자 > 세부 정보 탭의 이름. .exe 는 생략 가능)
$KeepProcesses = @(
    # 'TeamViewer'
    # 'AnyDesk'
)
# 이상이 없을 때 PC 를 끄기 전에 취소할 수 있는 시간(초)
$ShutdownWaitSeconds = 10
# 그 시간 동안 이 콘솔 창에 크리스마스 트리와 눈을 그린다 ($false 로 바꾸면 그리지 않음)
$ShutdownSnowScene = $true
# ======================================================================

# 이 종료 코드로 끝나면 맨 위 bat 부분이 자기 파일을 지운 뒤 PC 를 끈다 (bat 부분의 77 과 같아야 함)
$ShutdownExitCode = 77

# 이 도구 파일 위치 (AutoCleanup_Shutdown.bat 이 CLEANUP_SELF 로 알려줌). 이 파일 자체는 지우지 않음
$SelfPath = $env:CLEANUP_SELF
if (-not $SelfPath) { $SelfPath = $PSCommandPath }

# 로그/백업은 AppData 에 저장 (정리 대상 폴더에 흔적을 남기지 않음)
$DataDir     = Join-Path $env:LOCALAPPDATA 'ClassroomCleanup'
$BaselineDir = Join-Path $DataDir 'baseline'
$LogDir      = Join-Path $DataDir 'logs'
$BackupDir   = Join-Path $LogDir 'last-backup'

New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$LogFile = Join-Path $LogDir ('cleanup_{0:yyyyMMdd_HHmmss}.log' -f (Get-Date))

# ---------------------------------------------------------------- 공통 함수

function Write-Log {
    param([string]$Msg, [string]$Level = 'INFO')
    $line = '[{0:HH:mm:ss}] [{1}] {2}' -f (Get-Date), $Level, $Msg
    try { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 } catch {}
    $color = 'Gray'
    switch ($Level) {
        'WARN'  { $color = 'Yellow' }
        'ERROR' { $color = 'Red' }
        'OK'    { $color = 'Green' }
        'TITLE' { $color = 'Cyan' }
    }
    Write-Host $line -ForegroundColor $color
}

function Show-CleanupAlert {
    param([string]$Message, [string]$Title = 'CLEAN 803호', [switch]$Warning)
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $icon = if ($Warning) { [System.Windows.Forms.MessageBoxIcon]::Warning } else { [System.Windows.Forms.MessageBoxIcon]::Information }
        $top = New-Object System.Windows.Forms.Form
        $top.TopMost = $true
        $top.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
        try {
            [void][System.Windows.Forms.MessageBox]::Show($top, $Message, $Title, [System.Windows.Forms.MessageBoxButtons]::OK, $icon)
        } finally {
            $top.Dispose()
        }
    } catch {
        try {
            $ws = New-Object -ComObject WScript.Shell
            $flags = if ($Warning) { 0x40030 } else { 0x40040 }
            [void]$ws.Popup($Message, 0, $Title, $flags)
        } catch {}
    }
}

# ---------------------------------------------------------------- 종료 대기 화면 (트리와 눈)
# 꾸밈용이다. 여기서 무엇이 실패해도 정리 결과와 PC 종료 흐름은 달라지지 않아야 한다.

# 콘솔 한 칸을 그리는 명령. Y 는 장면 안에서의 줄 번호 (0 = 맨 윗줄)
function New-SnowOp {
    param([int]$X, [int]$Y, [string]$Ch, [string]$Color)
    @{ X = $X; Y = $Y; Ch = $Ch; Color = $Color }
}

# 장면 만들기: 가운데 아래에 트리를 세우고 눈송이를 흩어 놓는다. 화면이 너무 작으면 $null
function New-SnowScene {
    param([int]$Width, [int]$Height, [int]$Seed = [Environment]::TickCount)
    if ($Width -lt 20 -or $Height -lt 6) { return $null }
    $rng = New-Object System.Random($Seed)
    $scene = @{
        Width = $Width; Height = $Height; Rng = $rng
        Cells = @{}                                           # 고정된 칸 (트리, 바닥에 쌓인 눈). 키 = Y * Width + X
        Lights = New-Object System.Collections.ArrayList      # 반짝이는 장식의 키
        Flakes = New-Object System.Collections.ArrayList      # 떨어지는 눈송이
        Target = [Math]::Max(8, [int]($Width * $Height / 40)) # 화면에 떠 있을 눈송이 수
        InitialOps = New-Object System.Collections.ArrayList
    }

    # 트리: 맨 아랫줄(Height - 1)은 눈이 쌓이는 바닥이라 그 위에 세운다. 숫자는 각 줄의 반폭
    $rows = @(); $trunk = 0
    if ($Height -ge 18 -and $Width -ge 40) { $rows = @(1, 2, 3, 2, 3, 4, 5, 3, 4, 5, 6, 7); $trunk = 2 }
    elseif ($Height -ge 10) { $rows = @(1, 2, 3, 4, 5); $trunk = 1 }
    if ($rows.Count -gt 0) {
        $cx = [int][Math]::Floor($Width / 2)
        $y = $Height - 1 - $trunk - $rows.Count - 1
        $scene.Cells[$y * $Width + $cx] = @{ Ch = '*'; Color = 'Yellow' }
        $scene.Star = $y * $Width + $cx
        foreach ($half in $rows) {
            $y++
            for ($x = $cx - $half; $x -le $cx + $half; $x++) {
                $key = $y * $Width + $x
                if ($rng.Next(6) -eq 0) {
                    $scene.Cells[$key] = @{ Ch = 'o'; Color = 'Red' }
                    [void]$scene.Lights.Add($key)
                } else {
                    $color = 'Green'
                    if ((($x + $y) % 3) -eq 0) { $color = 'DarkGreen' }
                    $scene.Cells[$key] = @{ Ch = '*'; Color = $color }
                }
            }
        }
        for ($i = 0; $i -lt $trunk; $i++) {
            $y++
            for ($x = $cx - 1; $x -le $cx + 1; $x++) { $scene.Cells[$y * $Width + $x] = @{ Ch = '#'; Color = 'DarkYellow' } }
        }
    }
    foreach ($key in $scene.Cells.Keys) {
        $cell = $scene.Cells[$key]
        [void]$scene.InitialOps.Add((New-SnowOp -X ($key % $Width) -Y ([int][Math]::Floor($key / $Width)) -Ch $cell.Ch -Color $cell.Color))
    }

    # 처음부터 눈이 내리고 있도록 화면 전체에 흩어 놓는다 (첫 Step-SnowScene 에서 그려진다)
    for ($i = 0; $i -lt $scene.Target; $i++) {
        [void]$scene.Flakes.Add((New-SnowFlake -Scene $scene -Y ($rng.NextDouble() * ($Height - 1))))
    }
    return $scene
}

# 눈송이 하나. 흰 점은 가까운 눈(빠름), 회색 점은 먼 눈(느림)
function New-SnowFlake {
    param($Scene, [double]$Y = 0)
    $far = $Scene.Rng.Next(3) -eq 0
    $color = 'White'; $speed = 0.4 + $Scene.Rng.NextDouble() * 0.35
    if ($far) { $color = 'Gray'; $speed = 0.2 + $Scene.Rng.NextDouble() * 0.15 }
    @{ X = $Scene.Rng.Next($Scene.Width); Y = $Y; Row = -1; Speed = $speed; Color = $color }
}

# 한 프레임 진행. 바뀐 칸만 그리는 명령 목록을 돌려준다 (지우기 -> 장식 -> 눈송이 순서)
function Step-SnowScene {
    param($Scene)
    $width = $Scene.Width; $ground = $Scene.Height - 1; $rng = $Scene.Rng
    $erase = New-Object System.Collections.ArrayList
    $draw = New-Object System.Collections.ArrayList
    $alive = New-Object System.Collections.ArrayList

    foreach ($flake in $Scene.Flakes) {
        $flake.Y += $flake.Speed
        $row = [int][Math]::Floor($flake.Y)
        if ($row -eq $flake.Row) { [void]$alive.Add($flake); continue }

        # 지나온 칸은 원래 모습(트리나 쌓인 눈, 없으면 빈칸)으로 되돌린다
        if ($flake.Row -ge 0) {
            $cell = $Scene.Cells[$flake.Row * $width + $flake.X]
            if ($cell) { [void]$erase.Add((New-SnowOp -X $flake.X -Y $flake.Row -Ch $cell.Ch -Color $cell.Color)) }
            else { [void]$erase.Add((New-SnowOp -X $flake.X -Y $flake.Row -Ch ' ' -Color 'White')) }
        }
        if ($rng.Next(4) -eq 0) { $flake.X = ($flake.X + $rng.Next(2) * 2 - 1 + $width) % $width }   # 바람에 좌우로 한 칸
        if ($row -ge $ground) {
            # 바닥에 닿으면 그 자리에 쌓인다
            $Scene.Cells[$ground * $width + $flake.X] = @{ Ch = '.'; Color = 'White' }
            [void]$draw.Add((New-SnowOp -X $flake.X -Y $ground -Ch '.' -Color 'White'))
            continue
        }
        $flake.Row = $row
        [void]$draw.Add((New-SnowOp -X $flake.X -Y $row -Ch '.' -Color $flake.Color))
        [void]$alive.Add($flake)
    }

    # 떨어진 만큼 위에서 새로 내린다
    $spawn = $Scene.Target * 0.45 / $Scene.Height
    $count = [int][Math]::Floor($spawn)
    if ($rng.NextDouble() -lt ($spawn - $count)) { $count++ }
    for ($i = 0; $i -lt $count -and $alive.Count -lt $Scene.Target * 2; $i++) {
        $flake = New-SnowFlake -Scene $Scene
        $flake.Row = 0
        [void]$draw.Add((New-SnowOp -X $flake.X -Y 0 -Ch '.' -Color $flake.Color))
        [void]$alive.Add($flake)
    }
    $Scene.Flakes = $alive

    # 눈송이가 머물러 있는 칸은 지우거나 장식으로 덮지 않는다 (제자리에 있는 눈송이는 다시 그려지지 않으므로)
    $occupied = @{}
    foreach ($flake in $alive) { $occupied[$flake.Row * $width + $flake.X] = $true }
    $erase = @($erase | Where-Object { -not $occupied[$_.Y * $width + $_.X] })

    # 장식 두 개의 색을 바꾸고 별을 깜빡인다
    $twinkle = New-Object System.Collections.ArrayList
    $palette = @('Red', 'Yellow', 'Cyan', 'Magenta')
    for ($i = 0; $i -lt 2 -and $Scene.Lights.Count -gt 0; $i++) {
        $key = $Scene.Lights[$rng.Next($Scene.Lights.Count)]
        $Scene.Cells[$key].Color = $palette[$rng.Next($palette.Count)]
        if ($occupied[$key]) { continue }   # 눈송이가 지나간 뒤 새 색으로 그려진다
        [void]$twinkle.Add((New-SnowOp -X ($key % $width) -Y ([int][Math]::Floor($key / $width)) -Ch 'o' -Color $Scene.Cells[$key].Color))
    }
    if ($null -ne $Scene.Star -and $rng.Next(3) -eq 0) {
        $star = $Scene.Cells[$Scene.Star]
        if ($star.Color -eq 'Yellow') { $star.Color = 'White' } else { $star.Color = 'Yellow' }
        if (-not $occupied[$Scene.Star]) { [void]$twinkle.Add((New-SnowOp -X ($Scene.Star % $width) -Y ([int][Math]::Floor($Scene.Star / $width)) -Ch '*' -Color $star.Color)) }
    }
    return @($erase) + @($twinkle) + @($draw)
}

# 명령 목록을 콘솔에 그린다. Top = 장면 맨 윗줄의 콘솔 버퍼 줄 번호
function Write-SnowOps {
    param($Ops, [int]$Top)
    foreach ($op in $Ops) {
        [Console]::SetCursorPosition($op.X, $Top + $op.Y)
        [Console]::ForegroundColor = $op.Color
        [Console]::Write($op.Ch)
    }
}

# 장면을 별도 스레드에서 돌리기 시작한다. 그리지 않기로 했거나 그릴 수 없으면 $null
#   - 별도 스레드인 이유: 콘솔 글자를 마우스로 선택하면(빠른 편집) 콘솔 쓰기가 멈춘다.
#     카운트다운 창과 같은 스레드에서 그리면 그때 카운트다운까지 멈춰 PC 가 꺼지지 않는다.
function Start-SnowScene {
    if (-not $ShutdownSnowScene) { return $null }
    try {
        if ([Console]::IsOutputRedirected) { return $null }
        # 마지막 칸에 쓰면 줄이 넘어가므로 오른쪽 한 칸과 맨 아랫줄(커서 자리)은 비워 둔다
        $width = [Console]::WindowWidth - 1
        $height = [Console]::WindowHeight - 1
        if ($width -lt 20 -or $height -lt 6) { return $null }

        # 지금까지의 로그는 위로 밀어 올리고(지우지 않음) 빈 화면 한 장을 확보한다
        $color = [Console]::ForegroundColor
        [Console]::Write("`r`n" * $height)
        $top = [Math]::Max(0, [Console]::CursorTop - $height)
        [Console]::CursorVisible = $false

        $sync = [hashtable]::Synchronized(@{ Stop = $false; Error = $null })
        # param 은 스크립트 맨 앞에 와야 하므로 함수 정의보다 먼저 적는다
        $script = 'param($Sync, $Width, $Height, $Top, $FrameMs)' + "`r`n"
        foreach ($name in 'New-SnowOp', 'New-SnowFlake', 'New-SnowScene', 'Step-SnowScene', 'Write-SnowOps') {
            $script += "function $name {" + (Get-Command -Name $name -CommandType Function).Definition + "}`r`n"
        }
        $script += {
            try {
                $scene = New-SnowScene -Width $Width -Height $Height
                if (-not $scene) { return }
                Write-SnowOps -Ops $scene.InitialOps -Top $Top
                while (-not $Sync.Stop) {
                    # 창 크기가 바뀌면 좌표가 어긋나므로 그만 그린다
                    if (([Console]::WindowWidth - 1) -ne $Width -or ([Console]::WindowHeight - 1) -ne $Height) { break }
                    Write-SnowOps -Ops (Step-SnowScene -Scene $scene) -Top $Top
                    Start-Sleep -Milliseconds $FrameMs
                }
            } catch {
                $Sync.Error = $_.Exception.Message
            }
        }.ToString()

        $ps = [PowerShell]::Create()
        [void]$ps.AddScript($script).AddArgument($sync).AddArgument($width).AddArgument($height).AddArgument($top).AddArgument(120)
        return @{ PowerShell = $ps; Async = $ps.BeginInvoke(); Sync = $sync; Top = $top; Height = $height; Color = $color }
    } catch {
        try { [Console]::CursorVisible = $true } catch {}
        return $null
    }
}

# 장면을 멈추고 커서를 장면 아래로 내려 이어지는 로그가 그림을 덮지 않게 한다
function Stop-SnowScene {
    param($Handle)
    if (-not $Handle) { return }
    try {
        $Handle.Sync.Stop = $true
        # 콘솔이 멈춰 있어 스레드가 끝나지 않으면 기다리지 않고 넘어간다 (종료가 먼저다)
        if (-not $Handle.Async.AsyncWaitHandle.WaitOne(1500)) { return }
        try { [void]$Handle.PowerShell.EndInvoke($Handle.Async) } catch {}
        $Handle.PowerShell.Dispose()
        [Console]::ForegroundColor = $Handle.Color
        [Console]::SetCursorPosition(0, $Handle.Top + $Handle.Height)
        [Console]::CursorVisible = $true
        if ($Handle.Sync.Error) { Write-Log ('종료 대기 화면(트리와 눈) 표시 중 오류: ' + $Handle.Sync.Error) 'WARN' }
    } catch {}
}

# 종료 전 카운트다운 창. 시간이 지나거나 [지금 종료] 를 누르면 $true, [종료 취소] 를 누르거나 창을 닫으면 $false
function Show-ShutdownCountdown {
    param([string]$Message, [int]$Seconds, [string]$Title = 'CLEAN 803호')
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    Add-Type -AssemblyName System.Drawing -ErrorAction Stop
    $form = New-Object System.Windows.Forms.Form
    $timer = New-Object System.Windows.Forms.Timer
    $snow = $null
    try {
        $form.Text = $Title
        $form.TopMost = $true
        $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
        $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
        $form.MaximizeBox = $false
        $form.MinimizeBox = $false
        $form.ClientSize = New-Object System.Drawing.Size(440, 190)
        $form.Font = New-Object System.Drawing.Font('Malgun Gothic', 10)

        $label = New-Object System.Windows.Forms.Label
        $label.SetBounds(20, 20, 400, 110)
        $now = New-Object System.Windows.Forms.Button
        $now.Text = '지금 종료'
        $now.SetBounds(200, 140, 105, 34)
        $now.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $cancel = New-Object System.Windows.Forms.Button
        $cancel.Text = '종료 취소'
        $cancel.SetBounds(315, 140, 105, 34)
        $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $form.Controls.AddRange(@($label, $now, $cancel))
        $form.CancelButton = $cancel

        $deadline = (Get-Date).AddSeconds($Seconds)
        $label.Text = "$Message`r`n`r`n${Seconds}초 후 PC가 꺼집니다."
        $timer.Interval = 250
        $timer.Add_Tick({
            $left = [int][Math]::Ceiling(($deadline - (Get-Date)).TotalSeconds)
            if ($left -le 0) {
                $timer.Stop()
                $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
            } else {
                $label.Text = "$Message`r`n`r`n${left}초 후 PC가 꺼집니다."
            }
        })
        $timer.Start()
        $snow = Start-SnowScene
        return ($form.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK)
    } finally {
        Stop-SnowScene -Handle $snow
        $timer.Dispose()
        $form.Dispose()
    }
}

# 자동 종료를 막아야 하는 이상 목록 (비어 있으면 종료해도 됨)
function Get-ShutdownBlockers {
    param([bool]$CleanupDone, [int]$FailCount, [int]$RemainCount, [bool]$UpdateOk, [string]$UpdateMessage)
    if (-not $CleanupDone) { '정리 작업이 끝까지 진행되지 않음' }
    if ($FailCount -gt 0) { "실패한 작업 ${FailCount}건" }
    if ($RemainCount -gt 0) { "남은 항목 ${RemainCount}개" }
    if (-not $UpdateOk) { $UpdateMessage }
    foreach ($st in (Get-KnownFolderStatus)) {
        if (-not $st.Exists) { '{0} 폴더 없음' -f $st.Def.Name }
    }
}

function New-Action {
    param([string]$Kind, [string]$Path, [string]$Detail, [string]$Owner, $Data)
    [pscustomobject]@{ Kind = $Kind; Path = $Path; Detail = $Detail; Owner = $Owner; Data = $Data }
}

# JSON 읽기: 키를 대소문자 구분하는 사전(Dictionary)으로 읽습니다.
# (PowerShell 5.1 의 ConvertFrom-Json 은 "C:/a" 와 "c:/a" 같은 키가 함께 있으면 실패하므로 사용하지 않음)
function Read-JsonDict {
    param([string]$Path)
    $text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        return , ($text | ConvertFrom-Json -AsHashtable)
    }
    Add-Type -AssemblyName System.Web.Extensions
    $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $ser.MaxJsonLength  = [int]::MaxValue
    $ser.RecursionLimit = 1000
    return , $ser.DeserializeObject($text)
}

# JSON 쓰기: BOM 없는 UTF-8 (Claude Code 는 BOM 이 있으면 설정을 못 읽음)
function Write-JsonDict {
    param([string]$Path, $Obj)
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        $json = $Obj | ConvertTo-Json -Depth 100
    } else {
        Add-Type -AssemblyName System.Web.Extensions
        $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        $ser.MaxJsonLength  = [int]::MaxValue
        $ser.RecursionLimit = 1000
        $json = $ser.Serialize($Obj)
    }
    $tmp = $Path + '.cleanup-tmp'
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding($false)))
    Copy-Item -LiteralPath $tmp -Destination $Path -Force -ErrorAction Stop
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
}

function Test-IsDict {
    param($Obj)
    return ($Obj -is [System.Collections.IDictionary])
}

# 절대 삭제하면 안 되는 위치 (Windows 기본 폴더, 시스템 폴더). 이 폴더 자체와 그 상위 폴더는 어떤 경우에도 삭제 거부
function Get-ForbiddenPaths {
    $list = New-Object System.Collections.Generic.List[string]
    $special = @('Desktop', 'DesktopDirectory', 'MyDocuments', 'MyPictures', 'MyMusic', 'MyVideos', 'Favorites',
                 'UserProfile', 'ApplicationData', 'LocalApplicationData', 'Windows', 'System', 'ProgramFiles',
                 'ProgramFilesX86', 'CommonApplicationData', 'CommonDesktopDirectory', 'CommonDocuments',
                 'StartMenu', 'Programs', 'Startup', 'Templates', 'Recent', 'SendTo')
    foreach ($n in $special) {
        try { $v = [Environment]::GetFolderPath([Environment+SpecialFolder]$n); if ($v) { $list.Add($v) } } catch {}
    }
    foreach ($v in @($env:USERPROFILE, $env:SystemRoot, $env:ProgramData, $env:APPDATA, $env:LOCALAPPDATA,
                     $env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial, $env:PUBLIC,
                     ($env:SystemDrive + '\'), ($env:SystemDrive + '\Users'),
                     (Join-Path $env:USERPROFILE 'Downloads'), (Join-Path $env:USERPROFILE 'Documents'),
                     (Join-Path $env:USERPROFILE 'Desktop'), (Join-Path $env:USERPROFILE '.claude'))) {
        if ($v) { $list.Add($v) }
    }
    try {
        $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
        $props = Get-ItemProperty -Path $key -ErrorAction Stop
        foreach ($pr in $props.PSObject.Properties) {
            if ($pr.Name -like 'PS*') { continue }
            $v = [Environment]::ExpandEnvironmentVariables([string]$pr.Value)
            if ($v -match '^[A-Za-z]:\\') { $list.Add($v) }
        }
    } catch {}
    return @($list | ForEach-Object { $_.TrimEnd('\') } | Where-Object { $_ } | Sort-Object -Unique)
}
$script:ForbiddenPaths = @(Get-ForbiddenPaths)

function Test-Forbidden {
    param([string]$Path)
    $p = $Path.TrimEnd('\')
    if ($p.Length -le 3) { return $true }                                   # 드라이브 루트
    foreach ($f in $script:ForbiddenPaths) {
        if ($p -ieq $f) { return $true }                                    # 기본 폴더 자체
        if ($f.StartsWith($p + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }   # 기본 폴더를 품은 상위 폴더
    }
    return $false
}

# 삭제
#  - 기본 폴더/시스템 폴더 자체는 무조건 거부
#  - 링크(정션/심볼릭 링크)는 링크만 지우고 원본은 절대 따라가지 않음
#  - 일반 폴더는 rmdir /s /q (링크를 따라가지 않음, 읽기전용 파일도 삭제)
function Remove-PathSafe {
    param([string]$Path)
    if (Test-Forbidden $Path) { throw ('안전장치: Windows 기본 폴더라 삭제하지 않습니다 - ' + $Path) }
    if (-not (Test-Path -LiteralPath $Path)) { return $true }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $true }
    $isLink = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
    if ($item.PSIsContainer) {
        if ($isLink) {
            try { [IO.Directory]::Delete($item.FullName, $false) } catch {}  # 링크만 제거
        } else {
            & cmd.exe /c rmdir /s /q "$Path" 2>$null | Out-Null
            if (Test-Path -LiteralPath $Path) {
                Start-Sleep -Milliseconds 800
                try { [IO.Directory]::Delete($item.FullName, $true) } catch {}  # .NET 은 링크를 따라가지 않음
            }
        }
    } else {
        try {
            $item.Attributes = 'Normal'
            Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
        } catch {}
    }
    return (-not (Test-Path -LiteralPath $Path))
}

# 보호 목록: 위 설정의 $ProtectPaths 와 이 도구 파일 자체는 절대 건드리지 않음
function Get-ProtectedPaths {
    $list = @()
    if ($SelfPath) { $list += $SelfPath }
    foreach ($t in $ProtectPaths) {
        if ($t) { $list += [Environment]::ExpandEnvironmentVariables([string]$t) }
    }
    return $list
}

function Test-Protected {
    param([string]$Path, [string[]]$Protected)
    $p = $Path.TrimEnd('\')
    foreach ($pr in $Protected) {
        $q = $pr.TrimEnd('\')
        if ($p -ieq $q) { return $true }
        if ($p.StartsWith($q + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }   # 보호 폴더 안의 항목
        if ($q.StartsWith($p + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }   # 보호 폴더를 품은 상위 폴더
    }
    return $false
}

# 정리 대상: 지금 로그인한 Windows 계정만
function Get-TargetProfiles {
    return @($env:USERPROFILE)
}

# ---------------------------------------------------------------- 모듈 로드
# ===== 모듈: modules/ClaudeCode.ps1 =====
<#
  Claude Code 클렌징 모듈

  지우는 것
    - %USERPROFILE%\.claude\ 안의 모든 것 (스킬, 명령어, 에이전트, 플러그인, 대화기록, CLAUDE.md, 훅 등)
      단, 로그인 정보(.credentials.json), settings.json(정리 후 유지), local(설치본) 은 남김
    - %USERPROFILE%\.claude.json 의 MCP 서버(user/local 범위), 프로젝트별 기록
      단, 로그인 계정 정보(oauthAccount 등)는 남김
    - settings.json 의 훅/플러그인/MCP/권한/환경변수 설정
    - 사용자 폴더와 C:\ 아래 프로젝트에 만들어진 .mcp.json, .claude\, CLAUDE.md, CLAUDE.local.md
    - .claude.json 백업 파일(옛 MCP 설정이 들어 있음), npx 패키지 캐시
#>

# ~/.claude 안에서 남길 것 (로그인 유지에 필요)
$script:CC_KeepInClaudeDir = @('.credentials.json', 'settings.json', 'local', '.claude.json', '.config.json')

# .claude.json 에서 지울 키 (MCP 연결, 프로젝트별 기록/로컬 MCP/신뢰 폴더)
$script:CC_ConfigRemoveKeys = @(
    'mcpServers', 'projects', 'githubRepoPaths', 'mcpContextUris',
    'enabledMcpjsonServers', 'disabledMcpjsonServers', 'enableAllProjectMcpServers'
)

# settings.json 에서 지울 키 (기준 파일이 없을 때)
$script:CC_SettingsRemoveKeys = @(
    'hooks', 'enabledPlugins', 'extraKnownMarketplaces', 'plugins',
    'mcpServers', 'enabledMcpjsonServers', 'disabledMcpjsonServers', 'enableAllProjectMcpServers',
    'allowedMcpServers', 'deniedMcpServers',
    'permissions', 'statusLine', 'outputStyle', 'env',
    'apiKeyHelper', 'awsAuthRefresh', 'awsCredentialExport', 'otelHeadersHelper'
)

# 프로젝트 폴더에서 찾을 파일/폴더
$script:CC_ProjectFiles = @('.mcp.json', 'CLAUDE.md', 'CLAUDE.local.md')
$script:CC_ProjectDir   = '.claude'

# 검색하지 않을 폴더 이름
$script:CC_SkipDirNames = @(
    'node_modules', '.git', 'AppData', 'Application Data', 'Local Settings',
    '.venv', 'venv', '__pycache__', 'site-packages', '$Recycle.Bin'
)

# C:\ 바로 아래에서 검색하지 않을 폴더
$script:CC_SkipRootDirs = @(
    'Windows', 'Program Files', 'Program Files (x86)', 'ProgramData', 'Users',
    '$Recycle.Bin', 'System Volume Information', 'Recovery', 'PerfLogs',
    'Documents and Settings', 'Config.Msi', '$WinREAgent', '$SysReset',
    '$Windows.~BT', '$Windows.~WS', 'MSOCache', 'OneDriveTemp', 'Intel', 'AMD', 'NVIDIA',
    'model', 'models'
)

function Get-ClaudeItemDescription {
    param([string]$Name)
    switch ($Name) {
        'skills'          { return '사용자가 만들거나 설치한 스킬' }
        'commands'        { return '사용자 슬래시 명령어' }
        'agents'          { return '사용자 서브에이전트' }
        'plugins'         { return '설치한 플러그인/마켓플레이스 (플러그인 속 스킬·MCP 포함)' }
        'projects'        { return '대화 기록' }
        'history.jsonl'   { return '입력 히스토리' }
        'CLAUDE.md'       { return '사용자 메모리 (CLAUDE.md)' }
        'hooks'           { return '사용자 훅' }
        'output-styles'   { return '출력 스타일' }
        'todos'           { return '할 일 기록' }
        'file-history'    { return '파일 변경 기록' }
        'shell-snapshots' { return '셸 기록' }
        'plans'           { return '계획 기록' }
        default           { return '기타 사용 기록' }
    }
}

function Get-ClaudeCodeProcesses {
    try { $procs = @(Get-CimInstance Win32_Process -ErrorAction Stop) } catch { return @() }
    $mySession = (Get-Process -Id $PID).SessionId
    return @($procs | Where-Object { $_.SessionId -eq $mySession } | Where-Object {
        # claude.exe (네이티브 설치본). Claude 데스크톱 앱은 제외
        ($_.Name -ieq 'claude.exe' -and ($_.ExecutablePath -notmatch 'AnthropicClaude|WindowsApps')) -or
        # npm 으로 설치한 Claude Code
        ($_.Name -ieq 'node.exe' -and $_.CommandLine -match 'claude-code')
    })
}

# 설정 사용자 단위: 기본 위치 + (현재 사용자에게 CLAUDE_CONFIG_DIR 이 있다면) 그 위치
function Get-ClaudeCodeConfigSets {
    param([string[]]$Profiles)
    $sets = @()
    foreach ($p in $Profiles) {
        $sets += [pscustomobject]@{
            Label     = (Split-Path -Leaf $p)
            Home      = $p
            ClaudeDir = (Join-Path $p '.claude')
        }
    }
    # CLAUDE_CONFIG_DIR: 이름에 claude 가 들어간 전용 폴더일 때만 사용 (홈/문서 등을 가리키면 무시)
    $ccd = $env:CLAUDE_CONFIG_DIR
    if ($ccd -and (Test-Path -LiteralPath $ccd) -and ((Split-Path -Leaf $ccd) -match 'claude') -and -not (Test-Forbidden $ccd)) {
        $sets += [pscustomobject]@{
            Label     = ((Split-Path -Leaf $env:USERPROFILE) + ' (CLAUDE_CONFIG_DIR)')
            Home      = $null
            ClaudeDir = $env:CLAUDE_CONFIG_DIR
        }
    }
    return $sets
}

# 폴더 트리에서 프로젝트용 Claude 파일 찾기 (링크/정션은 따라가지 않음)
function Find-ClaudeProjectArtifacts {
    param([string]$Start, [string[]]$Exclude, [int]$MaxDepth = 12)
    $results = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Stack
    $stack.Push(@($Start, 0))
    while ($stack.Count -gt 0) {
        $item  = $stack.Pop()
        $dir   = [string]$item[0]
        $depth = [int]$item[1]
        try { $di = New-Object System.IO.DirectoryInfo($dir) } catch { continue }

        try {
            foreach ($f in $di.GetFiles()) {
                if ($script:CC_ProjectFiles -contains $f.Name) { $results.Add($f.FullName) }
            }
        } catch {}

        if ($depth -ge $MaxDepth) { continue }
        try { $subs = $di.GetDirectories() } catch { continue }
        foreach ($d in $subs) {
            if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $skip = $false
            foreach ($ex in $Exclude) { if ($ex -and ($d.FullName -ieq $ex.TrimEnd('\'))) { $skip = $true } }
            if ($skip) { continue }
            if ($d.Name -ieq $script:CC_ProjectDir) { $results.Add($d.FullName); continue }
            if ($script:CC_SkipDirNames -contains $d.Name) { continue }
            $stack.Push(@($d.FullName, ($depth + 1)))
        }
    }
    return , $results
}

# JSON 파일에서 지울 키가 있는지 확인 -> 있으면 그 키 목록 반환
function Get-JsonKeysToRemove {
    param([string]$Path, [string[]]$Keys)
    try {
        $obj = Read-JsonDict $Path
    } catch {
        Write-Log ('JSON 을 읽지 못해 건너뜀: {0} ({1})' -f $Path, $_.Exception.Message) 'WARN'
        return @()
    }
    if (-not (Test-IsDict $obj)) { return @() }
    $found = @()
    foreach ($k in $Keys) { if ($obj.ContainsKey($k)) { $found += $k } }
    return $found
}

function Get-FileHashSafe {
    param([string]$Path)
    try { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash } catch { return '' }
}

function Get-ClaudeAccountActions {
    param([string[]]$Profiles, [string]$BaselineDir)
    $actions = New-Object System.Collections.Generic.List[object]
    foreach ($set in (Get-ClaudeCodeConfigSets -Profiles $Profiles)) {
        $owner = '계정: ' + $set.Label

        # 1) ~/.claude 내부 (남길 것 빼고 전부)
        if (Test-Path -LiteralPath $set.ClaudeDir) {
            Get-ChildItem -LiteralPath $set.ClaudeDir -Force -ErrorAction SilentlyContinue |
                Where-Object { $script:CC_KeepInClaudeDir -notcontains $_.Name } |
                ForEach-Object {
                    $actions.Add((New-Action -Kind 'Delete' -Path $_.FullName `
                        -Detail (Get-ClaudeItemDescription $_.Name) -Owner $owner))
                }
        }

        # 2) settings.json : 기준 파일이 있으면 복원, 없으면 위험 키 제거
        $settings = Join-Path $set.ClaudeDir 'settings.json'
        $baseFile = Join-Path $BaselineDir ('claude\{0}\settings.json' -f $set.Label)
        if (Test-Path -LiteralPath $baseFile) {
            if ((Get-FileHashSafe $settings) -ne (Get-FileHashSafe $baseFile)) {
                $actions.Add((New-Action -Kind 'Restore' -Path $settings `
                    -Detail '설정(settings.json)을 관리자 기준 상태로 복원' -Owner $owner -Data $baseFile))
            }
        } elseif (Test-Path -LiteralPath $settings) {
            $keys = @(Get-JsonKeysToRemove -Path $settings -Keys $script:CC_SettingsRemoveKeys)
            if ($keys.Count -gt 0) {
                $actions.Add((New-Action -Kind 'JsonStrip' -Path $settings `
                    -Detail ('설정에서 제거: ' + ($keys -join ', ')) -Owner $owner -Data $keys))
            }
        }

        # 3) .claude.json : MCP 서버, 프로젝트 기록 제거 (로그인 정보는 유지)
        $configFiles = @((Join-Path $set.ClaudeDir '.claude.json'), (Join-Path $set.ClaudeDir '.config.json'))
        if ($set.Home) { $configFiles += (Join-Path $set.Home '.claude.json') }
        foreach ($cf in $configFiles) {
            if (-not (Test-Path -LiteralPath $cf)) { continue }
            $keys = @(Get-JsonKeysToRemove -Path $cf -Keys $script:CC_ConfigRemoveKeys)
            if ($keys.Count -gt 0) {
                $actions.Add((New-Action -Kind 'JsonStrip' -Path $cf `
                    -Detail ('MCP 서버/프로젝트 기록 제거: ' + ($keys -join ', ')) -Owner $owner -Data $keys))
            }
        }

        if ($set.Home) {
            # 4) .claude.json 백업 파일 (예전 MCP 설정이 들어 있어 복구될 수 있음)
            Get-ChildItem -LiteralPath $set.Home -Force -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -like '.claude.json.*' } |
                ForEach-Object {
                    $actions.Add((New-Action -Kind 'Delete' -Path $_.FullName `
                        -Detail '설정 백업 파일 (이전 MCP 설정 포함)' -Owner $owner))
                }

            # 5) npx 캐시 (npx 로 받은 MCP 서버 패키지)
            $npx = Join-Path $set.Home 'AppData\Local\npm-cache\_npx'
            if (Test-Path -LiteralPath $npx) {
                $actions.Add((New-Action -Kind 'Delete' -Path $npx `
                    -Detail 'npx 로 다운받은 MCP 패키지 캐시' -Owner $owner))
            }
        }
    }

    return $actions.ToArray()
}

function Get-ClaudeProjectActions {
    param([string[]]$Profiles, [string]$ToolRoot)
    $actions = New-Object System.Collections.Generic.List[object]
    # Claude Code 업데이트 임시 폴더는 프로젝트 검색에서 제외한다.
    $scanExclude = @($ToolRoot, (Join-Path $env:USERPROFILE '.cache\claude\staging'))
    # 프로젝트 폴더의 .mcp.json / .claude\ / CLAUDE.md (사용자 폴더 + C:\ 아래 폴더)
    $roots = @()
    foreach ($set in (Get-ClaudeCodeConfigSets -Profiles $Profiles)) {
        $scanExclude += $set.ClaudeDir
        if ($set.Home) { $roots += [pscustomobject]@{ Path = $set.Home; Owner = ('계정: ' + $set.Label) } }
    }
    $sysRoot = $env:SystemDrive + '\'
    Get-ChildItem -LiteralPath $sysRoot -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object {
            ($script:CC_SkipRootDirs -notcontains $_.Name) -and
            -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)
        } |
        ForEach-Object { $roots += [pscustomobject]@{ Path = $_.FullName; Owner = ('공용 폴더 (' + $sysRoot + ')') } }

    $seen = @{}
    foreach ($r in $roots) {
        $found = Find-ClaudeProjectArtifacts -Start $r.Path -Exclude $scanExclude
        foreach ($f in $found) {
            if ($seen.ContainsKey($f)) { continue }
            $seen[$f] = $true
            $name = Split-Path -Leaf $f
            $desc = '프로젝트 Claude 설정'
            if ($name -ieq '.mcp.json')  { $desc = '프로젝트 MCP 설정 (.mcp.json)' }
            if ($name -ieq '.claude')    { $desc = '프로젝트 스킬/설정 폴더 (.claude)' }
            if ($name -like 'CLAUDE*.md') { $desc = '프로젝트 메모리 (' + $name + ')' }
            $actions.Add((New-Action -Kind 'Delete' -Path $f -Detail $desc -Owner $r.Owner))
        }
    }

    return $actions.ToArray()
}

function Invoke-CleanupAction {
    param($Action, [string]$BackupDir)
    switch ($Action.Kind) {
        'Kill' {
            $proc = Get-Process -Id ([int]$Action.Data) -ErrorAction SilentlyContinue
            if ($proc) { Stop-Process -Id ([int]$Action.Data) -Force -ErrorAction Stop }
        }
        'Delete' {
            if (-not (Remove-PathSafe $Action.Path)) { throw '삭제하지 못했습니다 (사용 중이거나 권한 없음)' }
        }
        'JsonStrip' {
            # 혹시 모를 문제에 대비해 직전 1회분만 백업 (다음 실행 시 삭제됨)
            $bk = Join-Path $BackupDir (($Action.Owner -replace '[\\/:*?"<>| ]', '_') + '_' + (Split-Path -Leaf $Action.Path))
            Copy-Item -LiteralPath $Action.Path -Destination $bk -Force -ErrorAction SilentlyContinue
            $obj = Read-JsonDict $Action.Path
            if (-not (Test-IsDict $obj)) { throw 'JSON 형식이 올바르지 않습니다' }
            foreach ($k in @($Action.Data)) { if ($obj.ContainsKey($k)) { [void]$obj.Remove($k) } }
            Write-JsonDict -Path $Action.Path -Obj $obj
        }
        'Restore' {
            $dir = Split-Path -Parent $Action.Path
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            Copy-Item -LiteralPath ([string]$Action.Data) -Destination $Action.Path -Force -ErrorAction Stop
        }
        default { throw ('알 수 없는 작업: ' + $Action.Kind) }
    }
}
# ===== 모듈 끝: modules/ClaudeCode.ps1 =====
# ===== 모듈: modules/Files.ps1 =====
<#
  실습 파일/폴더 클렌징 모듈 (위치 기준, 사전 설정 없음)

  현재 로그인한 계정의
    - 바탕화면 : 바로가기(.lnk, .url)만 남기고 파일/폴더 모두 삭제
    - 다운로드 : 전부 삭제
    - 사진\스크린샷 : 안의 캡처 이미지 모두 삭제 (스크린샷 폴더 자체는 남김)
    - 문서     : 파일/폴더 모두 삭제 (Office 템플릿, PowerShell 설정 등 프로그램이 쓰는 폴더는 남김)
    - 사용자 폴더(C:\Users\이름) 바로 아래 : Windows 기본 폴더, 점(.)으로 시작하는 설정 폴더,
                 AppData, OneDrive, 설치형 프로그램 폴더를 뺀 나머지 파일/폴더 삭제
                 (Claude Code 를 터미널에서 실행하며 만든 프로젝트 폴더 등)
    - C:\ 바로 아래 : 시스템 폴더를 빼고, "지금 로그인한 계정이 직접 만든" 파일/폴더만 삭제
                 (소유자로 판단. 설치 프로그램이 만든 폴더는 소유자가 관리자/시스템이라 남음)
    - 휴지통 비우기, 탐색기 "최근 항목" 목록 지우기

  남기는 것
    - desktop.ini 등 숨김+시스템 항목 (Windows 가 폴더 표시용으로 쓰는 파일)
    - AutoCleanup_Shutdown.bat 맨 위 설정의 $ProtectPaths 에 적은 경로, 이 도구 파일 자체
#>

# 바탕화면에서 남길 확장자 (바로가기)
$script:FL_DesktopKeepExt = @('.lnk', '.url', '.appref-ms')

# 문서 폴더에서 남길 이름 (프로그램이 자동으로 만들어 쓰는 폴더. 와일드카드 가능)
$script:FL_DocumentsKeep = @(
    'Custom Office Templates', '사용자 지정 Office 서식 파일',
    'WindowsPowerShell', 'PowerShell',
    'Visual Studio*', 'IISExpress', 'My Web Sites',
    'OneNote Notebooks', 'OneNote 전자 필기장', 'Outlook Files', 'Outlook 파일',
    'My Games', 'Fax', 'Scanned Documents', '스캔한 문서'
)

# 사용자 폴더 바로 아래에서 남길 이름 (와일드카드 가능)
$script:FL_HomeKeep = @(
    # Windows 기본 폴더
    'Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music', 'Favorites', 'Links',
    'Contacts', 'Searches', 'Saved Games', '3D Objects', 'AppData', 'OneDrive*',
    'Application Data', 'Cookies', 'Local Settings', 'My Documents', 'NetHood', 'PrintHood',
    'Recent', 'SendTo', 'Start Menu', 'Templates', 'NTUSER*', 'ntuser*',
    # 클라우드 동기화 폴더
    'Dropbox*', 'Google Drive*', 'iCloud*', 'Creative Cloud Files*', 'Box', 'MEGA*',
    # 설치형 프로그램 / 개발 도구
    'source', 'miniconda3', 'anaconda3', 'Miniforge3', 'mambaforge', 'scoop', 'go',
    'MicrosoftEdgeBackups', 'IntelGraphicsProfiles', 'ansel'
)

# C:\ 바로 아래에서 남길 이름 (소유자 확인 전에 먼저 제외)
$script:FL_SystemDriveKeep = @(
    'Windows', 'Program Files', 'Program Files (x86)', 'ProgramData', 'Users',
    '$Recycle.Bin', 'System Volume Information', 'Recovery', 'PerfLogs',
    'Documents and Settings', 'Config.Msi', '$WinREAgent', '$SysReset',
    '$Windows.~BT', '$Windows.~WS', 'MSOCache', 'OneDriveTemp', 'Intel', 'AMD', 'NVIDIA',
    'Drivers', 'inetpub', 'ESD', 'swsetup', 'Python*', 'msys64', 'cygwin*', 'tools',
    'AhnLab*', 'ESTsoft*', 'Hauri*', 'nProtect*', 'INCA*', 'Fasoo*', 'SoftCamp*', 'MarkAny*', 'DRM*',
    'INISAFE*', 'KSign*', 'Wizvera*', 'Interezen*', 'Genian*', '*Security*', '*보안*',
    'model', 'models'
)

$script:FL_AlwaysSkipNames = @('desktop.ini', 'Thumbs.db')

# 사진/동영상/음악 안의 Windows 기본 하위 폴더: 폴더는 남기고 안의 파일만 삭제
$script:FL_MediaKeepDirs = @(
    'Camera Roll', 'Saved Pictures', 'Screenshots', 'Captures', 'Screen Recordings', 'Sound Recordings', 'Playlists',
    '카메라 앨범', '저장된 사진', '스크린샷', '캡처', '화면 녹화', '녹음'
)
$script:FL_MyName = [Security.Principal.WindowsIdentity]::GetCurrent().Name

# 프로그램(실행 파일)이 들어 있는 폴더인지 - 설치형 프로그램 폴더를 지우지 않기 위함
#  (node_modules, 가상환경 등 개발용 폴더 안의 실행 파일은 무시)
$script:FL_ProgramExt = @('.exe', '.dll', '.sys', '.msi', '.ocx', '.drv')
$script:FL_ProgramScanSkip = @('node_modules', '.venv', 'venv', 'env', '.git', '__pycache__', 'site-packages', '.next', '.cache')
function Test-ContainsProgram {
    param([string]$Dir, [int]$MaxDepth = 4, [int]$MaxEntries = 5000)
    $stack = New-Object System.Collections.Stack
    $stack.Push(@($Dir, 0))
    $seen = 0
    while ($stack.Count -gt 0) {
        $it = $stack.Pop(); $d = [string]$it[0]; $depth = [int]$it[1]
        try { $di = New-Object System.IO.DirectoryInfo($d) } catch { continue }
        try {
            foreach ($f in $di.GetFiles()) {
                $seen++
                if ($script:FL_ProgramExt -contains $f.Extension.ToLowerInvariant()) { return $true }
                if ($seen -gt $MaxEntries) { return $true }      # 너무 크면 안전하게 "프로그램 있음" 으로 판단
            }
        } catch {}
        if ($depth -ge $MaxDepth) { continue }
        try {
            foreach ($sd in $di.GetDirectories()) {
                if ($sd.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if ($script:FL_ProgramScanSkip -contains $sd.Name) { continue }
                $stack.Push(@($sd.FullName, ($depth + 1)))
            }
        } catch {}
    }
    return $false
}

# 파일/폴더 소유자가 지금 로그인한 계정인지
function Test-OwnedByMe {
    param([string]$Path)
    try {
        $owner = (Get-Acl -LiteralPath $Path -ErrorAction Stop).Owner
        return ($owner -ieq $script:FL_MyName)
    } catch { return $false }
}

function Get-DownloadsFolder {
    try {
        $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
        $v = (Get-ItemProperty -Path $key -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}'
        if ($v) { return [Environment]::ExpandEnvironmentVariables($v) }
    } catch {}
    return (Join-Path $env:USERPROFILE 'Downloads')
}

# 사진\스크린샷 폴더 (캡처 도구/Win+PrtScn 저장 위치)
function Get-ScreenshotsFolder {
    try {
        $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
        $v = (Get-ItemProperty -Path $key -ErrorAction Stop).'{B7BEDE81-DF94-4682-A7D8-57A52620B86F}'
        if ($v) { return [Environment]::ExpandEnvironmentVariables($v) }
    } catch {}
    $pics = [Environment]::GetFolderPath('MyPictures')
    if ($pics) { return (Join-Path $pics 'Screenshots') }
    return $null
}

function Get-FileScanRoots {
    $list = @()
    $defs = @(
        @{ Mode = 'Desktop';   Label = '바탕화면'; Path = [Environment]::GetFolderPath('Desktop') },
        @{ Mode = 'Downloads'; Label = '다운로드'; Path = (Get-DownloadsFolder) },
        @{ Mode = 'Documents'; Label = '문서';     Path = [Environment]::GetFolderPath('MyDocuments') },
        @{ Mode = 'Media';     Label = '사진';     Path = [Environment]::GetFolderPath('MyPictures') },
        @{ Mode = 'Screenshots'; Label = '사진\스크린샷'; Path = (Get-ScreenshotsFolder) }   # 폴더는 두고 안의 캡처만 삭제
    )
    foreach ($d in $defs) {
        if (-not $d.Path) { continue }
        if (-not (Test-Path -LiteralPath $d.Path)) { continue }
        $list += [pscustomobject]@{ Mode = $d.Mode; Label = $d.Label; Path = $d.Path.TrimEnd('\') }
    }
    $list += [pscustomobject]@{ Mode = 'Home'; Label = '사용자 폴더'; Path = $env:USERPROFILE.TrimEnd('\') }
    $list += [pscustomobject]@{ Mode = 'SystemDrive'; Label = ($env:SystemDrive + '\ 최상위'); Path = ($env:SystemDrive + '\') }
    return $list
}

# $true 이면 남김
function Test-FileKeep {
    param($Item, $Root, [string[]]$AllRootPaths)
    $attr = $Item.Attributes
    $name = $Item.Name

    if ($script:FL_AlwaysSkipNames -contains $name) { return $true }
    if (($attr -band [IO.FileAttributes]::Hidden) -and ($attr -band [IO.FileAttributes]::System)) { return $true }

    # 다른 정리 위치(예: 문서 안에 바탕화면이 있는 특이한 경우)나 그 상위 폴더는 남김
    $full = $Item.FullName.TrimEnd('\')
    foreach ($o in $AllRootPaths) {
        if ($full -ieq $o) { return $true }
        if ($o.StartsWith($full + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }

    switch ($Root.Mode) {
        'Desktop' {
            if (-not ($Item -is [System.IO.DirectoryInfo])) {
                if ($script:FL_DesktopKeepExt -contains $Item.Extension.ToLowerInvariant()) { return $true }
            }
        }
        'Documents' {
            foreach ($k in $script:FL_DocumentsKeep) { if ($name -like $k) { return $true } }
            # "내 음악" 같은 옛 호환용 연결 폴더
            if ($attr -band [IO.FileAttributes]::ReparsePoint) { return $true }
        }
        'Home' {
            if ($name.StartsWith('.')) { return $true }                          # .claude(로그인), .vscode, .npmrc 등 설정
            if ($attr -band [IO.FileAttributes]::Hidden) { return $true }
            if ($attr -band [IO.FileAttributes]::ReparsePoint) { return $true }
            foreach ($k in $script:FL_HomeKeep) { if ($name -like $k) { return $true } }
            if ($Item -is [System.IO.DirectoryInfo] -and (Test-ContainsProgram $Item.FullName)) {
                Write-Log ('프로그램 파일이 있는 폴더라 남김: ' + $Item.FullName); return $true }
            if ($script:FL_ProgramExt -contains $Item.Extension.ToLowerInvariant()) { return $true }
        }
        'SystemDrive' {
            if ($attr -band [IO.FileAttributes]::Hidden) { return $true }
            if ($attr -band [IO.FileAttributes]::System) { return $true }
            if ($attr -band [IO.FileAttributes]::ReparsePoint) { return $true }
            foreach ($k in $script:FL_SystemDriveKeep) { if ($name -like $k) { return $true } }
            if (-not (Test-OwnedByMe $Item.FullName)) { return $true }            # 내가 만든 것만 삭제
            if ($Item -is [System.IO.DirectoryInfo] -and (Test-ContainsProgram $Item.FullName)) {
                Write-Log ('프로그램 파일이 있는 폴더라 남김: ' + $Item.FullName); return $true }
            if ($script:FL_ProgramExt -contains $Item.Extension.ToLowerInvariant()) { return $true }
        }
    }
    return $false
}

function Get-RecycleBinCount {
    try {
        $sh = New-Object -ComObject Shell.Application
        return [int]$sh.NameSpace(10).Items().Count
    } catch { return 0 }
}

function Get-RecentFolder {
    return (Join-Path $env:APPDATA 'Microsoft\Windows\Recent')
}

function Format-Size {
    param([long]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N1} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0} B' -f $Bytes)
}

function Get-FilesActions {
    $actions = New-Object System.Collections.Generic.List[object]
    $roots = @(Get-FileScanRoots)
    $allPaths = @($roots | ForEach-Object { $_.Path })

    foreach ($r in $roots) {
        $others = @($allPaths | Where-Object { $_ -ine $r.Path })
        try { $items = @((New-Object System.IO.DirectoryInfo($r.Path)).GetFileSystemInfos()) }
        catch {
            Write-Log ('[{0}] 폴더를 읽지 못했습니다: {1}' -f $r.Label, $_.Exception.Message) 'WARN'
            continue
        }
        foreach ($it in $items) {
            if (Test-FileKeep -Item $it -Root $r -AllRootPaths $others) { continue }
            if ($r.Mode -eq 'Media' -and ($it -is [System.IO.DirectoryInfo]) -and ($script:FL_MediaKeepDirs -contains $it.Name)) {
                try { $subs = @($it.GetFileSystemInfos()) } catch { $subs = @() }
                foreach ($c in $subs) {
                    if ($script:FL_AlwaysSkipNames -contains $c.Name) { continue }
                    if (($c.Attributes -band [IO.FileAttributes]::Hidden) -and ($c.Attributes -band [IO.FileAttributes]::System)) { continue }
                    $actions.Add((New-Action -Kind 'Delete' -Path $c.FullName -Detail ('{0} 안의 항목' -f $it.Name) -Owner ('실습 파일: ' + $r.Label)))
                }
                continue
            }
            if ($it -is [System.IO.DirectoryInfo]) { $desc = '폴더 (안의 내용 전부)' }
            else { $desc = '파일 (' + (Format-Size $it.Length) + ')' }
            $actions.Add((New-Action -Kind 'Delete' -Path $it.FullName -Detail $desc -Owner ('실습 파일: ' + $r.Label)))
        }
    }

    # Office 에서 저장하지 않고 닫힌 문서 (다음 사람이 엑셀/워드를 열면 "복구" 로 보이지 않도록)
    $unsaved = Join-Path $env:LOCALAPPDATA 'Microsoft\Office\UnsavedFiles'
    if (Test-Path -LiteralPath $unsaved) {
        Get-ChildItem -LiteralPath $unsaved -Force -ErrorAction SilentlyContinue | ForEach-Object {
            $actions.Add((New-Action -Kind 'Delete' -Path $_.FullName -Detail 'Office 저장 안 한 문서 복구 파일' -Owner '실습 파일: 기타'))
        }
    }

    # Windows 기본 앱이 따로 저장해 두는 내용 (다음 사람이 앱을 열면 보이지 않도록)
    $pkg = Join-Path $env:LOCALAPPDATA 'Packages'
    $appData = @(
        @{ Path = 'Microsoft.WindowsNotepad_8wekyb3d8bbwe\LocalState\TabState';    Desc = '메모장: 저장 안 한 탭 내용' },
        @{ Path = 'Microsoft.WindowsNotepad_8wekyb3d8bbwe\LocalState\WindowState'; Desc = '메모장: 열려 있던 탭 목록' },
        @{ Path = 'Microsoft.MicrosoftStickyNotes_8wekyb3d8bbwe\LocalState';        Desc = '스티커 메모 내용'; Filter = 'plum.sqlite*' }
    )
    foreach ($a in $appData) {
        $dir = Join-Path $pkg $a.Path
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        $f = '*'; if ($a.Filter) { $f = $a.Filter }
        Get-ChildItem -LiteralPath $dir -Filter $f -Force -ErrorAction SilentlyContinue | ForEach-Object {
            $actions.Add((New-Action -Kind 'Delete' -Path $_.FullName -Detail $a.Desc -Owner '실습 파일: Windows 기본 앱'))
        }
    }

    # 클립보드 기록 (Win+V)
    $actions.Add((New-Action -Kind 'ClearClipboard' -Path '클립보드' -Detail '클립보드와 클립보드 기록(Win+V) 비우기' -Owner '실습 파일: 기타'))

    # 휴지통
    $bin = Get-RecycleBinCount
    if ($bin -gt 0) {
        $actions.Add((New-Action -Kind 'EmptyRecycleBin' -Path '휴지통' -Detail ('휴지통 비우기 ({0}개 항목)' -f $bin) -Owner '실습 파일: 기타'))
    }

    # 최근 사용 파일 목록 (탐색기 "최근 항목"에 이전 교육생 파일 이름이 보이지 않도록)
    $recent = Get-RecentFolder
    if (Test-Path -LiteralPath $recent) {
        $n = @(Get-ChildItem -LiteralPath $recent -Filter '*.lnk' -File -Force -ErrorAction SilentlyContinue).Count
        if ($n -gt 0) {
            $actions.Add((New-Action -Kind 'ClearRecent' -Path $recent -Detail ('최근 사용 파일 목록 지우기 ({0}개)' -f $n) -Owner '실습 파일: 기타'))
        }
    }

    return $actions.ToArray()
}

function Invoke-FilesAction {
    param($Action)
    switch ($Action.Kind) {
        'EmptyRecycleBin' {
            Clear-RecycleBin -Force -ErrorAction SilentlyContinue
            if ((Get-RecycleBinCount) -gt 0) { throw '휴지통을 비우지 못했습니다' }
        }
        'ClearClipboard' {
            try { Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.Clipboard]::Clear() } catch {}
            try {
                $null = [Windows.ApplicationModel.DataTransfer.Clipboard, Windows.ApplicationModel.DataTransfer, ContentType = WindowsRuntime]
                [void][Windows.ApplicationModel.DataTransfer.Clipboard]::ClearHistory()
            } catch {}
        }
        'ClearRecent' {
            Get-ChildItem -LiteralPath $Action.Path -Filter '*.lnk' -File -Force -ErrorAction SilentlyContinue |
                Remove-Item -Force -ErrorAction SilentlyContinue
        }
        default { throw ('알 수 없는 작업: ' + $Action.Kind) }
    }
}
# ===== 모듈 끝: modules/Files.ps1 =====
# ===== 모듈: modules/Processes.ps1 =====
<#
  열린 프로그램 / 프로세스 종료 모듈

  지금 로그인한 계정에서 실행 중인 것 중
    - 창이 떠 있는 프로그램 (엑셀, 한글, 크롬, VS Code, Claude 앱 등)
    - Windows 기본 프로그램 (메모장, 그림판, 사진, 계산기, 녹음기, 캡처 도구, 스티커 메모, 설정 등)
    - 창이 없어도 파일을 잡고 있을 수 있는 개발/터미널 도구
      (node, python, claude, git, cmd, powershell 등 - Claude Code 와 MCP 서버 포함)
    - 파일 탐색기의 열린 폴더 창 (바탕화면/작업표시줄은 유지)
  을 닫습니다.

  닫는 방법
    - 기다리지 않고 즉시 강제 종료 ("저장하시겠습니까?" 같은 창도 띄우지 않음)
      -> 저장하지 않은 내용은 사라집니다

  닫지 않는 것
    - Windows 필수 프로세스 (작업표시줄, 입력기, 보안 등)
    - 보안 프로그램 전부: 백신(V3, 알약, Windows 보안 등), 은행/공인인증 보안 모듈,
      문서보안(DRM)/DLP/NAC 등 (이름/경로/회사/설명에 보안 업체명이나 '보안' 이 들어간 것)
    - Windows 필수 프로세스, 장치 드라이버 도우미 (소리/그래픽 등)
    - 경로를 읽을 수 없는 프로세스 (시스템/관리자 권한/보호 프로세스)
    - 지금 이 정리 도구가 실행 중인 창
    - AutoCleanup_Shutdown.bat 맨 위 설정의 $KeepProcesses 에 적은 프로그램 (교육장 관리 프로그램 등)
#>

$script:PR_NeverClose = @(
    'explorer', 'WindowsTerminal', 'OpenConsole', 'conhost', 'csrss', 'winlogon', 'wininit',
    'dwm', 'sihost', 'svchost', 'ctfmon', 'fontdrvhost', 'taskhostw', 'RuntimeBroker',
    'StartMenuExperienceHost', 'ShellExperienceHost', 'SearchHost', 'SearchApp', 'SearchUI',
    'TextInputHost', 'dllhost', 'ApplicationFrameHost', 'LockApp', 'SecurityHealthSystray',
    'SecurityHealthService', 'smartscreen', 'Widgets', 'WidgetService', 'ShellHost',
    'System', 'Idle', 'Registry', 'smss', 'services', 'lsass', 'MsMpEng', 'NisSrv',
    'audiodg', 'Memory Compression', 'SgrmBroker', 'spoolsv', 'IMEPadSvr', 'TabTip'
)

# 백신 (V3 Lite 등 안랩 제품): 종료 시도조차 하지 않음
#  - 이름 패턴 또는 설치 경로(...\AhnLab\...)로 판단
$script:PR_NeverClosePatterns = @('V3*', 'AhnLab*', 'Ahn*', 'ASDSvc*', 'ASDCli*', 'ASDUp*', 'ASDCr*', 'ASDWsc*')
$script:PR_NeverClosePathPattern = '\\AhnLab\\'

# 보안 프로그램 판별용 (이름/경로/회사/설명/제품명 중 하나라도 맞으면 보안 프로그램으로 보고 절대 건드리지 않음)
$script:PR_SecurityPattern = (@(
    # 백신
    'AhnLab', 'V3', 'ASDSvc', 'ESTsoft', 'ALYac', '알약', 'Hauri', 'ViRobot', '바이로봇',
    'Windows Defender', 'Microsoft Defender', 'MsMpEng', 'MpCmdRun', 'MpDefender', 'SecurityHealth', 'SecHealth', 'Windows Security', 'Windows 보안',
    'Norton', 'Symantec', 'McAfee', 'Kaspersky', 'ESET', 'Bitdefender', 'Avast', 'AVG', 'Avira', 'Trend Micro',
    'Sophos', 'Malwarebytes', 'Webroot', 'F-Secure', 'Panda', 'Comodo', 'CrowdStrike', 'SentinelOne', 'Cylance',
    'Carbon Black', 'Cortex', 'Fortinet', 'FortiClient', 'Check Point', 'Trellix', 'Huorong',
    # 은행/공인인증/키보드 보안
    'nProtect', 'INCA', 'Interezen', 'IPinside', 'Wizvera', 'Veraport', 'Delfino', 'Raonsecure', 'TouchEn',
    'AnySign', 'MagicLine', 'Dreamsecurity', 'Softforum', 'XecureWeb', 'KSign', 'Initech', 'INISAFE', 'CrossEX',
    'Kings Information', 'KeySharp', 'SignKorea', 'yessign', 'CrossCert', 'Safe Transaction', 'UniSign',
    # 문서보안/DLP/NAC/PC 관리
    'Fasoo', 'SoftCamp', 'MarkAny', 'Somansa', 'DocuMento', 'Genian', 'Jiransoft', 'OfficeKeeper', 'Netand',
    'PC-Off', 'Nasca', 'DRM', 'DLP', 'EDR', 'Antivirus', 'Anti-Virus', 'AntiMalware', 'Anti-Malware',
    'Firewall', 'Endpoint Protection', 'Endpoint Security', '백신', '보안'
) | ForEach-Object { [regex]::Escape($_) }) -join '|'


function Test-NeverCloseProcess {
    param($Proc)
    foreach ($k in $script:PR_NeverClosePatterns) { if ($Proc.ProcessName -like $k) { return $true } }

    $path = $null; $info = ''
    try { $path = $Proc.Path } catch {}
    # 경로를 읽을 수 없는 프로세스(시스템/관리자 권한/보호 프로세스)는 손대지 않음
    if (-not $path) { return $true }
    if ($path -match $script:PR_NeverClosePathPattern) { return $true }
    try { $info = '{0} {1} {2}' -f $Proc.Company, $Proc.Description, $Proc.Product } catch {}

    # 보안 프로그램
    if (('{0} {1} {2}' -f $Proc.ProcessName, $path, $info) -match $script:PR_SecurityPattern) { return $true }

    # 장치 드라이버 도우미 (소리/그래픽/터치패드 등)
    if ($path -match '\\System32\\DriverStore\\') { return $true }
    if ($path -match '\\Windows Defender|\\Windows Security') { return $true }
    return $false
}

# 창이 없어도 종료할 개발/터미널 도구
$script:PR_DevTools = @(
    'node', 'python', 'pythonw', 'py', 'claude', 'code', 'git', 'git-remote-https', 'bash', 'sh',
    'npx', 'npm', 'uv', 'uvx', 'deno', 'bun', 'java', 'javaw', 'cmd', 'powershell', 'pwsh',
    'wsl', 'wslhost', 'ssh'
)

$script:PR_Owner = '열린 프로그램 (저장하지 않은 내용은 사라집니다)'

# 이 정리 도구 자신과 그 부모(cmd 창 등)는 닫지 않음
function Get-SelfProcessIds {
    $keep = New-Object 'System.Collections.Generic.HashSet[int]'
    [void]$keep.Add([int]$PID)
    try { $all = @(Get-CimInstance Win32_Process -ErrorAction Stop) } catch { $all = @() }
    $byId = @{}
    foreach ($p in $all) { $byId[[int]$p.ProcessId] = $p }
    $cur = [int]$PID
    $guard = 0
    while ($byId.ContainsKey($cur) -and $guard -lt 20) {
        [void]$keep.Add($cur)
        $parent = [int]$byId[$cur].ParentProcessId
        if ($parent -eq $cur -or $parent -eq 0) { break }
        $cur = $parent
        $guard++
    }
    foreach ($p in $all) {
        if ($p.Name -ieq 'conhost.exe' -and $keep.Contains([int]$p.ParentProcessId)) { [void]$keep.Add([int]$p.ProcessId) }
    }
    return , $keep
}

function Get-KeepProcessNames {
    $names = @($script:PR_NeverClose)
    foreach ($t in $KeepProcesses) {
        if ($t) { $names += (([string]$t).Trim() -replace '\.exe$', '') }
    }
    return $names
}

function Get-ExplorerWindows {
    try {
        $sh = New-Object -ComObject Shell.Application
        return @($sh.Windows() | Where-Object { $_.FullName -match 'explorer\.exe$' })
    } catch { return @() }
}

function Get-ProcessActions {
    $actions = New-Object System.Collections.Generic.List[object]
    $mySession = (Get-Process -Id $PID).SessionId
    $selfIds   = Get-SelfProcessIds
    $keepNames = Get-KeepProcessNames

    $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.SessionId -eq $mySession -and -not $selfIds.Contains([int]$_.Id) -and ($keepNames -notcontains $_.ProcessName) -and
        -not (Test-NeverCloseProcess $_)
    })

    # 종료할 프로그램 이름: 창이 떠 있거나, 개발/터미널 도구
    $targetNames = @{}
    foreach ($p in $procs) {
        $hasWindow = ($p.MainWindowHandle -ne [IntPtr]::Zero)
        $ppath = ''; try { $ppath = [string]$p.Path } catch {}
        # Windows 폴더의 프로그램은 제목이 있는 창(메모장, 그림판 등 사용자가 연 것)만 종료
        if ($ppath.StartsWith($env:SystemRoot, [StringComparison]::OrdinalIgnoreCase)) { $hasWindow = $hasWindow -and [bool]$p.MainWindowTitle }
        # Microsoft 기본 앱(사진, 계산기, 새 메모장/그림판, 녹음기, 캡처 도구 등)은 창이 없어 보여도 종료
        $storeApp = ($ppath -match '\\WindowsApps\\Microsoft')
        if ($hasWindow -or $storeApp -or ($script:PR_DevTools -contains $p.ProcessName)) {
            $targetNames[$p.ProcessName.ToLowerInvariant()] = $true
        }
    }

    # 같은 이름의 프로세스(크롬 보조 프로세스 등)는 함께 종료
    foreach ($g in ($procs | Where-Object { $targetNames.ContainsKey($_.ProcessName.ToLowerInvariant()) } | Group-Object ProcessName)) {
        $ids = @($g.Group | ForEach-Object { [int]$_.Id })
        $title = $null
        $w = $g.Group | Where-Object { $_.MainWindowTitle } | Select-Object -First 1
        if ($w) { $title = $w.MainWindowTitle }
        $desc = '{0} ({1}개)' -f $g.Name, $ids.Count
        if ($title) { $desc += ' - ' + $title }
        $actions.Add((New-Action -Kind 'CloseApp' -Path ($g.Name + '.exe') -Detail $desc -Owner $script:PR_Owner -Data $ids))
    }

    $ew = @(Get-ExplorerWindows).Count
    if ($ew -gt 0) {
        $actions.Add((New-Action -Kind 'CloseExplorer' -Path '파일 탐색기' -Detail ('열린 폴더 창 {0}개 닫기' -f $ew) -Owner $script:PR_Owner))
    }
    return $actions.ToArray()
}

# 모든 프로그램을 즉시 강제 종료 (확인 창/대기 없음)
# 반환: 각 작업별 결과 (Action, Ok, Error)
function Invoke-ProcessActions {
    param($Actions)
    $results = New-Object System.Collections.Generic.List[object]
    $apps = @($Actions | Where-Object { $_.Kind -eq 'CloseApp' })

    # 검사 후 같은 번호를 다른 프로그램이 쓰게 된 경우를 막기 위해 이름도 확인
    function Get-Alive($a) {
        $name = $a.Path -replace '\.exe$', ''
        return @(@($a.Data) | Where-Object {
            $p = Get-Process -Id $_ -ErrorAction SilentlyContinue
            $p -and ($p.ProcessName -ieq $name)
        })
    }

    # 1) 강제 종료
    foreach ($a in $apps) {
        foreach ($id in (Get-Alive $a)) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
    }

    # 2) 탐색기 폴더 창 닫기 (탐색기 자체/작업표시줄은 유지)
    foreach ($a in @($Actions | Where-Object { $_.Kind -eq 'CloseExplorer' })) {
        foreach ($w in (Get-ExplorerWindows)) { try { $w.Quit() } catch {} }
        $results.Add([pscustomobject]@{ Action = $a; Ok = $true; Error = $null })
    }

    Start-Sleep -Milliseconds 1000

    # 3) 확인 (남은 것은 한 번 더 강제 종료)
    foreach ($a in $apps) {
        $left = @(Get-Alive $a)
        if ($left.Count -gt 0) {
            foreach ($id in $left) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
            Start-Sleep -Milliseconds 500
            $left = @(Get-Alive $a)
        }
        if ($left.Count -eq 0) {
            $results.Add([pscustomobject]@{ Action = $a; Ok = $true; Error = $null })
        } else {
            $results.Add([pscustomobject]@{ Action = $a; Ok = $false; Error = ('종료하지 못함 (PID ' + ($left -join ', ') + ')') })
        }
    }
    return $results.ToArray()
}
# ===== 모듈 끝: modules/Processes.ps1 =====

# ===== 모듈: modules/Startup.ps1 =====
# 현재 계정의 로그인 자동 실행만 정리한다. 바로가기의 대상 파일은 열거나 삭제하지 않는다.
$script:StartupRunKey = 'Software\Microsoft\Windows\CurrentVersion\Run'
$script:StartupApprovedKey = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
$script:StartupFolder = [Environment]::GetFolderPath('Startup')
# 패키지 이름과 작업 ID가 모두 일치하는 시작 작업만 끈다.
$script:PackageStartupTasks = @{
    'MSTeams_8wekyb3d8bbwe\TeamsTfwStartupTask' = 'Microsoft Teams'
    'MicrosoftTeams_8wekyb3d8bbwe\TeamsStartupTask' = 'Microsoft Teams'
    'DuckDuckGo.DesktopBrowser_ya2fgkz3nks94\DuckDuckGoStartupBoost' = 'DuckDuckGo Startup Boost'
}
# PowerShell 해시 테이블은 대소문자를 구분하지 않는다.
$script:StartupApps = @{
    'kakaotalk'         = '카카오톡'
    'KakaoTalk.exe'     = '카카오톡'
    'firefox.exe'       = 'Firefox'
    'DuckDuckGo'        = 'DuckDuckGo'
    'DuckDuckGo.exe'    = 'DuckDuckGo'
    'Warp'              = 'Warp'
    'Warp.exe'          = 'Warp'
    'chrome'            = 'Chrome'
    'chrome.exe'        = 'Chrome'
    'msedge'            = 'Microsoft Edge'
    'msedge.exe'        = 'Microsoft Edge'
    'Perplexity'        = 'Perplexity'
    'Perplexity.exe'    = 'Perplexity'
    'Perplexity AI'     = 'Perplexity'
    'Perplexity AI.exe' = 'Perplexity'
    'PerplexityAI.exe'  = 'Perplexity'
    'OneDrive.exe'      = 'OneDrive'
    'Teams.exe'         = 'Microsoft Teams'
    'ms-teams.exe'      = 'Microsoft Teams'
    'msteams.exe'       = 'Microsoft Teams'
    'msteams_autostarter.exe' = 'Microsoft Teams'
}

function Get-StartupApp {
    param([string]$Command, [string]$Name)
    # 실행 명령이 비었을 때만 등록 이름을 확인한다.
    if ([string]::IsNullOrWhiteSpace($Command)) {
        if ($Name -eq 'Google Chrome') { return 'Chrome' }
        if ($Name -in @('kakaotalk', 'DuckDuckGo', 'Warp', 'Chrome', 'Perplexity', 'Perplexity AI')) {
            return $script:StartupApps[$Name]
        }
        return
    }
    # 다른 프로그램의 인수로 넘어간 경로는 제외한다.
    if ($Command -match '^\s*"([^"]+)"(?:\s|$)') {
        $exe = $Matches[1]
    } elseif ($Command -match '^\s*((?:[a-z]:[\\/]|\\\\|%[^%]+%[\\/])[^":]*?\.exe)(?:\s|$)') {
        $exe = $Matches[1]
    } elseif ($Command -match '^\s*(Perplexity AI(?:\.exe)?|[^\s"]+)(?:\s|$)') {
        $exe = $Matches[1]
    } else { return }
    $arguments = $Command.Substring($Matches[0].Length)
    # Warp Updater.exe처럼 공백이 있는 다른 실행 파일을 앱 이름으로 오인하지 않는다.
    if ($exe -in @('DuckDuckGo', 'Warp', 'Chrome', 'Perplexity', 'Perplexity AI') -and
        $arguments -notmatch '^\s*(?:$|[-/])') { return }
    # 브라우저가 만든 웹 앱 바로가기는 다른 앱과 실행 파일을 공유한다.
    if (($exe -split '[\\/]')[-1] -in @('chrome_proxy.exe', 'msedge_proxy.exe')) {
        if ($arguments -match '(?:^|\s)"?--app="?https://(?:www\.)?perplexity\.ai(?:[/?#"\s]|$)' -or
            ($Name -in @('Perplexity', 'Perplexity AI', '퍼플렉시티') -and
             $arguments -match '(?:^|\s)"?--app-id=[a-p]{32}"?(?:\s|$)')) {
            return 'Perplexity'
        }
        return
    }
    # Startup.exe는 DuckDuckGo 패키지 안의 실행 파일만 인정한다.
    if ($exe -match '[\\/]DuckDuckGo\.DesktopBrowser_[^\\/]+_ya2fgkz3nks94[\\/]WindowsBrowser[\\/]Startup\.exe$') {
        return 'DuckDuckGo Startup Boost'
    }
    # 구버전 Teams는 전용 Update.exe에 Teams.exe 실행을 요청한다.
    if ($exe -match '[\\/]Teams[\\/]Update\.exe$' -and
        $arguments -match '^\s*--processStart\s+(?:"Teams\.exe"|Teams\.exe)(?:\s|$)') {
        return 'Microsoft Teams'
    }
    $script:StartupApps[($exe -split '[\\/]')[-1]]
}

# Chrome과 Perplexity가 Run 명령을 다시 써도 같은 이름의 시작 앱은 꺼진 상태로 유지한다.
function Get-StartupRunState {
    param([string]$Name)
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:StartupApprovedKey)
    if (-not $key) { return 2 }
    try {
        $value = $key.GetValue($Name)
        if ($null -eq $value) { return 2 }
        if ($value -is [byte[]] -and $value.Length -eq 12) {
            $state = [BitConverter]::ToUInt32($value, 0)
            if ($state -in @(2, 3, 6, 7)) { return $state }
        }
        throw '알 수 없는 시작 앱 상태'
    } finally {
        $key.Close()
    }
}

# 모든 사용자에게 적용되는 등록은 진단만 하고 명령줄 인수는 로그에 남기지 않는다.
function Write-CommonStartupWarnings {
    try {
        $entries = Get-CimInstance Win32_StartupCommand -Filter "Location LIKE 'HKLM%' OR Location = 'Common Startup'" -ErrorAction Stop
        foreach ($entry in $entries) {
            $app = Get-StartupApp -Command $entry.Command -Name $entry.Name
            if ($app -in @('Chrome', 'Perplexity')) {
                Write-Log ("공용 시작 항목 발견 (변경 안 함): $app / " + $entry.Location + ' / ' + $entry.Name) 'WARN'
            }
        }
    } catch {
        Write-Log ('공용 시작 항목 조회 실패: ' + $_.Exception.Message) 'WARN'
    }
}

function Get-StartupActions {
    param([switch]$Quiet)
    if (-not $Quiet) { Write-CommonStartupWarnings }
    $key = $null
    try {
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:StartupRunKey)
        if ($key) {
            foreach ($name in $key.GetValueNames()) {
                $command = $key.GetValue($name)
                if (-not $name -or $command -isnot [string]) { continue }
                $app = Get-StartupApp -Command $command -Name $name
                if (-not $app) { continue }
                $data = @{ Name = $name; Command = $command }
                if ($app -in @('Chrome', 'Perplexity') -and -not [string]::IsNullOrWhiteSpace($command)) {
                    try {
                        $state = Get-StartupRunState $name
                        if ($state -in @(3, 7)) {
                            if (-not $Quiet) { Write-Log "$app 시작 앱이 이미 꺼져 있습니다: $name" }
                            continue
                        }
                        New-Action -Kind 'DisableStartupRun' -Path "HKCU\$script:StartupApprovedKey\$name" -Owner '시작프로그램' `
                            -Detail "$app 시작 앱 사용 안 함" -Data $data
                    } catch {
                        Write-Log ("$app 시작 앱 상태 확인 실패: " + $_.Exception.Message) 'WARN'
                    }
                    continue
                }
                New-Action -Kind 'StartupRun' -Path "HKCU\$script:StartupRunKey\$name" -Owner '시작프로그램' `
                    -Detail "$app 자동 실행 등록 해제" -Data $data
            }
        }
    } catch {
        Write-Log ('시작프로그램 레지스트리 조회 실패: ' + $_.Exception.Message) 'WARN'
    } finally {
        if ($key) { $key.Close() }
    }

    # 패키지 앱은 Run과 별도의 Windows 시작 작업을 사용한다.
    $systemAppData = 'Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
    foreach ($task in $script:PackageStartupTasks.Keys) {
        $app = $script:PackageStartupTasks[$task]
        $path = "$systemAppData\$task"
        $key = $null
        try {
            $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($path)
            if (-not $key) { continue }
            $state = $key.GetValue('State')
            if ($state -eq 2) {
                New-Action -Kind 'StartupTask' -Path "HKCU\$path\State" -Owner '시작프로그램' `
                    -Detail "$app 자동 실행 끄기" -Data $path
            } elseif ($state -eq 4) {
                Write-Log "관리자 정책으로 $app 자동 실행이 설정되어 있습니다." 'WARN'
            }
        } catch {
            Write-Log ("$app 시작 작업 조회 실패: " + $_.Exception.Message) 'WARN'
        } finally {
            if ($key) { $key.Close() }
        }
    }

    if (-not $script:StartupFolder) { return }
    try {
        $links = @(Get-ChildItem -LiteralPath $script:StartupFolder -Filter '*.lnk' -File -Force -ErrorAction Stop)
        if (-not $links.Count) { return }
        $shell = New-Object -ComObject WScript.Shell -ErrorAction Stop
        foreach ($link in $links) {
            if ($link.Extension -ne '.lnk') { continue }
            try {
                $shortcut = $shell.CreateShortcut($link.FullName)
                if (-not $shortcut.TargetPath) { continue }
                $target = '"{0}" {1}' -f $shortcut.TargetPath, $shortcut.Arguments
                $app = Get-StartupApp -Command $target -Name $link.BaseName
                if ($app) {
                    New-Action -Kind 'StartupLink' -Path $link.FullName -Owner '시작프로그램' `
                        -Detail "$app 시작 바로가기 제거" -Data $target
                }
            } catch {
                Write-Log ('시작 바로가기 확인 실패: ' + $link.FullName) 'WARN'
            }
        }
    } catch {
        Write-Log ('시작프로그램 폴더 조회 실패: ' + $_.Exception.Message) 'WARN'
    }
}

function Invoke-StartupAction {
    param($Action)
    # 검색 이후 다른 프로그램으로 바뀐 항목은 건드리지 않는다.
    if ($Action.Kind -in @('StartupRun', 'DisableStartupRun')) {
        $remove = $Action.Kind -eq 'StartupRun'
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:StartupRunKey, $remove)
        if (-not $key) { return }
        try {
            $command = $key.GetValue($Action.Data.Name)
            if ($null -eq $command) { return }
            if ($command -isnot [string] -or $command -cne $Action.Data.Command) { throw '자동 실행 명령이 변경되었습니다' }
            if ($remove) {
                $key.DeleteValue($Action.Data.Name, $false)
                return
            }
            $name = $Action.Data.Name
            $state = Get-StartupRunState $name
            if ($state -in @(3, 7)) { return }
            # Windows 시작 앱 상태 DWORD (2→3, 6→7)와 변경 시각 FILETIME.
            [byte[]]$disabled = [BitConverter]::GetBytes([int]($state + 1)) + [BitConverter]::GetBytes([DateTime]::UtcNow.ToFileTimeUtc())
            $approved = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:StartupApprovedKey)
            try {
                $approved.SetValue($name, $disabled, [Microsoft.Win32.RegistryValueKind]::Binary)
            } finally {
                $approved.Close()
            }
            if ((Get-StartupRunState $name) -notin @(3, 7)) { throw '시작 앱 비활성화 확인 실패' }
        } finally {
            $key.Close()
        }
    } elseif ($Action.Kind -eq 'StartupTask') {
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Action.Data, $true)
        if (-not $key) { return }
        try {
            # 사용자 활성화(2)에서 사용자 비활성화(1)로만 전환한다.
            if ($key.GetValue('State') -eq 2) {
                $key.SetValue('State', 1, [Microsoft.Win32.RegistryValueKind]::DWord)
            }
        } finally {
            $key.Close()
        }
    } elseif ($Action.Kind -eq 'StartupLink') {
        if (-not (Test-Path -LiteralPath $Action.Path -PathType Leaf)) { return }
        $shell = New-Object -ComObject WScript.Shell -ErrorAction Stop
        $shortcut = $shell.CreateShortcut($Action.Path)
        $target = '"{0}" {1}' -f $shortcut.TargetPath, $shortcut.Arguments
        if ($target -cne $Action.Data) { throw '바로가기 대상이 변경되었습니다' }
        [IO.File]::Delete($Action.Path)
    }
}
# ===== 모듈 끝: modules/Startup.ps1 =====

# 경로가 아닌 작업 (보호 목록/검증 대상에서 제외)
$NonPathKinds = @('EmptyRecycleBin', 'ClearRecent', 'ClearClipboard')

# 두 단계에 같은 보호 목록과 중복 제거 규칙을 적용한다.
function Get-CleanupActions {
    param([switch]$ClaudeAccount, [switch]$Quiet)
    if ($ClaudeAccount) {
        $all = @(Get-ClaudeAccountActions -Profiles $Profiles -BaselineDir $BaselineDir)
    } else {
        $all = @(Get-ClaudeProjectActions -Profiles $Profiles -ToolRoot $SelfPath)
        $all += @(Get-FilesActions)
        $all += @(Get-StartupActions -Quiet:$Quiet)
    }

    $all = @($all | Where-Object {
        if ($NonPathKinds -contains $_.Kind) { return $true }
        if (Test-Protected -Path $_.Path -Protected $Protected) {
            if (-not $Quiet) { Write-Log ('보호 목록에 있어 건너뜀: ' + $_.Path) }
            return $false
        }
        return $true
    })

    $deleteRoots = New-Object System.Collections.Generic.List[string]
    $result = New-Object System.Collections.Generic.List[object]
    foreach ($a in ($all | Sort-Object @{ Expression = { if ($_.Kind -eq 'Delete') { $_.Path.Length } else { 0 } } })) {
        if ($a.Kind -eq 'Delete') {
            $inside = $false
            foreach ($d in $deleteRoots) {
                if (($a.Path -ieq $d) -or $a.Path.StartsWith($d.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { $inside = $true; break }
            }
            if ($inside) { continue }
            $deleteRoots.Add($a.Path)
        }
        $result.Add($a)
    }
    return $result.ToArray()
}

function Get-ActionOrder {
    param($A)
    switch ($A.Kind) {
        'EmptyRecycleBin' { return 8 }
        'ClearRecent'     { return 9 }
        'ClearClipboard'  { return 10 }
        default           { return 5 }
    }
}


# ---------------------------------------------------------------- Windows 기본 폴더 점검/복구
# 문서/바탕화면/다운로드 등이 실제로 있는지 확인하고, 없으면 다시 만듦 (한글 이름/아이콘 포함)
$script:KnownFolderDefs = @(
    @{ Reg = 'Personal';                               Name = '문서';     Res = -21770; Icon = -112 },
    @{ Reg = 'Desktop';                                Name = '바탕화면'; Res = -21769; Icon = -183 },
    @{ Reg = '{374DE290-123F-4565-9164-39C4925E467B}'; Name = '다운로드'; Res = -21798; Icon = -184 },
    @{ Reg = 'My Pictures';                            Name = '사진';     Res = -21779; Icon = -113 },
    @{ Reg = 'My Music';                               Name = '음악';     Res = -21790; Icon = -108 },
    @{ Reg = 'My Video';                               Name = '동영상';   Res = -21791; Icon = -189 }
)

function Get-KnownFolderStatus {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    $props = $null
    try { $props = Get-ItemProperty -Path $key -ErrorAction Stop } catch {}
    $result = @()
    foreach ($d in $script:KnownFolderDefs) {
        $raw = $null
        if ($props) { $raw = $props.($d.Reg) }
        if (-not $raw) { continue }
        $path = [Environment]::ExpandEnvironmentVariables([string]$raw)
        $result += [pscustomobject]@{ Def = $d; Path = $path; Exists = (Test-Path -LiteralPath $path -PathType Container) }
    }
    return $result
}

function Repair-KnownFolder {
    param($Status)
    $path = $Status.Path
    New-Item -ItemType Directory -Force -Path $path -ErrorAction Stop | Out-Null
    $ini = Join-Path $path 'desktop.ini'
    if (-not (Test-Path -LiteralPath $ini)) {
        $text = "[.ShellClassInfo]`r`nLocalizedResourceName=@%SystemRoot%\system32\shell32.dll,$($Status.Def.Res)`r`nIconResource=%SystemRoot%\system32\imageres.dll,$($Status.Def.Icon)`r`n"
        [IO.File]::WriteAllText($ini, $text, [Text.Encoding]::Unicode)
        (Get-Item -LiteralPath $ini -Force).Attributes = 'Hidden, System'
    }
    $dir = Get-Item -LiteralPath $path -Force
    $dir.Attributes = $dir.Attributes -bor [IO.FileAttributes]::ReadOnly   # 한글 이름/아이콘 표시용
}

function Invoke-KnownFolderCheck {
    param([string]$When, [switch]$NoRepair)
    foreach ($st in (Get-KnownFolderStatus)) {
        if ($st.Exists) {
            Write-Log ('[{0}] {1} 폴더 정상: {2}' -f $When, $st.Def.Name, $st.Path)
            continue
        }
        Write-Log ('[{0}] {1} 폴더가 없습니다: {2}' -f $When, $st.Def.Name, $st.Path) 'ERROR'
        if ($NoRepair) { continue }
        try {
            Repair-KnownFolder -Status $st
            Write-Log ('  -> {0} 폴더를 다시 만들었습니다.' -f $st.Def.Name) 'OK'
        } catch {
            Write-Log ('  -> 다시 만들지 못했습니다: ' + $_.Exception.Message) 'ERROR'
        }
    }
}

# ---------------------------------------------------------------- Claude Code CLI 업데이트
$script:ClaudeUpdateTimeoutMs = 180000

function Get-ClaudeCodeCli {
    # npm의 PowerShell 스크립트 대신 Windows용 실행 파일 또는 cmd 런처를 사용한다.
    $cli = Get-Command -Name claude -CommandType Application -All -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -in @('claude.exe', 'claude.cmd') -and $_.Path -notmatch 'AnthropicClaude|\\WindowsApps\\Claude_' } |
        Select-Object -First 1
    if ($cli) { return $cli.Path }

    # 설치 직후에는 현재 프로세스의 PATH에 반영되지 않았을 수 있다.
    foreach ($path in @("$env:USERPROFILE\.local\bin\claude.exe", "$env:APPDATA\npm\claude.cmd")) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
}

function Start-ClaudeCodeCommand {
    param(
        [string]$Cli,
        [ValidateSet('--version', 'update')][string]$Argument,
        [Diagnostics.Stopwatch]$Timer
    )

    $process = New-Object System.Diagnostics.Process
    try {
        $info = $process.StartInfo
        $info.WorkingDirectory = $DataDir
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        if ($Cli.EndsWith('.cmd', [StringComparison]::OrdinalIgnoreCase)) {
            $info.FileName = $env:ComSpec
            $info.EnvironmentVariables['CLEANUP_CLAUDE_CMD'] = $Cli
            $info.Arguments = '/d /v:off /s /c ""%CLEANUP_CLAUDE_CMD%" ' + $Argument + '"'
        } else {
            $info.FileName = $Cli
            $info.Arguments = $Argument
        }

        [void]$process.Start()
        if (-not $Timer) { $Timer = [Diagnostics.Stopwatch]::StartNew() }
        $process.StandardInput.Close()
        return [pscustomobject]@{
            Process = $process
            Timer = $Timer
            Argument = $Argument
            Stdout = $process.StandardOutput.ReadToEndAsync()
            Stderr = $process.StandardError.ReadToEndAsync()
        }
    } catch {
        $process.Dispose()
        throw
    }
}

function Wait-ClaudeCodeCommand {
    param($Command)
    $process = $Command.Process
    $argument = $Command.Argument
    try {
        # 업데이트 제한 시간에는 재시도 대기도 포함한다.
        $timeout = if ($argument -eq 'update') { $script:ClaudeUpdateTimeoutMs } else { 15000 }
        $remaining = [Math]::Max(0L, $timeout - $Command.Timer.ElapsedMilliseconds)
        if (-not $process.WaitForExit([int]$remaining)) {
            # npm 런처의 자식 프로세스까지 종료한다.
            & "$env:SystemRoot\System32\taskkill.exe" /PID $process.Id /T /F 2>$null | Out-Null
            throw "claude $argument 시간 초과"
        }
        $stdout = $Command.Stdout
        $stderr = $Command.Stderr
        if (-not $stdout.Wait(3000) -or -not $stderr.Wait(3000)) {
            throw "claude $argument 출력 대기 시간 초과"
        }
        $output = $stdout.Result.Trim()
        $errorText = $stderr.Result.Trim()
        if ($process.ExitCode -ne 0) {
            throw ("claude {0} 실패 (종료 코드 {1}) {2} {3}" -f $argument, $process.ExitCode, $errorText, $output)
        }
        if ($errorText) { Write-Log $errorText 'WARN' }
        if ($argument -eq '--version' -and $output -notmatch '^\d+\.\d+\.\d+') {
            throw 'Claude Code CLI 버전을 확인할 수 없습니다.'
        }
        return $output
    } finally {
        $process.Dispose()
    }
}

function Start-ClaudeCodeUpdate {
    try {
        $cli = Get-ClaudeCodeCli
        if (-not $cli) {
            Write-Log 'Claude Code CLI를 찾지 못해 업데이트를 건너뜁니다.'
            return @{ Message = 'Claude Code CLI 미설치 또는 경로 확인 필요' }
        }
        Write-Log ('Claude Code CLI 업데이트 확인: ' + $cli) 'TITLE'
        $before = Wait-ClaudeCodeCommand (Start-ClaudeCodeCommand $cli '--version')
        Write-Log ('업데이트 전: ' + $before)
        $command = Start-ClaudeCodeCommand $cli 'update'
        return @{ Cli = $cli; Before = $before; Command = $command }
    } catch {
        Write-Log ('Claude Code 업데이트 시작 실패: ' + $_.Exception.Message) 'WARN'
        return @{ Message = 'Claude Code 업데이트 시작 실패 (로그 참조)' }
    }
}

function Complete-ClaudeCodeUpdate {
    param($Update)
    if ($Update.Message) { return $Update.Message }
    try {
        if (-not $Update.Command.Process.HasExited) { Write-Log 'Claude Code 업데이트 완료를 기다리는 중입니다.' }
        $command = $Update.Command
        $retryDelays = @(3, 8)
        for ($retry = 0; ; $retry++) {
            try {
                $result = Wait-ClaudeCodeCommand $command
                break
            } catch {
                # 이전 프로세스가 종료된 뒤 파일 잠금 오류에 한해서만 업데이트를 다시 실행한다.
                $reason = $_.Exception.Message
                if ($reason -notmatch '\bEBUSY\b' -or $retry -ge $retryDelays.Count) { throw }
                $delay = $retryDelays[$retry]
                if ($command.Timer.ElapsedMilliseconds + $delay * 1000 -ge $script:ClaudeUpdateTimeoutMs) { throw }
                Write-Log $reason 'WARN'
                Write-Log ('Claude Code 업데이트 파일이 사용 중입니다. {0}초 후 재시도합니다 ({1}/{2}).' -f $delay, ($retry + 1), $retryDelays.Count) 'WARN'
                Start-Sleep -Seconds $delay
                if ($command.Timer.ElapsedMilliseconds -ge $script:ClaudeUpdateTimeoutMs) { throw }
                $command = Start-ClaudeCodeCommand $Update.Cli 'update' -Timer $command.Timer
            }
        }
        if ($result) { Write-Log $result }
        $after = Wait-ClaudeCodeCommand (Start-ClaudeCodeCommand $Update.Cli '--version')
        Write-Log ('업데이트 후: ' + $after) 'OK'
        $Update.Ok = $true
        if ($Update.Before -eq $after) { return "Claude Code 버전 유지: $after" }
        return "Claude Code 업데이트: $($Update.Before) → $after"
    } catch {
        Write-Log ('Claude Code 업데이트 확인 실패: ' + $_.Exception.Message) 'WARN'
        if ($_.Exception.Message -match '\bEBUSY\b') {
            return 'Claude Code 업데이트 파일이 사용 중입니다. 잠시 후 터미널에서 claude update를 실행해 주세요.'
        }
        return 'Claude Code 업데이트 확인 실패 (로그 참조)'
    }
}

$kindLabel = @{
    CloseApp = '[종료]'; CloseExplorer = '[창닫기]'; Delete = '[삭제]'; JsonStrip = '[설정정리]'; Restore = '[기준복원]'
    DisableStartupRun = '[시작 앱 끄기]'
    StartupRun = '[시작등록 해제]'; StartupLink = '[시작 바로가기 제거]'; StartupTask = '[시작 작업 끄기]'
    EmptyRecycleBin = '[휴지통]'; ClearRecent = '[최근항목]'; ClearClipboard = '[클립보드]'
}

function Show-CleanupActions {
    param($Actions)
    if (-not $Actions.Count) { return }
    Write-Log ('정리 대상 {0}개' -f $Actions.Count) 'TITLE'
    foreach ($g in ($Actions | Group-Object Owner)) {
        Write-Host ''
        Write-Host ('  ■ {0}  ({1}개)' -f $g.Name, $g.Count) -ForegroundColor Cyan
        foreach ($a in $g.Group) {
            Write-Host ('    {0} {1}' -f $kindLabel[$a.Kind], $a.Detail) -ForegroundColor White
            Write-Host ('           {0}' -f $a.Path) -ForegroundColor DarkGray
        }
    }
    Write-Host ''
}

function Invoke-CleanupActions {
    param($Actions, $Counts)
    foreach ($a in ($Actions | Sort-Object @{ Expression = { Get-ActionOrder $_ } })) {
        try {
            if ($a.Kind -in @('EmptyRecycleBin', 'ClearRecent', 'ClearClipboard')) { Invoke-FilesAction -Action $a }
            elseif ($a.Kind -in @('StartupRun', 'DisableStartupRun', 'StartupLink', 'StartupTask')) { Invoke-StartupAction -Action $a }
            else { Invoke-CleanupAction -Action $a -BackupDir $BackupDir }
            Write-Log ('완료: {0} {1}' -f $kindLabel[$a.Kind], $a.Path) 'OK'
            $Counts.Ok++
        } catch {
            Write-Log ('실패: {0} {1} -> {2}' -f $kindLabel[$a.Kind], $a.Path, $_.Exception.Message) 'ERROR'
            $Counts.Fail++
        }
    }
}

# ---------------------------------------------------------------- 실행

$Profiles  = @(Get-TargetProfiles)
$Protected = @(Get-ProtectedPaths)

Write-Host ''
Write-Log '=============== 교육장 PC 클렌징 ===============' 'TITLE'
Write-Log ('정리 대상 계정: {0}  ({1})' -f $env:USERNAME, $env:USERPROFILE)
Write-Log ('로그 파일: ' + $LogFile)
Write-Host ''

Write-Host '  ※ 열려 있는 프로그램(엑셀, 크롬, VS Code, 터미널, 탐색기 창 등)은 즉시 강제 종료됩니다.' -ForegroundColor Yellow
Write-Host '    저장하지 않은 내용은 사라집니다.' -ForegroundColor Yellow
Write-Host ''

# ---- 0) 시작 전 기본 폴더 점검 (없으면 복구. 미리보기 모드는 기록만)
Write-Log '시작 전 Windows 기본 폴더 점검' 'TITLE'
Invoke-KnownFolderCheck -When '시작 전' -NoRepair:$Preview
Write-Host ''

# ---- 1) 미리보기에서는 전체 목록만 표시한다.
$procActions = @(Get-ProcessActions)
if ($Preview) {
    Write-Log '미리보기: 일반 실행 시 계정, 파일, 시작프로그램 정리와 검증을 마친 뒤 Claude Code를 업데이트합니다.'
    $actions = $procActions + @(Get-CleanupActions -ClaudeAccount) + @(Get-CleanupActions)
    Show-CleanupActions $actions
    Write-Log '미리보기 모드: 삭제, 업데이트, PC 종료를 실행하지 않았습니다.' 'WARN'
    return
}

# ---- 2) 프로그램 종료 (파일 잠금 해제)
if (Test-Path -LiteralPath $BackupDir) { Remove-PathSafe $BackupDir | Out-Null }
New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null

$counts = @{ Ok = 0; Fail = 0 }
Show-CleanupActions $procActions
if ($procActions.Count -gt 0) {
    Write-Log '열린 프로그램을 종료하는 중...' 'TITLE'
    foreach ($r in (Invoke-ProcessActions -Actions $procActions)) {
        if ($r.Ok) { Write-Log ('완료: {0} {1}' -f $kindLabel[$r.Action.Kind], $r.Action.Detail) 'OK'; $counts.Ok++ }
        else { Write-Log ('실패: {0} {1} -> {2}' -f $kindLabel[$r.Action.Kind], $r.Action.Detail, $r.Error) 'ERROR'; $counts.Fail++ }
    }
    Start-Sleep -Milliseconds 1500
}

# ---- 3) 업데이트가 사용하는 계정 파일은 먼저 정리하고 검증한다.
Write-Log 'Claude 계정 설정과 사용 기록을 정리하는 중입니다.' 'TITLE'
$accountActions = @(Get-CleanupActions -ClaudeAccount)
Show-CleanupActions $accountActions
Invoke-CleanupActions $accountActions $counts
$remain = @(Get-CleanupActions -ClaudeAccount -Quiet)
$accountChecked = $null -ne $remain   # 검사가 오류로 중단되면 $null 로 남는다

# ---- 4) 프로젝트, 파일 및 시작프로그램을 정리하고 다시 검사한다.
try {
    Write-Log '프로젝트와 나머지 정리 대상을 찾는 중입니다.' 'TITLE'
    $actions = @(Get-CleanupActions)
    Show-CleanupActions $actions
    Invoke-CleanupActions $actions $counts

    Write-Log '검증: 다시 검사하는 중...' 'TITLE'
    $remain += @(Get-CleanupActions -Quiet | Where-Object { $_.Kind -ne 'ClearClipboard' })

    Write-Log '정리 후 Windows 기본 폴더 점검' 'TITLE'
    Invoke-KnownFolderCheck -When '정리 후'
    $cleanupDone = $accountChecked
} catch {
    Write-Log ('정리 또는 검증 중단: ' + $_.Exception.Message) 'ERROR'
    Show-CleanupAlert -Message '정리 또는 검증이 중단되어 Claude Code 업데이트를 건너뛰었습니다. 로그를 확인해 주세요.' -Warning
    return
}

# ---- 5) 정리와 검증을 마친 뒤 Claude Code를 업데이트한다.
$update = Start-ClaudeCodeUpdate
$updateMessage = Complete-ClaudeCodeUpdate $update

# ---- 6) 정리와 업데이트 결과를 함께 표시한다.
Write-Host ''
Write-Log ('결과: 성공 {0} / 실패 {1}' -f $counts.Ok, $counts.Fail) 'TITLE'
if ($remain.Count -eq 0) {
    Write-Log '검증 통과: 남은 실습 파일/폴더, Claude Code 스킬/MCP/사용 기록이 없습니다.' 'OK'
    $alertMsg = '803호 정리가 완료되었습니다.'
    if ($counts.Fail -gt 0) { $alertMsg += ("`r`n(일부 작업 실패: {0}건)" -f $counts.Fail) }
} else {
    Write-Log ('검증: 아직 {0}개 항목이 남아 있습니다. (사용 중인 파일이거나 권한 문제)' -f $remain.Count) 'ERROR'
    foreach ($r in $remain) { Write-Log ('  남음: ' + $r.Path) 'ERROR' }
    Write-Log 'PC 를 재시작한 뒤 다시 실행해 보세요.' 'WARN'
    $alertMsg = ("803호 정리가 완료되었으나, 아직 {0}개 항목이 남아 있습니다.`r`nPC를 재시작한 뒤 다시 실행해 보세요." -f $remain.Count)
}

# ---- 7) 이상이 없을 때만 PC 를 끈다.
$blockers = @(Get-ShutdownBlockers -CleanupDone $cleanupDone -FailCount $counts.Fail -RemainCount $remain.Count -UpdateOk ([bool]$update.Ok) -UpdateMessage $updateMessage)
if ($blockers.Count -gt 0) {
    Write-Log ('이상이 있어 PC 를 끄지 않습니다: ' + ($blockers -join ' / ')) 'WARN'
    if ($update.Ok) { $alertMsg += "`r`n$updateMessage" }
    Show-CleanupAlert -Message "$alertMsg`r`n`r`n확인이 필요해 PC를 끄지 않았습니다.`r`n- $($blockers -join "`r`n- ")" -Warning
    return
}
$shutdown = $false
try {
    $shutdown = Show-ShutdownCountdown -Message "$alertMsg`r`n$updateMessage" -Seconds $ShutdownWaitSeconds
    if ($shutdown) { Write-Log '이상이 없어 PC 를 종료합니다.' 'OK' }
    else { Write-Log '사용자가 PC 종료를 취소했습니다.' 'WARN' }
} catch {
    Write-Log ('PC 종료 창 표시 실패: ' + $_.Exception.Message) 'ERROR'
    Show-CleanupAlert -Message "$alertMsg`r`n$updateMessage`r`n`r`nPC를 자동으로 끄지 못했습니다. 직접 종료해 주세요." -Warning
}
if ($shutdown) { exit $ShutdownExitCode }
