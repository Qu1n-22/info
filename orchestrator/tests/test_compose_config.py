"""P0 验收：校验 docker-compose.yml 全 bind mount（无命名卷）、端口正确、能连宿主机 Ollama；
并校验 .env.example 含必要开关与 host.docker.internal 端点。"""
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]  # 项目根 d:\Xidonglao\info
COMPOSE = ROOT / "docker-compose.yml"
ENV_EXAMPLE = ROOT / ".env.example"


def _load_compose() -> dict:
    with open(COMPOSE, encoding="utf-8") as f:
        return yaml.safe_load(f)


def _env_example_text() -> str:
    return ENV_EXAMPLE.read_text(encoding="utf-8")


def test_main_services_present():
    services = _load_compose()["services"]
    for name in ("karakeep", "anythingllm", "orchestrator"):
        assert name in services, f"缺少服务: {name}"


def test_no_named_volumes_only_bind_mounts():
    compose = _load_compose()
    # 顶层不应有命名卷声明（全部走 bind mount）
    assert not compose.get("volumes"), "禁止命名卷；持久化一律 bind mount ./data/*"
    # 每个服务的每个卷都应是 bind mount（源以 ./ 开头）
    for name, svc in compose["services"].items():
        for v in svc.get("volumes", []) or []:
            assert ":" in v, f"{name}: 非绑定挂载 {v}"
            src = v.split(":")[0]
            assert src.startswith("."), f"{name}: 卷源 {src} 不是相对宿主路径（bind mount）"


def test_ports_correct():
    services = _load_compose()["services"]
    ports = set()
    for svc in services.values():
        for p in svc.get("ports", []) or []:
            ports.add(str(p).split(":")[0])
    assert "3000" in ports  # karakeep
    assert "3001" in ports  # anythingllm
    assert "8000" in ports  # orchestrator


def test_orchestrator_reaches_host_ollama():
    svc = _load_compose()["services"]["orchestrator"]
    extra = svc.get("extra_hosts", []) or []
    assert any("host.docker.internal" in h for h in extra), "orchestrator 需能连宿主机 Ollama"


def test_inbox_mounted_readonly_into_orchestrator():
    vols = _load_compose()["services"]["orchestrator"].get("volumes", []) or []
    assert any("inbox" in v and v.endswith(":ro") for v in vols), "inbox 应只读挂载进 orchestrator"


def test_env_example_llm_points_to_host_ollama():
    text = _env_example_text()
    assert "LLM_BASE_URL=http://host.docker.internal:11434/v1" in text
    assert "EMBED_BASE_URL=http://host.docker.internal:11434/v1" in text


def test_env_example_has_required_keys():
    text = _env_example_text()
    for key in (
        "SCAN_ON_STARTUP",
        "SCAN_DAILY",
        "SCAN_DAILY_AT",
        "SCAN_MANUAL",
        "POLL_NEW_ITEMS_INTERVAL",
        "DEFAULT_DIFF_POLICY",
        "INBOX_PATH",
        "KARAKEEP_API_KEY",
        "KARAKEEP_BASE_URL",
        "LLM_MODEL",
        "EMBED_MODEL",
    ):
        assert key in text, f".env.example 缺少 {key}"
