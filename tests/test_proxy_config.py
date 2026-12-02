import re
from pathlib import Path

CONF = Path(__file__).resolve().parents[1] / "proxy" / "default.conf"


def test_nginx_blocks_metrics():
    text = CONF.read_text(encoding="utf-8")
    match = re.search(r"location\s+\^~\s+/metrics\s*\{([^}]*)\}", text)
    assert match, "proxy/default.conf must block /metrics"
    assert "return 404" in match.group(1)
