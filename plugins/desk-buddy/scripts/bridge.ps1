# Desk Buddy bridge for Windows (built-in Windows PowerShell 5.1, no installs).
# Keeps the board's COM port open (opening it can reset the board) and forwards
# words from the Claude Code hook sent to 127.0.0.1:47321.
#
# Talk to Claude: press and hold the buddy's puck, talk, let go. The bridge records the
# microphone (Windows' built-in winmm recorder), turns it into text (Windows'
# built-in System.Speech) and types it into the Claude Code chat you used last,
# which it brings to the front.
$ErrorActionPreference = 'Stop'
$Dir = Join-Path $env:USERPROFILE '.claude\desk-buddy'
New-Item -ItemType Directory -Force -Path $Dir | Out-Null
$LogPath = Join-Path $Dir 'bridge.log'
$TcpPort = 47321
$BootWait = 3

function Log([string]$msg) {
    try {
        if ((Test-Path $LogPath) -and (Get-Item $LogPath).Length -gt 500KB) {
            Move-Item -Force $LogPath "$LogPath.1"
        }
        Add-Content -Path $LogPath -Value ("{0} {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg)
    } catch {}
}

function Find-Port {
    if ($env:DESK_BUDDY_PORT) { return $env:DESK_BUDDY_PORT }
    # The board's USB-serial chip: WCH CH343 (VID 1A86, PID 55D3); also accept other WCH/ESP chips.
    $ids = 'VID_1A86&PID_55D3', 'VID_1A86&PID_7523', 'VID_1A86&PID_55D4', 'VID_303A'
    $devs = Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '\((COM\d+)\)' }
    foreach ($id in $ids) {
        foreach ($d in $devs) {
            if ($d.PNPDeviceID -like "*$id*" -and $d.Name -match '\((COM\d+)\)') { return $Matches[1] }
        }
    }
    return $null
}

function Open-Board([string]$name) {
    $p = New-Object System.IO.Ports.SerialPort $name, 115200, 'None', 8, 'One'
    $p.Handshake = 'None'
    # Keep DTR and RTS deasserted so the ESP32 auto-reset circuit leaves the board running.
    $p.DtrEnable = $false
    $p.RtsEnable = $false
    $p.ReadTimeout = 200
    $p.WriteTimeout = 500
    $p.Open()
    return $p
}

# Single instance: if the TCP port is taken, another bridge is already running.
$listener = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback), $TcpPort
try { $listener.Start() } catch { exit 0 }
Set-Content -Path (Join-Path $Dir 'bridge.where') -Value ($PSScriptRoot -replace '\\', '/')
Log "bridge starting ($PSScriptRoot)"

$port = $null
$pending = $null
$buf = ''
$nextTry = [DateTime]::MinValue

# The board has no clock: tell it the time (nightcap, morning coffee) and the season (hats).
$BirthdayFile = Join-Path $Dir 'birthday'    # optional: one line, MM-DD
$ThemeFile = Join-Path $Dir 'theme'          # optional: force one theme, e.g. "summer" or "none"
$Themes = @('none', 'winter', 'spring', 'summer', 'fall', 'xmas', 'newyear', 'bday', 'valentine', 'halloween')
$nextClock = [DateTime]::MaxValue
function Read-Small([string]$path) {
    try { return (Get-Content -Raw $path -ErrorAction Stop).Trim().ToLower() } catch { return '' }
}
function Get-Season([DateTime]$now) {
    $forced = Read-Small $ThemeFile
    if ($Themes -contains $forced) { return $forced }
    $m = $now.Month; $d = $now.Day
    if ((Read-Small $BirthdayFile) -eq $now.ToString('MM-dd')) { return 'bday' }
    if (($m -eq 12 -and $d -eq 31) -or ($m -eq 1 -and $d -eq 1)) { return 'newyear' }
    if ($m -eq 12) { return 'xmas' }
    if ($m -eq 10 -and $d -ge 24) { return 'halloween' }
    if ($m -eq 2 -and $d -ge 10 -and $d -le 14) { return 'valentine' }
    if ($m -le 2) { return 'winter' }
    if ($m -le 5) { return 'spring' }
    if ($m -le 8) { return 'summer' }
    return 'fall'
}
function Send-Clock {
    if (-not $script:port) { return }
    $now = [DateTime]::Now
    Send-Word ("clock {0}`nseason {1}" -f $now.ToString('HHmm'), (Get-Season $now))
}

function Send-Word([string]$word) {
    if ($script:port) {
        try { $script:port.Write("$word`n"); Log "sent: $word" }
        catch { Drop-Port $_.Exception.Message; $script:pending = $word }
    } else {
        $script:pending = $word; Log "queued (board not connected yet): $word"
    }
}

# ---------------------------------------------------------------- talk to Claude

$WavPath = Join-Path $Dir 'voice.wav'
$TargetFile = Join-Path $Dir 'last-chat'
$MinHold = 0.35                                 # shorter presses are taps: ignored

$voiceOk = $true
try {
    Add-Type -AssemblyName System.Speech
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class DeskBuddyWin {
    [DllImport("winmm.dll", CharSet = CharSet.Unicode)]
    static extern int mciSendStringW(string cmd, StringBuilder ret, int len, IntPtr hwnd);
    public static int Mci(string cmd) { return mciSendStringW(cmd, null, 0, IntPtr.Zero); }

    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);

    // Windows only lets the app you're using pick the front window; tapping Alt first
    // makes this background helper count as "in use" for a moment.
    public static bool Focus(IntPtr h) {
        if (IsIconic(h)) ShowWindow(h, 9);
        keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero);
        SetForegroundWindow(h);
        for (int i = 0; i < 30 && GetForegroundWindow() != h; i++) System.Threading.Thread.Sleep(50);
        return GetForegroundWindow() == h;
    }
}
'@
    $synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
} catch {
    $voiceOk = $false; Log "voice unavailable: $($_.Exception.Message)"
}

$recognizer = $null
$recording = $false
$pressedAt = [DateTime]::MinValue
$targetSid = $null                              # the Claude Code chat used last...
$targetHwnd = [IntPtr]::Zero                    # ...and the window it lives in
try {
    $saved = (Get-Content $TargetFile -ErrorAction Stop) -split ' '
    $targetSid = $saved[0]; $targetHwnd = [IntPtr][long]$saved[1]
} catch {}

function Say([string]$text) {
    if (-not $voiceOk) { return }
    try { $synth.SpeakAsyncCancelAll(); if ($text) { [void]$synth.SpeakAsync($text) } } catch {}
}

function Hook-Event([string]$word, [string]$sid) {
    if ($word -eq 'sleep') {                    # that chat closed
        if ($sid -eq $script:targetSid) { $script:targetSid = $null; Remove-Item $TargetFile -ErrorAction SilentlyContinue }
        return
    }
    $changed = $sid -ne $script:targetSid
    $script:targetSid = $sid
    if (($word -eq 'think' -or $word -eq 'idle') -and $voiceOk) {
        # You just sent a message / opened a chat, so its window is in front: remember it.
        $h = [DeskBuddyWin]::GetForegroundWindow()
        if ($h -ne [IntPtr]::Zero) { $changed = $changed -or ($h -ne $script:targetHwnd); $script:targetHwnd = $h }
    }
    if ($changed) {
        Log "chat in use: $($sid.Substring(0, [Math]::Min(8, $sid.Length))) (window $($script:targetHwnd))"
        try { Set-Content -Path $TargetFile -Value "$sid $([long]$script:targetHwnd)" } catch {}
    }
}

function Get-Recognizer {
    if ($script:recognizer) { return $script:recognizer }
    $all = [System.Speech.Recognition.SpeechRecognitionEngine]::InstalledRecognizers()
    $info = $all | Where-Object { $_.Culture.Name -eq [Globalization.CultureInfo]::CurrentUICulture.Name } | Select-Object -First 1
    if (-not $info) { $info = $all | Where-Object { $_.Culture.Name -like 'en-*' } | Select-Object -First 1 }
    if (-not $info) { $info = $all | Select-Object -First 1 }
    if (-not $info) { return $null }
    $r = New-Object System.Speech.Recognition.SpeechRecognitionEngine $info
    $r.LoadGrammar((New-Object System.Speech.Recognition.DictationGrammar))
    $script:recognizer = $r
    return $r
}

function Transcribe {
    $r = Get-Recognizer
    if (-not $r) { Log 'no Windows speech recognizer installed'; return $null }
    $parts = @()
    try {
        $r.SetInputToWaveFile($WavPath)
        while ($true) {
            $res = $r.Recognize()
            if (-not $res) { break }
            if ($res.Text) { $parts += $res.Text }
        }
    } catch { Log "transcribe failed: $($_.Exception.Message)" }
    finally { try { $r.SetInputToNull() } catch {} }
    return ($parts -join ' ').Trim()
}

function Type-IntoChat([string]$text) {
    if (-not $script:targetSid -or $script:targetHwnd -eq [IntPtr]::Zero -or -not [DeskBuddyWin]::IsWindow($script:targetHwnd)) {
        Send-Word 'ask'; Say 'Open Claude Code and send a message first, then press the puck and talk.'; return
    }
    if (-not [DeskBuddyWin]::Focus($script:targetHwnd)) {
        Log 'could not focus chat window'; Send-Word 'ask'; Say "I couldn't get to your Claude chat."; return
    }
    Start-Sleep -Milliseconds 150
    # Paste (faster and layout-proof compared to typing), press Enter, put the clipboard back.
    $old = $null; try { if ([Windows.Forms.Clipboard]::ContainsText()) { $old = [Windows.Forms.Clipboard]::GetText() } } catch {}
    [Windows.Forms.Clipboard]::SetText($text)
    [Windows.Forms.SendKeys]::SendWait('^v')
    Start-Sleep -Milliseconds 350
    [Windows.Forms.SendKeys]::SendWait('{ENTER}')
    Start-Sleep -Milliseconds 500
    try { if ($old) { [Windows.Forms.Clipboard]::SetText($old) } } catch {}
    Log "typed into chat $script:targetSid"
}

function Button-Down {
    if (-not $voiceOk) { return }
    $script:pressedAt = [DateTime]::Now
    [void][DeskBuddyWin]::Mci('close dbrec')
    $rc = [DeskBuddyWin]::Mci('open new type waveaudio alias dbrec')
    if ($rc -eq 0) {
        [void][DeskBuddyWin]::Mci('set dbrec bitspersample 16 channels 1 samplespersec 16000 bytespersec 32000 alignment 2')
        $rc = [DeskBuddyWin]::Mci('record dbrec')
    }
    $script:recording = ($rc -eq 0)
    if ($script:recording) { Log 'listening' } else { Log "microphone error $rc"; Say "Sorry, I can't hear you. Check that a microphone is connected." }
}

function Button-Up {
    if (-not $script:recording) { return }
    $script:recording = $false
    $held = ([DateTime]::Now - $script:pressedAt).TotalSeconds
    if ($held -lt $MinHold) { [void][DeskBuddyWin]::Mci('close dbrec'); return }   # a tap, not a question
    Start-Sleep -Milliseconds 250               # don't clip the last word
    [void][DeskBuddyWin]::Mci('stop dbrec')
    Remove-Item $WavPath -ErrorAction SilentlyContinue
    [void][DeskBuddyWin]::Mci("save dbrec `"$WavPath`"")
    [void][DeskBuddyWin]::Mci('close dbrec')
    $text = Transcribe
    if ($null -eq $text) { Send-Word 'ask'; Say "Speech recognition isn't installed. Add English speech in Windows Settings, Time and language, Speech."; return }
    $text = ($text -replace '\s+', ' ').Trim()
    Log "heard: $text"
    if (-not $text) { Send-Word 'idle'; return }
    Type-IntoChat $text
}

# ---------------------------------------------------------------- main loop

function Log-Board([string]$text) {
    $script:buf += $text
    while ($script:buf.Contains("`n")) {
        $i = $script:buf.IndexOf("`n")
        $line = $script:buf.Substring(0, $i).Trim()
        $script:buf = $script:buf.Substring($i + 1)
        if ($line) {
            Log "board: $line"
            try {
                if ($line -eq 'button: down') { Button-Down }
                elseif ($line -eq 'button: up') { Button-Up }
            } catch { Log "voice error: $($_.Exception.Message)" }
        }
    }
}

function Drop-Port([string]$why) {
    Log "disconnected: $why"
    try { $script:port.Close() } catch {}
    $script:port = $null
    $script:buf = ''
}

while ($true) {
    # Connect (or reconnect) to the board.
    if (-not $port -and [DateTime]::Now -ge $nextTry) {
        $nextTry = [DateTime]::Now.AddSeconds(2)
        $name = Find-Port
        if ($name) {
            try {
                $p = Open-Board $name
                Log "opened $name - waiting for boot"
                $end = [DateTime]::Now.AddSeconds($BootWait)
                while ([DateTime]::Now -lt $end) {
                    Start-Sleep -Milliseconds 200
                    [void]$p.ReadExisting()             # boot chatter, not button presses
                }
                $port = $p
                if ($pending) {
                    $port.Write("$pending`n"); Log "sent (queued): $pending"; $pending = $null
                }
                Log "connected $name"
                Send-Clock
                $nextClock = [DateTime]::Now.AddMinutes(5)
            } catch {
                Log "open failed: $($_.Exception.Message)"
                try { $p.Close() } catch {}
            }
        }
    }

    # Board output.
    if ($port) {
        try {
            if (-not $port.IsOpen) { throw 'port closed' }
            $data = $port.ReadExisting()
            if ($data) { Log-Board $data }
        } catch { Drop-Port $_.Exception.Message }
    }

    if ($port -and [DateTime]::Now -ge $nextClock) { Send-Clock; $nextClock = [DateTime]::Now.AddMinutes(5) }

    # Words from the hook.
    while ($listener.Pending()) {
        $client = $listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 1000
            $reader = New-Object System.IO.StreamReader $client.GetStream()
            # "<word>" or "<word> <session_id> <app>" from the Claude Code hook
            $parts = @(([string]$reader.ReadLine()).Trim() -split '\s+' | Where-Object { $_ })
            if ($parts.Count -gt 0) {
                if ($parts[0] -cnotmatch '^[a-z]{1,10}(:[a-z]{1,10})?$') { continue }
                # "work:search" goes to the board as two lines: old firmware just shows
                # "work" and ignores "search"; new firmware shows the magnifying glass.
                if ($parts[0] -eq 'theme') { Send-Clock; continue }   # theme file changed: re-send it now
                $words = $parts[0] -split ':'
                $word = $words[0]
                Send-Word ($words -join "`n")
                if ($parts.Count -gt 1 -and $parts[1] -match '^[A-Za-z0-9-]{8,64}$') {
                    try { Hook-Event $word $parts[1] } catch { Log "voice error: $($_.Exception.Message)" }
                }
            }
        } catch {} finally { $client.Close() }
    }

    Start-Sleep -Milliseconds 50
}
