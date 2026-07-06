# 宿主机 Ollama 就绪脚本（Ollama 跑在 Windows 宿主机，不入 compose）
# - 设 OLLAMA_MODELS 指向项目内 data\ollama（模型随文件夹迁移）
# - 设按需加载调优（KEEP_ALIVE / NUM_PARALLEL）
# - 模型由用户自行下载/拖入 data\ollama（见 MIGRATION.md）；-PullModels 则自动拉默认两个
#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$PullModels
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Definition)
$modelsDir = Join-Path $root "data\ollama"

Write-Host "[ollama] 模型目录: $modelsDir" -ForegroundColor Cyan
if (-not (Test-Path $modelsDir)) {
    New-Item -ItemType Directory -Force $modelsDir | Out-Null
}

# 1. 环境变量（setx 写入用户环境，需重开终端或重启 Ollama 生效）
Write-Host "[ollama] 设置环境变量（重开终端或重启 Ollama 生效）…" -ForegroundColor Cyan
setx OLLAMA_MODELS $modelsDir | Out-Null
setx OLLAMA_KEEP_ALIVE "10m" | Out-Null
setx OLLAMA_NUM_PARALLEL "1" | Out-Null

# 2. 检查 ollama 是否已装
$ollama = Get-Command ollama -ErrorAction SilentlyContinue
if (-not $ollama) {
    Write-Host "[ollama] 未检测到 ollama。请先从 https://ollama.com 下载安装 Windows 版，再重跑本脚本。" -ForegroundColor Yellow
    return
}

# 3. 模型
if ($PullModels) {
    Write-Host "[ollama] 拉取默认模型（qwen2.5:7b-instruct + bge-m3）…" -ForegroundColor Cyan
    ollama pull qwen2.5:7b-instruct
    ollama pull bge-m3
} else {
    Write-Host "[ollama] 模型由用户自行下载。两种方式：" -ForegroundColor Cyan
    Write-Host "    A) 命令行: ollama pull qwen2.5:7b-instruct  和  ollama pull bge-m3" -ForegroundColor White
    Write-Host "    B) 直接把已有模型文件拖入: $modelsDir" -ForegroundColor White
}

Write-Host "[ollama] 完成。请从系统托盘退出 Ollama 并重新启动以加载 OLLAMA_MODELS。" -ForegroundColor Green
Write-Host "        验证: curl http://localhost:11434/api/tags" -ForegroundColor Green
