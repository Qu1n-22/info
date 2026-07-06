# 迁移指南（Windows → Windows）

所有状态收拢在项目根 `D:\Xidonglao\info\`（`data/` + `inbox/` + 配置）。
**迁移 = 停服务 → 拷文件夹 → 新机起服务。** 模型随 `data/ollama` 一起走，零重下。

---

## 老机器：备份

```powershell
.\backup.ps1
# = docker compose down → 打包 data+inbox+配置 → docker compose up -d
# 产物：backup_info_<时间戳>.zip
```

或手动：`docker compose down`，然后拷整个 `D:\Xidonglao\info\`。

---

## 新机器：恢复

### 1. 装基础软件

- **Docker Desktop**（含 Compose v2）
- **NVIDIA 驱动**（GPU 推理需要；纯 CPU 也能跑但慢）
- **Ollama（Windows 版）**：https://ollama.com

### 2. 拷项目

把 `backup_info_*.zip` + `restore.ps1` 放到新机目标目录（如 `D:\Xidonglao\info\`），运行：

```powershell
.\restore.ps1 -Zip .\backup_info_<时间戳>.zip
```

`restore.ps1` 会解压、提示设 `OLLAMA_MODELS`、`docker compose up -d`。

### 3. 设宿主机 Ollama 环境变量（关键，否则模型落默认 C 盘）

```powershell
setx OLLAMA_MODELS "D:\Xidonglao\info\data\ollama"
setx OLLAMA_KEEP_ALIVE 10m
setx OLLAMA_NUM_PARALLEL 1
```

或直接跑 `scripts\setup-ollama.ps1`（自动 setx + 建目录）。

然后**从系统托盘退出 Ollama 并重新启动**（重开终端也行）让环境变量生效。

### 4. 模型

- 备份已含 `data\ollama` → **零重下**，直接可用。
- 若未含（用 `-SkipOllamaModels` 或手动排除）→ 重新拉：
  ```powershell
  ollama pull qwen2.5:7b-instruct
  ollama pull bge-m3
  ```

### 5. 起服务

```powershell
docker compose up -d
```

验证：
- Karakeep Web → http://localhost:3000
- AnythingLLM Web → http://localhost:3001
- Orchestrator 健康 → http://localhost:8000/health（应返回 `{"status":"ok"}`）
- Ollama 模型 → `curl http://localhost:11434/api/tags`

---

## 首次部署（非迁移）

同「新机器」步骤，但跳过 restore，改为：

1. 复制 `.env.example` → `.env`，生成两个密钥：
   ```powershell
   # PowerShell 生成随机串（近似 openssl rand -base64 36）
   -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 36 | ForEach-Object {[char]$_})
   ```
   填入 `NEXTAUTH_SECRET` 和 `MEILI_MASTER_KEY`。
2. 在 Karakeep Web → 设置 → API Keys 生成一个 key，填入 `.env` 的 `KARAKEEP_API_KEY`。
3. `scripts\setup-ollama.ps1`（或 `-PullModels` 自动拉模型）。
4. `docker compose up -d`。

---

## 硬件兼容性（3070 8G ↔ 1080Ti 11G）

| 项 | 结论 |
|---|---|
| GGUF 模型跨 GPU 架构 | ✅ 与显卡架构无关，直接拷可用，不用重下 |
| 1080Ti 11G 显存 | ✅ 比 3070 8G 更宽松 |
| Pascal 无 Tensor Core | ⚠️ 生成速度略慢（~30–50%），但异步/偶发/串行场景**无感** |
| 16G 内存 | ✅ 够（容器 + 系统） |

> 参考：[Ollama Windows 模型目录 / OLLAMA_MODELS](https://docs.karakeep.app/configuration)、[Karakeep API](https://docs.karakeep.app/api/karakeep-api/)。
