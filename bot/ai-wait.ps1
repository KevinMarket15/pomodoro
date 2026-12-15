# 等 AI 提醒：Claude Code 的 hook 腳本（UserPromptSubmit / Stop / Notification）
# 安裝位置：%USERPROFILE%\.claude\hooks\ai-wait.ps1（這份是儲存庫裡的備份，改了要複製過去）
# 設定檔：%USERPROFILE%\.claude\ai-wait.json  {"url":"https://...workers.dev","token":"..."}（密碼，不放進儲存庫）
# 做兩件事：
#   1. 寫 %USERPROFILE%\SlugcatPomodoro\ai-wait.json，蛞蝓貓桌寵監看它（跳出來、響提醒音）
#      （不能放 %LOCALAPPDATA%：Claude 桌面版是隔離的 App，從它執行的 hook 寫進那裡會被轉到 Claude 自己的資料夾，桌寵看不到）
#   2. 通知 Telegram 機器人的 /ai（它判斷是不是專注中、送訊息、3 分鐘後再提醒）
# 注意：Windows PowerShell 5.1 讀沒有 BOM 的檔案會把中文弄亂，這個檔案要存成 UTF-8 with BOM，程式裡的字串只用英文。
$ErrorActionPreference = 'Stop'
try {
    [Console]::InputEncoding = [Text.Encoding]::UTF8
    $raw = [Console]::In.ReadToEnd()
    $in = $raw | ConvertFrom-Json
} catch { exit 0 }

$name = [string]$in.hook_event_name
$event = $null
if ($name -eq 'UserPromptSubmit') { $event = 'submit' }
elseif ($name -eq 'Stop') { $event = 'done' }
elseif ($name -eq 'Notification') {
    # 「等你輸入很久了」的通知和做完的提醒重複，不算；其他（要你允許、問你問題）才算
    $type = [string]$in.notification_type
    $msg = [string]$in.message
    if ($type -eq 'idle_prompt' -or $msg -match 'waiting for your input') { exit 0 }
    $event = 'ask'
}
if (-not $event) { exit 0 }

$sid = [string]$in.session_id
if (-not $sid) { exit 0 }
$title = ''
if ($in.cwd) { try { $title = Split-Path -Leaf ([string]$in.cwd) } catch {} }
$now = [long]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())

# 1. 給蛞蝓貓的狀態檔：sessions 記每個對話最後一次送出的時間，last 是這次的事件
$dir = Join-Path $env:USERPROFILE 'SlugcatPomodoro'
$file = Join-Path $dir 'ai-wait.json'
$utf8 = New-Object Text.UTF8Encoding($false)
for ($try = 0; $try -lt 5; $try++) {
    try {
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $sessions = @{}
        if (Test-Path $file) {
            try {
                $old = [IO.File]::ReadAllText($file, $utf8) | ConvertFrom-Json
                if ($old.sessions) {
                    foreach ($p in $old.sessions.PSObject.Properties) {
                        if ($now - [long]$p.Value -lt 86400000) { $sessions[$p.Name] = [long]$p.Value }
                    }
                }
            } catch {}
        }
        $sub = 0
        if ($sessions.ContainsKey($sid)) { $sub = $sessions[$sid] }
        if ($event -eq 'submit') { $sessions[$sid] = $now; $sub = $now }
        $waited = 0
        if ($sub -gt 0) { $waited = $now - $sub }
        $out = @{ sessions = $sessions; last = @{ event = $event; session = $sid; title = $title; at = $now; waited = $waited; known = ($sub -gt 0) } }
        $tmp = "$file.$PID.tmp"
        [IO.File]::WriteAllText($tmp, ($out | ConvertTo-Json -Depth 4 -Compress), $utf8)
        Move-Item -Path $tmp -Destination $file -Force
        break
    } catch { Start-Sleep -Milliseconds 100 }
}

# 2. 通知機器人
$conf = Join-Path $env:USERPROFILE '.claude\ai-wait.json'
if (Test-Path $conf) {
    try {
        $c = [IO.File]::ReadAllText($conf, $utf8) | ConvertFrom-Json
        if ($c.url -and $c.token) {
            $body = @{ event = $event; session = $sid; title = $title } | ConvertTo-Json -Compress
            Invoke-RestMethod -Method Post -Uri ($c.url.TrimEnd('/') + '/ai') -TimeoutSec 10 `
                -Headers @{ Authorization = "Bearer $($c.token)" } -ContentType 'application/json; charset=utf-8' `
                -Body ([Text.Encoding]::UTF8.GetBytes($body)) | Out-Null
        }
    } catch {}
}
exit 0
