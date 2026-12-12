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
function Write-EnsureLog([string]$Msg) { Add-Content -Path (Join-Path $d 'ensure.log') -Value "$(Get-Date -Format s) $Msg" }

$cfg = $null
$cfgPath = Join-Path $d 'config.json'
if (Test-Path $cfgPath) { $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json }
$port = if ($cfg.port) { [int]$cfg.port } else { 7676 }
$hostName = if ($cfg.host -and $cfg.host -notin @('0.0.0.0', '::')) { $cfg.host } else { '127.0.0.1' }
$publicUrl = if ($cfg.publicBaseUrl) { $cfg.publicBaseUrl.TrimEnd('/') } else { $null }

# 找 devspace 與 cloudflared
# npm 全域安裝會同時產生 devspace（sh）與 devspace.cmd，只取一個可直接執行的
$dev = Get-Command devspace -CommandType Application | Where-Object { $_.Extension -in '.exe', '.cmd', '.bat' } |
  Select-Object -First 1 -ExpandProperty Source
$cf = $env:CLOUDFLARED_EXE
if (-not $cf) { $cf = (Get-Command cloudflared -CommandType Application).Source }
if (-not $cf) {
  $cf = @('C:\Program Files (x86)\cloudflared\cloudflared.exe', 'C:\Program Files\cloudflared\cloudflared.exe') |
    Where-Object { Test-Path $_ } | Select-Object -First 1
}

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
if (-not $localOk) { Start-Sleep -Seconds 3; $localOk = Test-UrlOk "http://${hostName}:$port/healthz" 6 }
if (-not $localOk) {
  $booting = $false
  $devProcs = Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*devspace*cli.js*serve*' }
  foreach ($p in $devProcs) {
    if (((Get-Date) - $p.CreationDate).TotalSeconds -lt 60) { $booting = $true } else { Stop-Process -Id $p.ProcessId -Force }
  }
  if (-not $booting) {
    # 只清掉佔用 port 的 devspace 行程；其他程式佔用就不動，記錄後放棄
    $blocked = $false
    foreach ($procId in @((Get-NetTCPConnection -LocalPort $port -State Listen).OwningProcess | Where-Object { $_ -gt 4 } | Select-Object -Unique)) {
      $cl = (Get-CimInstance Win32_Process -Filter "ProcessId=$procId").CommandLine
      if ($cl -like '*devspace*') { Stop-Process -Id $procId -Force; Start-Sleep -Milliseconds 500 }
      else { $blocked = $true; Write-EnsureLog "port $port 被非 devspace 行程 $procId 佔用，不重啟" }
    }
    if ($blocked) { exit 0 }
    Write-EnsureLog 'devspace 無回應，重新啟動'
    if ($env:DEVSPACE_CLI_JS -and (Get-Command node)) {
      try {
        Start-Process -FilePath (Get-Command node).Source -ArgumentList "`"$($env:DEVSPACE_CLI_JS)`"", 'serve' -WindowStyle Hidden -ErrorAction Stop `
          -RedirectStandardOutput "$d\devspace-start.log" -RedirectStandardError "$d\devspace-start.err.log"
      } catch { Write-EnsureLog "啟動 devspace 失敗：$($_.Exception.Message)" }
    } elseif ($dev) {
      try {
        Start-Process -FilePath $dev -ArgumentList 'serve' -WindowStyle Hidden -ErrorAction Stop `
          -RedirectStandardOutput "$d\devspace-start.log" -RedirectStandardError "$d\devspace-start.err.log"
      } catch { Write-EnsureLog "啟動 devspace 失敗：$($_.Exception.Message)" }
    } else {
      Write-EnsureLog '找不到 devspace 執行檔，無法重啟'
    }
  }
}

# 2. Cloudflare Tunnel：行程不存在，或本機正常但外網 /healthz 連兩次失敗就重啟
if ($cf) {
  $cfProc = Get-CimInstance Win32_Process -Filter "Name='cloudflared.exe'" | Where-Object { $_.CommandLine -like "*tunnel*run*$TunnelName*" }
  $cfService = Get-Service cloudflared
  $needRestart = $false
  if ($cfService -and $cfService.Status -eq 'Running') {
    # 已以 Windows 服務執行，不另外啟動
  } elseif (-not $cfProc) {
    $needRestart = $true
  } elseif ($localOk -and $publicUrl) {
    $age = ((Get-Date) - ($cfProc | Select-Object -First 1).CreationDate).TotalSeconds
    if ($age -ge 30) {
      $pubOk = Test-UrlOk "$publicUrl/healthz" 6
      if (-not $pubOk) { Start-Sleep -Seconds 3; $pubOk = Test-UrlOk "$publicUrl/healthz" 6 }
      if (-not $pubOk) { $needRestart = $true }
    }
  }
  if ($needRestart) {
    if ($cfProc) { $cfProc | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }; Start-Sleep -Seconds 1 }
    Write-EnsureLog "重啟 tunnel $TunnelName"
    Start-Process -FilePath $cf -ArgumentList 'tunnel', 'run', $TunnelName -WindowStyle Hidden `
      -RedirectStandardOutput "$d\cloudflared-local.log" -RedirectStandardError "$d\cloudflared-local.err.log"
  }
}
