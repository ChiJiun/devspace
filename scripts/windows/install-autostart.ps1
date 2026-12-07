# 註冊（或更新）Windows 排程 DevSpace-Local-Ensure：
#   登入時、每 5 分鐘、網路連線事件（NetworkProfile 10000，延遲 20 秒）都跑 start-local-hidden.vbs。
# 用法：powershell -ExecutionPolicy Bypass -File .\install-autostart.ps1 [-TaskName DevSpace-Local-Ensure]
# 以目前使用者的登入工作階段執行，不需要密碼；取消請用 Unregister-ScheduledTask。
param([string]$TaskName = 'DevSpace-Local-Ensure')
$vbsPath = Join-Path $PSScriptRoot 'start-local-hidden.vbs'
if (-not (Test-Path $vbsPath)) { throw "找不到 $vbsPath" }
$vbs = [System.Security.SecurityElement]::Escape($vbsPath)
$user = [System.Security.SecurityElement]::Escape([Security.Principal.WindowsIdentity]::GetCurrent().Name)
$start = (Get-Date).ToString('s')
$subscription = [System.Security.SecurityElement]::Escape(@'
<QueryList><Query Id="0" Path="Microsoft-Windows-NetworkProfile/Operational"><Select Path="Microsoft-Windows-NetworkProfile/Operational">*[System[Provider[@Name='Microsoft-Windows-NetworkProfile'] and EventID=10000]]</Select></Query></QueryList>
'@.Trim())
$xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <Triggers>
    <LogonTrigger><Enabled>true</Enabled><UserId>$user</UserId></LogonTrigger>
    <TimeTrigger><StartBoundary>$start</StartBoundary><Enabled>true</Enabled><Repetition><Interval>PT5M</Interval></Repetition></TimeTrigger>
    <EventTrigger><Enabled>true</Enabled><Delay>PT20S</Delay><Subscription>$subscription</Subscription></EventTrigger>
  </Triggers>
  <Principals><Principal id="Author"><UserId>$user</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <Enabled>true</Enabled>
  </Settings>
  <Actions Context="Author"><Exec><Command>wscript.exe</Command><Arguments>"$vbs"</Arguments></Exec></Actions>
</Task>
"@
Register-ScheduledTask -TaskName $TaskName -Xml $xml -Force | Out-Null
Get-ScheduledTask $TaskName | Select-Object TaskName, State
