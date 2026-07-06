"""FastAPI 入口 + 生命周期（启动扫描在 P7 接入）。"""
from __future__ import annotations

from contextlib import asynccontextmanager

from fastapi import FastAPI

from app.config import settings


@asynccontextmanager
async def lifespan(app: FastAPI):
    # P7：按 SCAN_ON_STARTUP 触发首扫（"启动检查"，非 OS 开机检查）
    yield


app = FastAPI(title="Orchestrator", version="0.1.0", lifespan=lifespan)


@app.get("/health")
def health() -> dict[str, str]:
    """健康检查（不依赖任何外部服务，P0 仅断言 200）。"""
    return {"status": "ok"}
