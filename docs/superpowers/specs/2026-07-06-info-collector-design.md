# 信息收集整理汇总系统 · 设计文档（Spec）

- **日期**：2026-07-06
- **状态**：设计已与用户逐节确认，待实现计划
- **部署目标**：单机本地（Windows 11 + RTX 3070 8G），单用户

---

## 1. 目标与范围

构建一套「**收集 → 整理 → 汇总 → 查看 → 复用 → 更新跟踪**」的个人信息系统。核心诉求：

1. 手动收集链接/文件/笔记，AI 辅助抓取与单条摘要。
2. 按主题把多条信息**汇总成文**（摘要/周报/笔记）。
3. **定期跟踪**固定页面的变化，并记录变更细节。
4. 偶发**跨库问答查看**。
5. 把内容**抽取成指定格式**的结构化数据，模板化、可批量、可复用。

### 1.1 v1 范围

**包含**：收集、自动分类、主题汇总、定时跟踪（固定页面 a 类）、网页更新摘要、文档版本控制与细致 diff、结构化抽取、跨库 RAG 问答。

**不含（推到 v2+）**：
- 通知推送（v1 只记日志）
- topic_stream（b 类：主题新内容发现）
- PAW（Program-as-Weights）编译式窄程序——已在分类器/抽取器预留接缝，v2 视成熟度引入

### 1.2 关键非功能需求

- **本地部署、高流畅性**：组件越少越好，LLM 调用串行排队即可（单用户无需并发）。
- **可插拔**：LLM、Embedding、分类器、抽取器全部抽象接口，配置切换零代码改动。
- **单一查看入口**：所有产出（汇总报告、抽取结果）尽量 push 回 Karakeep，用户看东西在一个界面。

---

## 2. 总体架构（方案 B）

四个容器 + 一个本地模型服务，全部 Docker Compose 编排在单机：

```
┌──────────────────────── Docker Compose（单机）──────────────────────────┐
│                                                                          │
│   ┌──────────────┐     ┌──────────────┐     ┌────────────────────────┐   │
│   │  karakeep    │     │ anythingllm  │     │  orchestrator (自建)    │   │
│   │ :3000        │     │ :3001        │     │  Python :8000           │   │
│   │ 收集/整理/    │←───→│ RAG问答/偶发  │←───→│ • 分类器(可替换)         │   │
│   │ 查看/快照/    │     │ 查看/跨库检索 │     │ • 汇总 pipeline         │   │
│   │ 标签/列表     │     │ 向量库LanceDB │     │ • 跟踪器(重抓/diff)      │   │
│   │ Meilisearch  │     │              │     │ • Diff Module           │   │
│   └──────┬───────┘     └──────┬───────┘     │ • Extractor Module      │   │
│          │ REST API           │ REST API    │ • SQLite(元数据/任务)    │   │
│          └──────────┬─────────┘             └──────────┬──────────────┘   │
│                     │                                 │                   │
│                     ▼                                 ▼                   │
│                 ┌──────────────────┐                                     │
│                 │  ollama :11434   │  ← OpenAI 兼容端点，全栈统一调用     │
│                 │  qwen2.5:7b (Q4) │     （LLM/Embedding 双抽象，可插拔） │
│                 │  + bge-m3 embed  │                                     │
│                 └──────────────────┘                                     │
└──────────────────────────────────────────────────────────────────────────┘
                       Windows 11 + RTX 3070 8G
```

### 2.1 组件职责

| 组件 | 职责 | 来源 |
|---|---|---|
| **Karakeep** | 收集（手动/扩展/RSS）、整理（标签/列表/规则）、查看（Web/手机）、单条 AI 摘要、网页快照归档（monolith）。**原始数据的唯一来源。** | 现成 |
| **AnythingLLM** | 跨库 RAG 问答（场景③偶发查看）、向量检索。自带 Web UI + 内置 LanceDB。 | 现成 |
| **Orchestrator** | 系统大脑：分类器、汇总 pipeline、调度器、跟踪器、Diff Module、Extractor Module。 | **自建（核心价值）** |
| **Ollama** | 统一 LLM + Embedding 推理，OpenAI 兼容端点。 | 现成 |

### 2.2 三大设计原则

1. **数据归属在 Karakeep**：原始条目（链接/笔记/快照/标签）一律存 Karakeep；Orchestrator 通过 REST API 只读，并在自有 SQLite 中只扩展「Karakeep 没有」的元数据（跟踪状态、版本、变更记录、汇总产物、抽取结果）。避免双写原始数据。
2. **LLM/Embedding 全走 Ollama 的 OpenAI 兼容端点**，封装为 `llm_client` / `embed_client`，未来切云 API / vLLM 只改 baseURL + key。
3. **Orchestrator 无状态调度大脑**：定时任务、事件触发都在它内部，Karakeep 与 AnythingLLM 不感知调度，互不耦合。

---

## 3. 模型层设计（LLM + Embedding 双抽象）

### 3.1 模型不重复加载

Ollama 是单进程服务器，模型在显存中只载入一份。Karakeep / AnythingLLM / Orchestrator 共享同一 Ollama 实例。

显存预算（3070 8G）：

| 占用 | 大小 |
|---|---|
| qwen2.5:7b Q4 权重 | ~4.7 GB |
| KV cache | ~1–2 GB |
| 系统/浏览器 | ~1 GB |
| **合计** | ~7 GB，有余量 |

### 3.2 按需加载（流畅性关键）

任务多为异步、偶发、串行，配置 Ollama 按需加载/卸载：

```
OLLAMA_KEEP_ALIVE=10m      # 10 分钟无调用自动卸载，释放显存
OLLAMA_NUM_PARALLEL=1      # 单用户，串行排队即可
```

### 3.3 双抽象配置（单一配置文件统管）

```env
# LLM 抽象（默认本地 Ollama，可切云 API / vLLM）
LLM_BASE_URL=http://localhost:11434/v1
LLM_API_KEY=ollama
LLM_MODEL=qwen2.5:7b-instruct

# Embedding 抽象（默认本地 Ollama，可切独立 embedding API）
EMBED_BASE_URL=http://localhost:11434/v1
EMBED_API_KEY=ollama
EMBED_MODEL=bge-m3
```

代码层封装 `llm_client` 与 `embed_client`（统一 OpenAI 兼容协议），全栈所有组件均从这两个抽象调用。换后端 = 改配置，零代码改动。

> 注：Karakeep 语义搜索目前为 planned（未上线），现阶段 embedding 唯一消费者是 AnythingLLM（文档向量化）。Karakeep 上线语义搜索后再接同一端点。

---

## 4. 数据模型

### 4.1 不改动 Karakeep 表结构

Karakeep 是现成系统，硬改其表结构会导致升级冲突。改为 Orchestrator 维护独立 SQLite，以 Karakeep 条目 ID 作外键扩展。

### 4.2 Orchestrator SQLite 表

```
item_extensions（一对一扩展每个 Karakeep 条目）
  ├ karakeep_id (FK→Karakeep bookmark id, UNIQUE)
  ├ content_kind    (user_doc | other_file | webpage)
  ├ tracking_type   (none | fixed_page | topic_stream)   # topic_stream 留 v2
  ├ tracking_config (JSON: cron, selectors, keywords...)
  ├ diff_policy     (archive | ask | summary_only)
  ├ last_crawled_at
  ├ last_content_hash
  ├ status          (active | paused | error)
  └ created_at / updated_at

file_versions（文件版本存档，仅 user_doc / other_file 用）
  ├ id / karakeep_id (FK)
  ├ version_no
  ├ file_path          (Orchestrator 留存的该版本副本)
  ├ content_hash
  ├ extracted_text     (提取的纯文本，diff 用)
  └ stored_at

change_log（变更记录表，archive 策略的核心产出）
  ├ id / karakeep_id (FK)
  ├ from_version / to_version (FK→file_versions)
  ├ diff_detail     (JSON: 改动块列表，含位置/旧文/新文)
  ├ change_summary  (LLM 生成的人话摘要)
  ├ changed_by      (user | system)
  └ created_at

digests（主题汇总产物）
  ├ id / title / topic_tag
  ├ source_item_ids (JSON 数组: 关联的 Karakeep 条目，溯源)
  ├ content_md      (汇总正文)
  ├ model_used
  └ created_at

tracking_runs（跟踪执行日志）
  ├ id / item_extension_id (FK)
  ├ ran_at
  ├ changed (bool) / diff_summary
  └ notified (bool)   # v1 恒 false（无通知）

extraction_templates（抽取模板）
  ├ id / name
  ├ schema_json   (目标 JSON 结构定义)
  ├ prompt        (字段含义/枚举值等抽取说明)
  └ created_at

extractions（抽取结果）
  ├ id / source_item_id (FK→Karakeep 条目)
  ├ template_id (FK，可为空=临时抽取)
  ├ extracted_json
  ├ model_used
  └ created_at
```

### 4.3 数据流原则

- Karakeep 永远是原始数据唯一来源，Orchestrator 通过 REST API 只读，不复制正文。
- Orchestrator 只存「Karakeep 没有的」：跟踪状态、版本、变更记录、汇总产物、抽取结果。
- **双向落地**：digests 与 extractions 在 SQLite 存结构化记录（溯源用），同时把人可读结果 push 回 Karakeep（作为 note 类条目），保证单一查看入口。

---

## 5. 三条核心流程（全部异步解耦）

三条流程相互独立，可分别开关、分别限流、互不阻塞。共用同一 Ollama，串行排队（`NUM_PARALLEL=1`），不抢显存。

### 5.1 流程① 收集 → 自动分类

```
新条目进入 Karakeep（手动/扩展/RSS）
   │  Orchestrator 每 N 分钟轮询新条目
   ▼
读取 url + title + 正文片段
   │
   ▼  调 llm_client（本地 7B，廉价）
Classifier 分类：
   ├ 固定页面(项目主页/文档/政策) → fixed_page
   ├ 话题/新闻流                  → topic_stream   # v2
   └ 纯笔记/一次性                → none
   │
   ▼
写 item_extensions（content_kind + tracking_type + 默认 cron + diff_policy）
```

- 分类可批量、可重试；分类错了可在 Karakeep 改标签覆盖。
- **Classifier 为独立可替换模块**（接口 `classify(item) → labels`），v2 可换 PAW 编译实现，上层零改动。

### 5.2 流程② 主题汇总成文

```
触发：界面选某标签/列表点"汇总"，或定时（如每周日）
   │
   ▼
按条件从 Karakeep 拉相关条目（REST API，只读）
   │
   ▼
拼 prompt："以下是 N 条关于 X 的资料…请综合成摘要/周报"
   │
   ▼  调 llm_client
生成 markdown 正文
   │
   ├→ 存 digests（含 source_item_ids 溯源）
   └→ push 回 Karakeep 当一条笔记
```

### 5.3 流程③ 定时跟踪 + diff（按 diff_policy 分流）

```
APScheduler 按 item_extensions 各条 cron 触发
   │
   ├ diff_policy = summary_only（网页 C 类）
   │    → 重抓 → 算 hash
   │       ├ 未变 → 更新 last_crawled_at，结束（零成本）
   │       └ 变了 → llm_client 生成"更新摘要" → 存 tracking_runs
   │
   ├ diff_policy = archive（user_doc A 类，文件被替换）
   │    → 检测到 hash 变 → 存新版到 file_versions
   │    → Diff Module 字级 diff → 写 change_log（含人话摘要）
   │
   └ diff_policy = summary_only / ask未决（other_file B 类）
        → 只算 hash → 变了记一条简短日志
```

#### 触发器全部可单独开关

```env
SCAN_ON_STARTUP=true      # Orchestrator 启动时扫一次（"启动检查"，非"开机检查"）
SCAN_DAILY=true
SCAN_DAILY_AT="03:17"     # 避开整点
SCAN_MANUAL=true          # 始终保留手动按钮
POLL_NEW_ITEMS_INTERVAL=300   # 轮询 Karakeep 新条目，秒
```

> 用户明确要求：以上每个开关都可独立取消（如可关掉启动扫描只留手动+每日）。

---

## 6. Diff Module（差异分析，一等公民）

diff 粒度按内容来源分三套策略：

| 内容来源 | 策略 | 粒度 | 触发 | 产出 |
|---|---|---|---|---|
| **A. 用户主动维护的文件/文档** | `archive`（最细致） | 字级/行级 | 文件被替换时 | 写 change_log |
| **B. 其他文件** | `ask`（按需） | 用户确认才细致，否则只 hash | 导入时询问 | 按用户选择 |
| **C. 网页** | `summary_only` | 不做字级 diff | 定期/主动请求 | "更新了啥"摘要 |

### 6.1 各文件类型「最细致 diff」实际能力（诚实边界）

| 类型 | 最细致能力 |
|---|---|
| txt / Markdown | ✅ 字级/行级（difflib） |
| docx | ✅ 段落/字级（python-docx 提取段落后 diff） |
| pdf | ⚠️ 提取文本后行级 diff（PyMuPDF/pdfplumber）；版面/字体/图片变化不可 diff |
| 图片 | ❌ 只能 hash（除非 OCR 出文字再 diff） |

**已知限制（写入 spec）**：字体/样式变化对网页 HTML 理论可 diff 但噪声极大（广告/动态内容/时间戳天天变→误报海量），对 PDF/docx 基本不可行。**v1 专注内容变化，不追版面/样式变化。**

### 6.2 两层检测（廉价 hash + 按需 diff）

```
第 1 层：内容 hash（每次都跑，几乎免费）
   提取正文 → 算 hash → 比上次
   ├ 没变 → 跳过（省 LLM 调用）
   └ 变了 → 第 2 层
第 2 层：文本 diff（仅 hash 变了才跑）
   difflib 新旧正文 → 改动块
   ├ 喂 llm_client → 人话"变化摘要"
   └ 存 change_log.change_summary / tracking_runs.diff_summary
```

### 6.3 「导入时询问」机制（B 类，零额外通道）

- 新文件被轮询到 → `content_kind=other_file` → 默认 `diff_policy=ask`
- Orchestrator 在该 Karakeep 条目打待定标签（如 `diff-policy:未决定`）+ 附笔记："要启用细致 diff 吗？回复 是/否"
- 用户回笔记确认 → 轮询到回复 → 更新 `diff_policy` 为 archive 或 summary_only
- 兜底：全局默认策略可配置，避免大批量时逐条打扰

### 6.4 策略解析层级（diff_policy resolution）

单个条目最终的 `diff_policy` 按以下优先级解析（高 → 低），任意高层命中即停止：

1. **单条目显式设置**：`item_extensions.diff_policy` 被用户/标签流程改过 → 用它。
2. **按文件类型默认**：
   - txt / md / doc / docx / xlsx（"常用交流文档"）→ `archive`（字级 diff）
   - 其余类型（图片、二进制、未知）→ `ask`
3. **按文件夹/标签策略**：inbox 子目录或 Karakeep 标签上绑定的策略（导入时由用户设置）。
4. **全局兜底** `DEFAULT_DIFF_POLICY`：仅当以上都未命中时使用，专为大宗无人值守导入（如一次 100 个）兜底，避免逐条 `ask` 打扰。

- `DEFAULT_DIFF_POLICY` 留空 = 走 1→2→3 的规则链（即 doc/xlsx→archive、其余→ask）。
- 设为 `summary_only` 或 `archive` = 对该批未命中规则的文件强制套用，跳过 `ask`。

> 用户原始诉求（2026-07-06 确认）：doc/docx/excel 等常用交流文档用字级 diff；其余导入时可选择设置标签、按对应文件夹/文件决定是否字级 diff。

---

## 7. 入口设计：Inbox 文件夹（零上传、批量友好）

用户指定一个文件夹作为 inbox（如 `D:\Xidonglao\info\inbox\`，可含子文件夹分类）。Orchestrator 定时扫描（启动 + 每日 + 手动）：

```
inbox 文件夹
   │  用户像平常一样增/改/删文件（单个或大批量，直接复制进去）
   ▼
定时扫描
   ├ 新文件       → 入库、分类、按全局默认 diff_policy 处理
   ├ 已有但 hash 变 → 用户改过 → 存新版 → 细致 diff → 写 change_log
   └ 未变         → 跳过
```

- **零上传动作**：不用表单上传，丢进文件夹即可。
- **批量天然支持**：复制 100 个进去，下次扫描一次性处理。
- **不实时监控**：不用 watchdog（Windows 易丢事件、徒增复杂度），定时扫描足够。
- **A 类文件原地编辑即感知**：用户在 inbox 里直接编辑/替换文件，下次扫描发现 hash 变 → 自动版本化 + diff。

### 7.1 入口总览

| 内容类型 | 入口 | 用户动作 |
|---|---|---|
| 网页链接 | Karakeep（扩展/手机/手动粘） | 随手存 |
| A 类文档（维护版本） | inbox 文件夹，原地编辑 | 当普通文件用 |
| B 类文件（一次性归档） | Karakeep 上传 或 inbox | 丢进去即可 |

---

## 8. Extractor Module（结构化抽取，一等公民，可插拔）

把非结构化内容抽成指定 JSON 格式。

### 8.1 接口与实现

```
extractor.extract(content, schema) → dict
   │
   ├ v1: LLMExtractor
   │      Ollama 7B + format:<json_schema> 强制结构化输出
   │      支持任意临时 schema（用户现场指定格式）
   │
   └ v2 预留: PAWExtractor
              仅用于"固定 schema + 高频"场景，编译成 adapter
              上层接口不变，只换实现
```

### 8.2 PAW 适用性结论

| 抽取场景 | PAW 适合？ | 用什么 |
|---|---|---|
| 固定 schema、高频反复抽 | ✅ 概念合适（v2 候选） | PAW 编译 |
| 临时指定格式、每次不同 | ❌ 不适合 | LLM 结构化输出 |

PAW 硬伤：小模型（0.6B）严格遵循 JSON schema 能力差；且 schema 变需重新编译。**v1 用 LLM 结构化输出最稳，PAW 仅 v2 用于固定高频抽取。**

### 8.3 抽取模板（复用）

- 临时抽取：选条目 → 现场贴 schema → 抽 → 存 `extractions`
- 模板抽取：选模板 → 批量套一批条目 → 每条产出 JSON
- 结果可导出（JSON/CSV），与源条目溯源关联

---

## 9. 扩展点汇总（预留接缝）

| 扩展点 | v1 实现 | 可切换为 |
|---|---|---|
| `llm_client` | Ollama 7B（OpenAI 兼容） | 云 API（GLM/DeepSeek/通义）/ vLLM |
| `embed_client` | Ollama bge-m3 | 独立 embedding API / Ollama 另载模型 |
| `Classifier` | LLM 调用 | PAW 编译的窄分类器（v2） |
| `Extractor` | LLM 结构化输出 | PAW 编译的固定 schema 抽取器（v2） |
| 调度触发器 | 启动/每日/手动 | 通知推送（v2）、topic_stream 新内容发现（v2） |

所有切换均为「改配置或换模块内部实现，上层零改动」。

---

## 10. 技术栈

| 层 | 选型 |
|---|---|
| 编排 | Docker Compose（单机） |
| Karakeep | 官方镜像（NextJS + Drizzle + Meilisearch） |
| AnythingLLM | 官方镜像（内置 LanceDB） |
| Orchestrator | Python 3.11 + FastAPI |
| 调度 | APScheduler |
| 数据库 | SQLite（Orchestrator 元数据） |
| LLM/Embedding | Ollama（qwen2.5:7b Q4 + bge-m3） |
| 网页抓取 | 复用 Karakeep 的 Puppeteer/monolith 快照；Orchestrator 侧用 httpx + readability 提取正文 |
| 文档解析 | python-docx（docx）、PyMuPDF/pdfplumber（pdf）、原生（txt/md） |
| diff | Python difflib（行/字级） |

---

## 11. v1 验收标准（粗）

1. `docker compose up` 一条命令拉起四服务，健康检查全绿。
2. 往 Karakeep 存一条链接，N 分钟内 Orchestrator 自动分类并写入 item_extensions。
3. 选某标签点「汇总」，生成 markdown 摘要并回写 Karakeep 笔记。
4. inbox 放入并修改一个 docx，下次扫描后 change_log 出现字级变更记录。
5. 网页类条目定期重抓，内容变化时 tracking_runs 出现「更新摘要」。
6. 定义抽取模板，对若干条目批量抽取，extractions 产出符合 schema 的 JSON。
7. 在 AnythingLLM 中可对全部收藏内容跨库问答。
8. LLM/Embedding 改 baseURL 指向云 API 后，全栈功能不变。

---

## 12. v2+ 路线（占位）

- 通知推送（邮件 / 企业微信·钉钉 / 桌面通知 / webhook）
- topic_stream（b 类：主题新内容发现，RSS/搜索 + 去重）
- PAW 编译式分类器与固定 schema 抽取器（待 PAW 中文质量与生产库成熟）
- Karakeep 语义搜索上线后接入统一 embedding 端点
