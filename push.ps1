#Requires -Version 7.0
<#
=====================================================================
  一键推送到 GitHub
=====================================================================
  双击 "一键推送.cmd" 运行，或：
    pwsh -File .\push.ps1
    pwsh -File .\push.ps1 -Message "自定义提交信息"

  做的事：git add -A -> 有变更就提交 -> 直连推送到 origin
  不弹任何确认。
=====================================================================
#>
param(
    [string]$Message
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

Set-Location -LiteralPath $PSScriptRoot

if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot '.git'))) {
    Write-Host "[x] 这里不是 git 仓库：$PSScriptRoot" -ForegroundColor Red
    exit 1
}

# 直连推送：绕开本机 git 全局代理，否则 schannel 握手会失败
$env:GIT_TERMINAL_PROMPT = '0'
$env:NO_PROXY = 'github.com,api.github.com,objects.githubusercontent.com,raw.githubusercontent.com'

if ([string]::IsNullOrWhiteSpace($Message)) {
    $Message = 'update: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
}

Write-Host '[*] 暂存变更...' -ForegroundColor Cyan
git add -A

$staged = @(git status --porcelain | Where-Object { $_ })
if ($staged.Count -eq 0) {
    Write-Host '[i] 没有文件变更，跳过提交。' -ForegroundColor Gray
} else {
    Write-Host "[*] 提交：$Message" -ForegroundColor Cyan
    git commit -m $Message | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host '[x] 提交失败。' -ForegroundColor Red
        exit 1
    }
    Write-Host ("[+] 已提交 {0}" -f (git rev-parse --short HEAD)) -ForegroundColor Green
}

Write-Host '[*] 推送到 GitHub...' -ForegroundColor Cyan
git -c http.proxy= -c https.proxy= push -u origin HEAD
if ($LASTEXITCODE -ne 0) {
    Write-Host '[x] 推送失败。' -ForegroundColor Red
    exit 1
}

$url    = (git remote get-url origin) -replace '\.git$', ''
$branch = git rev-parse --abbrev-ref HEAD
$hash   = git rev-parse --short HEAD

Write-Host ''
Write-Host '[+] 推送成功' -ForegroundColor Green
Write-Host "    仓库：$url"
Write-Host "    分支：$branch"
Write-Host "    提交：$hash"
