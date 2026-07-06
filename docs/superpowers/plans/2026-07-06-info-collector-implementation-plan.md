# 信息收集整理汇总系统 · 实现计划（Implementation Plan）

- **日期**：2026-07-06
- **对应 Spec**：[2026-07-06-info-collector-design.md](../specs/2026-07-06-info-collector-design.md)
- **部署目标**：单机本地（Windows 11 + RTX 3070 8G），单用户
- **方法论**：TDD（每个任务先写测试再实现），分阶段里程碑，每阶段产出可运行、可验收的软件
- **状态**：待用户确认后执行

---

## 0. 计划回顾说明（对话遗漏检查结果）

对上一轮完整对话逐条核对，与 Spec 对齐，**无实质遗漏**。确认要点：

- ✅ 路线③组合（Karakeep + AnythingLLM + 自建 Orchestrator + Ollama）
- ✅ LLM/Embedding 双抽象、Ollama 本地、按需加载（`OLLAMA_KEEP_ALIVE=10m` / `NUM_PARALLEL=1`）
- ✅ 数据归属 Karakeep，Orchestrator 独立 SQLite 外键扩展（7 张表）
- ✅ Diff Module 一等公民（archive / ask / summary_only 三策略）+ file_versions + change_log
- ✅ Inbox 文件夹（零上传、定时扫描、批量友好、不实时监控）
- ✅ Extractor Module 一等公民（LLM 结构化输出，模板化批量，预留 PAW）
- ✅ Classifier 可替换模块（预留 PAW）
- ✅ 触发器全可独立开关，是"启动检查"非"开机检查"
- ✅ v1 不做：通知、topic_stream(b 类)

**补充确认（本轮核实）**：Karakeep 提供官方 REST API（`/api/v1/bookmarks`，Bearer API Key 鉴权，游标分页轮询新条目，notes 即 text 类型 bookmark，独立 tag/list 端点）。Orchestrator 的「只读拉取 + push 笔记回写 + 待定标签」设计全部可落地。参考：[Karakeep API 文档](https://docs.karakeep.app/api/karakeep-api/)。

**唯一需在执行时向用户确认的开放项**（不阻塞计划，实现时以 AskUserQuestion 收口）：
1. `qwen2.5:7b` vs `glm-4-9b` 具体模型 tag（两者都满足，默认 `qwen2.5:7b-instruct`）。
2. inbox 绝对路径（默认 `D:\Xidonglao\info\inbox\`）。
3. 全局默认 `diff_policy`（默认 `archive` 用于 user_doc）。

---

## 1. 项目结构（自建部分 = Orchestrator）

Karakeep / AnythingLLM / Ollama 均为现成镜像，只写 compose + 配置；唯一编写代码的是 Orchestrator。

```
D:\Xidonglao\info\
├─ docker-compose.yml            # 三容器编排（Karakeep/AnythingLLM/Orchestrator；Ollama 在宿主机）
├─ .env.example                  # 全栈统一配置（LLM/Embed/调度/路径）
├─ backup.ps1                    # 一键备份/迁移：停服务→打包 data+inbox+配置→起服务
├─ restore.ps1                   # 一键恢复：解压→compose up
├─ inbox\                        # 文件收件箱（用户投递区）
├─ data\                         # ★ 全部持久状态（bind mount，迁移=拷这个文件夹）
│   ├─ karakeep\                 # Karakeep 数据+快照+Meilisearch 索引
│   ├─ anythingllm\              # AnythingLLM 向量库 LanceDB + 配置
│   ├─ ollama\                   # Ollama 模型（宿主机 OLLAMA_MODELS 指向此，~10G，随文件夹迁移）
│   └─ orchestrator\
│       ├─ app.db                # Orchestrator SQLite
│       └─ file_store\           # file_versions 的版本副本
├─ orchestrator\                 # ★ 自建 Python 服务
│   ├─ Dockerfile
│   ├─ pyproject.toml
│   ├─ app\
│   │   ├─ main.py               # FastAPI 入口 + 生命周期(启动扫描)
│   │   ├─ config.py             # 读 .env → 配置对象（可开关项）
│   │   ├─ db.py                 # SQLite 连接 + 迁移
│   │   ├─ models.py             # 7 张表 ORM/schema
│   │   ├─ clients\
│   │   │   ├─ llm_client.py     # OpenAI 兼容 LLM 抽象
│   │   │   ├─ embed_client.py   # OpenAI 兼容 Embedding 抽象
│   │   │   └─ karakeep.py       # Karakeep REST 封装（读/写笔记/打标签/轮询）
│   │   ├─ modules\
│   │   │   ├─ classifier.py     # Classifier（可替换接口，v1 LLM 实现）
│   │   │   ├─ summarizer.py     # 主题汇总 pipeline
│   │   │   ├─ diff_module.py    # Diff Module（三策略 + 文件类型解析）
│   │   │   ├─ extractor.py      # Extractor（可替换接口，v1 LLM 实现）
│   │   │   └─ text_extract.py   # txt/md/docx/pdf → 纯文本
│   │   ├─ services\
│   │   │   ├─ scanner.py        # inbox 扫描（新增/变更/未变）
│   │   │   ├─ tracker.py        # 网页重抓 + 分流 diff
│   │   │   ├─ poller.py         # 轮询 Karakeep 新条目 → 分类
│   │   │   └─ scheduler.py      # APScheduler，全触发器可开关
│   │   └─ api\
│   │       ├─ routes_manual.py  # 手动触发（扫描/汇总/抽取）
│   │       ├─ routes_extract.py # 抽取模板 + 抽取
│   │       └─ routes_view.py    # 极简配置/查看页（diff_policy 勾选、change_log 浏览）
│   └─ tests\                    # pytest（每模块对应）
```

---

## 2. 分阶段里程碑

每阶段结束都必须**可独立运行 + 通过该阶段验收**。阶段内每个任务遵循 TDD（先 red 测试 → 实现 → green）。

| 阶段 | 目标 | 产出可验收物 |
|---|---|---|
| **P0** | 部署地基 | `docker compose up` 拉起 Karakeep/AnythingLLM/Ollama 三现成服务 + Orchestrator 健康检查绿 |
| **P1** | 抽象层地基 | llm_client / embed_client / karakeep_client + config + SQLite 7 表迁移，全部单测过 |
| **P2** | 收集→分类闭环 | 轮询 Karakeep 新条目 → Classifier 分类 → 写 item_extensions |
| **P3** | 主题汇总 | 选标签→汇总成 md→存 digests + 回写 Karakeep 笔记 |
| **P4** | 文件入口 + Diff | inbox 扫描 + 文本解析 + 版本化 + 字级 diff + change_log |
| **P5** | 网页跟踪 | 定时重抓 + hash 检测 + 变化摘要 + tracking_runs |
| **P6** | 结构化抽取 | Extractor + 模板表 + 批量抽取 + 导出 + 回写 |
| **P7** | 调度 + 开关 + 视图 | APScheduler 三触发器全可开关 + 极简 Web 视图 + 全链路 e2e |

---

## P0 · 部署地基 + 迁移友好设计

**目标**：现成服务 + Orchestrator 骨架跑起来，网络互通，且**从第一天就可拷文件夹迁移**。

**架构决策（本轮确认）**：
- **Ollama 跑 Windows 宿主机**（非容器）：GPU 直连最省心，不依赖 WSL2 GPU 透传。容器通过 `host.docker.internal:11434` 连它。宿主机设 `OLLAMA_MODELS=D:\Xidonglao\info\data\ollama`，使模型随迁移文件夹走（否则默认落 `C:\Users\...\.ollama`，迁移会漏掉最大一块）。
- **所有容器数据用 bind mount `./data/xxx`**（非 Docker 命名卷）：命名卷藏在 WSL2 虚拟盘里难拷；bind mount 就是普通文件夹，迁移=拷 `D:\Xidonglao\info\`。

### 任务
- [ ] `docker-compose.yml`：定义 `karakeep`(:3000) / `anythingllm`(:3001) / `orchestrator`(:8000) 三容器（**Ollama 在宿主机不入 compose**）；共享 network；**全部持久化走 bind mount `./data/{karakeep,anythingllm,orchestrator}`**；inbox 挂载进 orchestrator。容器内 LLM 端点统一指 `http://host.docker.internal:11434/v1`。
- [ ] `.env.example`：LLM/Embed 双抽象变量（默认 `host.docker.internal`）、调度开关（`SCAN_ON_STARTUP` / `SCAN_DAILY` / `SCAN_DAILY_AT` / `SCAN_MANUAL` / `POLL_NEW_ITEMS_INTERVAL`）、`KARAKEEP_BASE_URL` / `KARAKEEP_API_KEY`、`INBOX_PATH`、`DEFAULT_DIFF_POLICY`。
- [ ] 宿主机 Ollama 就绪文档/脚本：装 Ollama Windows → `setx OLLAMA_MODELS D:\Xidonglao\info\data\ollama` → `setx OLLAMA_KEEP_ALIVE 10m` → `setx OLLAMA_NUM_PARALLEL 1` → 重启 Ollama → `ollama pull qwen2.5:7b-instruct` + `ollama pull bge-m3`。
- [ ] Orchestrator `Dockerfile` + `pyproject.toml`（fastapi/uvicorn/httpx/apscheduler/pydantic/python-docx/pymupdf/pytest）+ `/health` 端点。
- [ ] **`backup.ps1`**：`docker compose down` → `Compress-Archive data,inbox,.env,docker-compose.yml → backup_<日期>.zip` → `docker compose up -d`（停服务保证 SQLite/索引一致性，防拷到写一半）。
- [ ] **`restore.ps1`**：解压 zip 到 `D:\Xidonglao\info\` → 提示设置宿主机 `OLLAMA_MODELS` → `docker compose up -d`。
- [ ] `MIGRATION.md`：新机迁移清单（装 Docker Desktop + NVIDIA 驱动 + Ollama → 拷文件夹 → 设 `OLLAMA_MODELS` → `docker compose up`）。含 1080Ti 说明：GGUF 模型跨架构兼容可直接拷、11G 显存更宽松、Pascal 无 Tensor Core 生成略慢但异步场景无感。

### 验收
- `docker compose up -d` 后：Karakeep Web 打开、AnythingLLM Web 打开、宿主机 `curl :11434/api/tags` 列出两模型、`curl :8000/health` 返回 200、容器内能连到 `host.docker.internal:11434`。
- **迁移冒烟**：跑 `backup.ps1` 产出 zip；在另一路径 `restore.ps1` 解压 + `compose up`，数据（bookmarks/SQLite）完好、模型无需重下。
- **测试**：`test_health.py` 断言 `/health` 200；`test_compose_config.py` 校验 compose 全部为 bind mount（无命名卷）、端口正确、LLM 端点指向 `host.docker.internal`。

---

## P1 · 抽象层地基（可插拔核心）

**目标**：三个 client + 配置 + 数据库骨架，全部有单测，为后续所有模块打底。

### 任务（每个 TDD）
- [ ] `config.py`：从 env 读全部开关/端点，缺失给安全默认，暴露强类型配置对象。测试：给定 env → 断言解析正确、开关可 False。
- [ ] `llm_client.py`：OpenAI 兼容 `chat()` + `chat_json(schema)`（Ollama `format:<json_schema>` 强制结构化）。测试用 httpx mock，断言 baseURL/model 来自配置、切换 baseURL 零代码。
- [ ] `embed_client.py`：`embed(texts) → vectors`，OpenAI 兼容。测试 mock。
- [ ] `clients/karakeep.py`：`list_new_bookmarks(cursor)` / `get_bookmark(id)` / `create_note(text)` / `attach_tag(id, tag)` / `list_tags`。Bearer 鉴权、游标分页。测试用 mock server 断言路径/header/分页。
- [ ] `db.py` + `models.py`：建 7 张表（item_extensions / file_versions / change_log / digests / tracking_runs / extraction_templates / extractions），幂等迁移。测试：迁移后表/字段/枚举约束存在。

### 验收
- `pytest orchestrator/tests` 全绿。
- 手动：起服务，SQLite 生成 7 表；用真实 Karakeep API Key 跑一次 `list_new_bookmarks` 冒烟。
- **可插拔验证**：把 `LLM_BASE_URL` 改成假云端点，client 请求命中该端点（mock 断言），证明零代码切换。

---

## P2 · 收集 → 自动分类闭环（流程①）

**目标**：Karakeep 新条目自动被分类并写扩展表。

### 任务（TDD）
- [ ] `modules/classifier.py`：定义 `Classifier` 抽象接口 `classify(item) → {content_kind, tracking_type, diff_policy}`；`LLMClassifier` 用 llm_client + json schema 实现（v1）。**接口预留 PAW 实现类占位**。测试：喂样本条目 → 断言落到正确枚举；LLM 层用 mock 固定返回。
- [ ] `services/poller.py`：游标轮询新条目 → 去重（已在 item_extensions 的跳过）→ 调 classifier → upsert item_extensions。测试：mock karakeep 返回 3 条，断言写入 3 行且枚举正确、重复轮询不重复写。

### 验收
- 往 Karakeep 手动存 1 条链接 → 触发一次 poll → item_extensions 出现该条，`content_kind=webpage`、`tracking_type` 合理、`diff_policy=summary_only`。
- 分类错误可在 Karakeep 改标签，下轮覆盖（测试覆盖 override 路径）。

---

## P3 · 主题汇总成文（流程②）

**目标**：按标签/列表汇总多条 → md → 存 digests + 回写 Karakeep 笔记。

### 任务（TDD）
- [ ] `modules/summarizer.py`：`summarize(item_ids | tag) → {title, content_md, source_item_ids}`。拉条目正文 → 拼 prompt → llm_client 生成 md。测试：mock karakeep 多条 + mock llm → 断言 source_item_ids 溯源完整、md 非空。
- [ ] 落地：写 digests 表 + `karakeep.create_note(content_md)`（双向落地）。测试断言两处都写。
- [ ] `api/routes_manual.py`：`POST /summarize {tag}` 手动触发。测试 API 层。

### 验收
- 选一个标签点汇总 → 生成 md → digests 有记录（含溯源 id）→ Karakeep 里出现该笔记条目。

---

## P4 · 文件入口 + Diff Module（核心价值）

**目标**：inbox 扫描 → 文本解析 → 版本化 → 字级 diff → change_log。

### 任务（TDD）
- [ ] `modules/text_extract.py`：`extract_text(path) → str`，支持 txt/md（原生）、docx（python-docx）、pdf（PyMuPDF）。图片仅 hash。测试：各类型样本文件 → 断言提取文本正确、pdf/docx 命中、图片走 hash-only。
- [ ] `modules/diff_module.py`：两层检测——第 1 层 content hash；第 2 层 difflib 字/行级改动块 → llm_client 生成人话变化摘要。策略分流 `archive / ask / summary_only`。测试：给两版文本 → 断言改动块定位正确（含旧文/新文/位置）、summary 生成；未变则跳过第 2 层。
- [ ] `services/scanner.py`：扫 inbox（含子目录）→ 分类新增/变更(hash)/未变 → 新增入 Karakeep + item_extensions；变更存 file_versions 新版 + 写 change_log。测试：伪造 inbox 目录，首次全新增、改一个文件后再扫→ file_versions +1 且 change_log 有字级记录。
- [ ] 「导入询问」兜底：`other_file` 默认 `ask` → 打待定标签 + 附笔记；全局 `DEFAULT_DIFF_POLICY` 可覆盖大批量。测试断言标签/笔记写入 + 全局默认生效。

### 验收（对应 spec 验收 4）
- inbox 放入 docx → 扫描 → Karakeep 出现条目 + file_versions v1。
- 用 Word 改该 docx → 再扫 → file_versions v2 + change_log 一条含"第 X 段把 A 改成 B"的字级 diff + 人话摘要。
- 大批量复制 100 文件 → 一次扫描全处理，套全局默认策略不逐条打扰。

---

## P5 · 网页定时跟踪（流程③ 网页分支）

**目标**：定时重抓网页 → hash 变 → 变化摘要 → tracking_runs。

### 任务（TDD）
- [ ] `services/tracker.py`：对 `content_kind=webpage` 条目，httpx + readability 抓正文 → hash 比对 `last_content_hash`；未变仅更新 `last_crawled_at`（零 LLM）；变了 → diff_module 生成"更新摘要" → 写 tracking_runs（`notified=false`）。测试：mock 抓取两次相同→无摘要；不同→生成摘要 + tracking_runs +1。

### 验收（对应 spec 验收 5）
- 一个网页条目定期重抓；内容不变时不调 LLM（成本 0）；内容变化时 tracking_runs 出现"更新了啥"摘要。

---

## P6 · 结构化抽取（Extractor Module）

**目标**：LLM 结构化输出 + 模板化 + 批量 + 导出 + 回写。

### 任务（TDD）
- [ ] `modules/extractor.py`：`Extractor` 抽象接口 `extract(content, schema) → dict`；`LLMExtractor` 用 llm_client `format:<json_schema>` 实现（v1）。**预留 `PAWExtractor` 占位类**。测试：给 content + schema → 断言输出符合 schema、缺字段重试/校验。
- [ ] 模板与结果：`extraction_templates` CRUD + `extractions` 落地（含临时抽取 template_id 可空）；批量套一批条目。测试：定义模板 → 批量抽 3 条 → extractions 3 行且 JSON 合 schema。
- [ ] 导出 + 回写：JSON/CSV 导出；结果回写 Karakeep 笔记（溯源关联）。`api/routes_extract.py`。测试 API + 导出格式。

### 验收（对应 spec 验收 6）
- 定义"政策文档字段抽取"模板 → 批量套用 → extractions 产出符合 schema 的 JSON → 可导出 CSV → 源条目可溯源。

---

## P7 · 调度 + 开关 + 视图 + 全链路

**目标**：把 poller/scanner/tracker 挂上 APScheduler，全触发器可独立开关，补极简 Web 视图，跑 e2e。

### 任务（TDD）
- [ ] `services/scheduler.py`：注册 job——启动扫描（`SCAN_ON_STARTUP`）、每日扫描（`SCAN_DAILY` + `SCAN_DAILY_AT`）、轮询新条目（`POLL_NEW_ITEMS_INTERVAL`）、按 item cron 的网页跟踪。**每个 job 由对应 env 开关控制注册**。测试：`SCAN_ON_STARTUP=false` → 启动不扫；各开关组合 → 断言 job 注册数量。
- [ ] `main.py` 生命周期：startup 时按开关触发首扫（"启动检查"，非 OS 开机）。测试 lifespan。
- [ ] `api/routes_manual.py`：`POST /scan`、`POST /track/{id}` 手动触发（`SCAN_MANUAL` 恒可用）。
- [ ] `api/routes_view.py`：极简页——待定 diff_policy 批量勾选、change_log 浏览、digests/extractions 列表。测试路由 200 + 关键数据渲染。
- [ ] **e2e**：链接→分类→汇总回写；docx→版本→diff；网页→跟踪→摘要；模板→抽取→导出，串成一个 pytest e2e（可对 mock 后端）。

### 验收（对应 spec 验收 1/2/3/7/8 全覆盖）
- `SCAN_ON_STARTUP=false` 时启动确实不扫，改 true 生效。
- 三触发器可任意组合开关。
- 全链路 e2e 绿；AnythingLLM 中可对收藏跨库问答；改 `LLM_BASE_URL` 指云端后全栈功能不变（用假云 mock 验证零代码切换）。

---

## 3. 横切要求（所有阶段适用）

- **TDD**：每个任务先写失败测试，再实现至通过；`pytest` 为准。
- **可插拔即测试**：凡"预留接口"（llm/embed/classifier/extractor），测试必须包含"换后端/换实现上层不变"的断言，防止接缝退化。
- **诚实边界**：diff 对版面/字体/图片的限制在代码注释 + 视图提示中显式标注（不静默宣称能做）。
- **不实时监控**：不引入 watchdog；一切靠定时/手动扫描。
- **单一查看入口**：digests/extractions 结果回写 Karakeep 笔记。
- **v1 不做**：通知（`notified` 恒 false）、topic_stream（分类接口保留枚举但不实现发现逻辑）。

---

## 4. 执行顺序与依赖

```
P0 ──→ P1 ──┬─→ P2 ──→ P3
            ├─→ P4 (依赖 P1 的 client + db)
            ├─→ P5 (依赖 P1 + P4 的 diff_module)
            └─→ P6 (依赖 P1)
                        └──────────→ P7 (集成全部)
```

P2/P3、P4、P6 在 P1 之后相对独立，可按 P2→P3→P4→P5→P6→P7 顺序推进；若并行开发，P4/P6 可与 P2/P3 并线，最后在 P7 汇合。

---

## 5. 跨机迁移（Windows → Windows，已固化进 P0）

**迁移哲学**：所有状态收拢到 `D:\Xidonglao\info\`（`data/` + `inbox/` + 配置）。迁移 = 停服务 → 拷文件夹 → 新机起服务。

### 老机器
```powershell
.\backup.ps1        # = compose down → 打包 data+inbox+配置 → compose up
# 或手动：docker compose down; 拷整个 D:\Xidonglao\info\
```

### 新机器（1080Ti 11G / 16G 内存）准备
1. 装 Docker Desktop + NVIDIA 驱动 + Ollama（Windows）。
2. 拷 `D:\Xidonglao\info\` 过来（含 `data\ollama\` 里的模型，**零重下**）。
3. `setx OLLAMA_MODELS D:\Xidonglao\info\data\ollama`（+ KEEP_ALIVE / NUM_PARALLEL），重启 Ollama。
4. `docker compose up -d` → 完整快照复活。

### 硬件兼容性结论
| 项 | 结论 |
|---|---|
| GGUF 模型跨 GPU 架构 | ✅ 与显卡架构无关，直接拷可用，不用重下 |
| 1080Ti 11G 显存 | ✅ 比 3070 8G 更宽松 |
| Pascal 无 Tensor Core | ⚠️ 生成速度略慢（~30–50%），但异步/偶发/串行场景**无感** |
| 16G 内存 | ✅ 够（容器 + 系统） |

> 参考：[Ollama Windows 模型目录 / OLLAMA_MODELS](https://docs.ollama.com/windows)、[Karakeep API](https://docs.karakeep.app/api/karakeep-api/)。

---

## 6. 首个执行动作（获批后）

1. AskUserQuestion 收口 3 个开放项（模型 tag / inbox 路径 / 全局 diff_policy）。
2. `git init`（当前非 git 仓库）并提交 spec + plan 作为起点。
3. 进入 **P0**：宿主机 Ollama 就绪 → `docker-compose.yml`（bind mount + host.docker.internal）→ `/health` 测试 → `backup.ps1`/`restore.ps1`。
