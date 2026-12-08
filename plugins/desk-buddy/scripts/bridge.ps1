# Desk Buddy bridge for Windows (built-in Windows PowerShell 5.1, no installs).
# Keeps the board's COM port open (opening it can reset the board) and forwards
# words from the Claude Code hook sent to 127.0.0.1:47321.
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
Log 'bridge starting'

$port = $null
$pending = $null
$buf = ''
$nextTry = [DateTime]::MinValue

function Log-Board([string]$text) {
    $script:buf += $text
    while ($script:buf.Contains("`n")) {
        $i = $script:buf.IndexOf("`n")
        $line = $script:buf.Substring(0, $i).Trim()
        $script:buf = $script:buf.Substring($i + 1)
        if ($line) { Log "board: $line" }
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
                    Log-Board $p.ReadExisting()
                }
                $port = $p
                if ($pending) {
                    $port.Write("$pending`n"); Log "sent (queued): $pending"; $pending = $null
                }
                Log "connected $name"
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

    # Words from the hook.
    while ($listener.Pending()) {
        $client = $listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 1000
            $reader = New-Object System.IO.StreamReader $client.GetStream()
            $word = $reader.ReadLine()
            if ($word) {
                $word = $word.Trim()
                if ($word.Length -gt 20) { $word = $word.Substring(0, 20) }
            }
            if ($word) {
                if ($port) {
                    try { $port.Write("$word`n"); Log "sent: $word" }
                    catch { Drop-Port $_.Exception.Message; $pending = $word }
                } else {
                    $pending = $word; Log "queued (board not connected yet): $word"
                }
            }
        } catch {} finally { $client.Close() }
    }

    Start-Sleep -Milliseconds 50
}
