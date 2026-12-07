# DevSpace Windows 自癒腳本：檢查本機 DevSpace 與 Cloudflare Tunnel，掛了就重啟。
# 由 install-autostart.ps1 註冊的排程呼叫（登入、每 5 分鐘、網路連線事件）。
#
# 設定來源（皆可選）：
#   ~/.devspace/config.json 的 host / port / publicBaseUrl
#   $env:DEVSPACE_TUNNEL_NAME  Cloudflare tunnel 名稱（預設 devspace-local）
#   $env:CLOUDFLARED_EXE       cloudflared 路徑（預設從 PATH 或常見安裝位置找）
#   $env:DEVSPACE_CLI_JS       devspace 的 cli.js 路徑（預設用 PATH 上的 devspace）
param(
  [string]$TunnelName = $(if ($env:DEVSPACE_TUNNEL_NAME) { $env:DEVSPACE_TUNNEL_NAME } else { 'devspace-local' })
)
$ErrorActionPreference = 'SilentlyContinue'
$d = Join-Path $env:USERPROFILE '.devspace'

$cfg = $null
$cfgPath = Join-Path $d 'config.json'
if (Test-Path $cfgPath) { $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json }
$port = if ($cfg.port) { [int]$cfg.port } else { 7676 }
$hostName = if ($cfg.host) { $cfg.host } else { '127.0.0.1' }
$publicUrl = if ($cfg.publicBaseUrl) { $cfg.publicBaseUrl.TrimEnd('/') } else { $null }

# 找 devspace 與 cloudflared
$dev = (Get-Command devspace).Source
$cf = $env:CLOUDFLARED_EXE
if (-not $cf) { $cf = (Get-Command cloudflared).Source }
if (-not $cf) {
  $cf = @('C:\Program Files (x86)\cloudflared\cloudflared.exe', 'C:\Program Files\cloudflared\cloudflared.exe') |
    Where-Object { Test-Path $_ } | Select-Object -First 1
}

# 工具呼叫不標「破壞性」，減少用戶端逐次確認（視需要移除）
$env:DEVSPACE_TRUST_TOOL_CALLS = '1'
# 放行 ChatGPT 與 Gemini（Google 連接器）的 OAuth 重新導向網域；已自行設定時不覆蓋
if (-not $env:DEVSPACE_OAUTH_ALLOWED_REDIRECT_HOSTS) {
  $env:DEVSPACE_OAUTH_ALLOWED_REDIRECT_HOSTS = 'chatgpt.com,localhost,127.0.0.1,oauth-redirect.googleusercontent.com,oauth-redirect-sandbox.googleusercontent.com,oauth-redirect-test.googleusercontent.com'
}

function Test-UrlOk([string]$Url, [int]$TimeoutSec = 5) {
  try {
    $r = Invoke-WebRequest -Uri $Url -TimeoutSec $TimeoutSec -UseBasicParsing
    return ($r.StatusCode -eq 200)
  } catch { return $false }
}

# 1. 本機 DevSpace /healthz；卡死或未啟動就重啟（剛啟動 60 秒內視為暖機，不動）
$localOk = Test-UrlOk "http://${hostName}:$port/healthz" 4
if (-not $localOk) {
  $booting = $false
  $devProcs = Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*devspace*cli.js*serve*' }
  foreach ($p in $devProcs) {
    if (((Get-Date) - $p.CreationDate).TotalSeconds -lt 60) { $booting = $true } else { Stop-Process -Id $p.ProcessId -Force }
  }
  if (-not $booting) {
    $listen = (Get-NetTCPConnection -LocalPort $port -State Listen).OwningProcess
    if ($listen) { Stop-Process -Id $listen -Force; Start-Sleep -Milliseconds 500 }
    if ($env:DEVSPACE_CLI_JS -and (Get-Command node)) {
      Start-Process -FilePath (Get-Command node).Source -ArgumentList "`"$($env:DEVSPACE_CLI_JS)`"", 'serve' -WindowStyle Hidden `
        -RedirectStandardOutput "$d\devspace-start.log" -RedirectStandardError "$d\devspace-start.err.log"
    } elseif ($dev) {
      Start-Process -FilePath $dev -ArgumentList 'serve' -WindowStyle Hidden `
        -RedirectStandardOutput "$d\devspace-start.log" -RedirectStandardError "$d\devspace-start.err.log"
    }
  }
}

# 2. Cloudflare Tunnel：行程不存在，或本機正常但外網 /healthz 連兩次失敗就重啟
if ($cf) {
  $cfProc = Get-Process cloudflared
  $needRestart = $false
  if (-not $cfProc) {
    $needRestart = $true
  } elseif ($localOk -and $publicUrl) {
    $age = ((Get-Date) - ($cfProc | Select-Object -First 1).StartTime).TotalSeconds
    if ($age -ge 30) {
      $pubOk = Test-UrlOk "$publicUrl/healthz" 6
      if (-not $pubOk) { Start-Sleep -Seconds 3; $pubOk = Test-UrlOk "$publicUrl/healthz" 6 }
      if (-not $pubOk) { $needRestart = $true }
    }
  }
  if ($needRestart) {
    if ($cfProc) { Stop-Process -Name cloudflared -Force; Start-Sleep -Seconds 1 }
    Start-Process -FilePath $cf -ArgumentList 'tunnel', 'run', $TunnelName -WindowStyle Hidden `
      -RedirectStandardOutput "$d\cloudflared-local.log" -RedirectStandardError "$d\cloudflared-local.err.log"
  }
}
