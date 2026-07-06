# 一键恢复：解压 zip 到项目目录 → 提示设 OLLAMA_MODELS → compose up
#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Zip,
    [string]$Dest = "."
)

$ErrorActionPreference = "Stop"
Set-Location -Path (Split-Path -Parent $MyInvocation.MyCommand.Definition)

if (-not (Test-Path $Zip)) {
    throw "找不到备份包：$Zip"
}

Write-Host "[restore] 解压 $Zip → $Dest" -ForegroundColor Cyan
Expand-Archive -Path $Zip -DestinationPath $Dest -Force

$absDest = (Resolve-Path $Dest).Path
if (Test-Path "data\ollama") {
    Write-Host "[restore] 检测到 ollama 模型，请在宿主机设置后重启 Ollama（重开终端生效）：" -ForegroundColor Yellow
    Write-Host "    setx OLLAMA_MODELS `"$absDest\data\ollama`"" -ForegroundColor White
    Write-Host "    setx OLLAMA_KEEP_ALIVE 10m" -ForegroundColor White
    Write-Host "    setx OLLAMA_NUM_PARALLEL 1" -ForegroundColor White
    Write-Host "    然后从系统托盘退出 Ollama 并重新启动。" -ForegroundColor White
} else {
    Write-Host "[restore] 未含 ollama 模型，需新机重新拉取（见 MIGRATION.md）。" -ForegroundColor Yellow
}

Write-Host "[restore] 启动服务…" -ForegroundColor Cyan
docker compose up -d

Write-Host "[restore] 完成。访问 Karakeep :3000 / AnythingLLM :3001 / Orchestrator :8000" -ForegroundColor Green
