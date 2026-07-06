"""配置对象：从 .env 读取全部开关/端点，缺失给安全默认。

可插拔验证：把 LLM_BASE_URL / EMBED_BASE_URL 指向任意 OpenAI 兼容端点，
client 请求即命中该端点，上层零代码改动。
"""
from __future__ import annotations

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
        case_sensitive=False,
    )

    # ----- LLM 抽象 -----
    LLM_BASE_URL: str = "http://host.docker.internal:11434/v1"
    LLM_API_KEY: str = "ollama"
    LLM_MODEL: str = "qwen2.5:7b-instruct"

    # ----- Embedding 抽象 -----
    EMBED_BASE_URL: str = "http://host.docker.internal:11434/v1"
    EMBED_API_KEY: str = "ollama"
    EMBED_MODEL: str = "bge-m3"

    # ----- Karakeep REST API -----
    KARAKEEP_BASE_URL: str = "http://karakeep:3000"
    KARAKEEP_API_KEY: str = ""

    # ----- AnythingLLM -----
    ANYTHINGLLM_BASE_URL: str = "http://anythingllm:3001"

    # ----- Inbox / 数据目录 -----
    INBOX_PATH: str = "/app/inbox"
    ORCH_DATA_DIR: str = "/app/data"

    # ----- diff_policy 全局兜底（留空 = 走规则链）-----
    DEFAULT_DIFF_POLICY: str = ""

    # ----- 调度开关（每个可独立开关）-----
    SCAN_ON_STARTUP: bool = True
    SCAN_DAILY: bool = True
    SCAN_DAILY_AT: str = "03:17"
    SCAN_MANUAL: bool = True
    POLL_NEW_ITEMS_INTERVAL: int = 300


settings = Settings()
