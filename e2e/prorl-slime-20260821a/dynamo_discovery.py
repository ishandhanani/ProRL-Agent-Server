"""Slime dynamic discovery for the isolated Dynamo SGLang worker."""

from __future__ import annotations

import os

import requests


def discover(_args) -> list[str]:
    """Return only ready, direct SGLang `/engine` control base URLs."""

    raw = os.environ.get(
        "DYNAMO_SGLANG_ENGINE_URLS",
        "http://prorl-slime-20260821a-engine.idhanani-dynamo.svc.cluster.local:9090/engine",
    )
    urls = [value.strip().rstrip("/") for value in raw.split(",") if value.strip()]
    ready: list[str] = []
    errors: list[str] = []
    for url in urls:
        try:
            response = requests.get(f"{url}/server_info", timeout=10)
            response.raise_for_status()
            response.json()
            ready.append(url)
        except Exception as exc:
            errors.append(f"{url}: {exc}")
    if not ready:
        raise RuntimeError("No ready Dynamo SGLang engines: " + "; ".join(errors))
    return ready
