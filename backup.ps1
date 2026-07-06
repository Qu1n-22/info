# 一键备份/迁移：停服务 → 打包 data+inbox+配置 → 起服务
# 停服务保证 SQLite/Meilisearch/LanceDB 索引一致性，防拷到写一半。
#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$OutDir = ".",
    [string]$Project = "info"
)

$ErrorActionPreference = "Stop"
# 切到脚本所在目录（项目根）
Set-Location -Path (Split-Path -Parent $MyInvocation.MyCommand.Definition)

$stamp = Get-Date -Format "yyyyMMdd-HHmm"
$zip = Join-Path $OutDir "backup_$Project`_$stamp.zip"

Write-Host "[backup] 停止服务（保证一致性）…" -ForegroundColor Cyan
docker compose down

# 需打包的目标（存在才打）
$targets = @("data", "inbox", ".env", ".env.example", "docker-compose.yml", "orchestrator", "scripts", "MIGRATION.md")
$existing = $targets | Where-Object { Test-Path $_ }

if (Test-Path "data\ollama") {
    $gb = [math]::Round((Get-ChildItem -Recurse "data\ollama" -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum / 1GB, 1)
    Write-Host "[backup] 注意：data\ollama 含模型 ~${gb}GB，打包较慢（迁移零重下）。" -ForegroundColor Yellow
    Write-Host "       若不需备份模型，可临时移走 data\ollama 后重跑。" -ForegroundColor Yellow
}

Write-Host "[backup] 打包 → $zip" -ForegroundColor Cyan
Compress-Archive -Path $existing -DestinationPath $zip -Force

Write-Host "[backup] 重启服务…" -ForegroundColor Cyan
docker compose up -d

Write-Host "[backup] 完成 → $zip" -ForegroundColor Green
Write-Host "       迁移到新机：拷该 zip + restore.ps1，在新机运行 restore.ps1" -ForegroundColor Green
