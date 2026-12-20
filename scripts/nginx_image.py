"""Keep proxy fixtures on the same multi-platform image as both deployments."""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
match = re.search(
    r"^FROM (nginx:[^ ]+@sha256:[0-9a-f]{64}) AS nginx-runtime$",
    (ROOT / "Dockerfile").read_text(),
    re.MULTILINE,
)
if not match:
    raise ValueError("Expected a pinned nginx-runtime base")
NGINX_IMAGE = match[1]
for mode in ("dev", "prod"):
    if f"image: {NGINX_IMAGE}" not in (ROOT / f"docker-compose.{mode}.yml").read_text():
        raise ValueError(f"NGINX image mismatch in {mode}")
