from __future__ import annotations

import asyncio
from types import SimpleNamespace
from typing import Any

import httpx

from polar.gateway import server
from polar.gateway.engine import DynamoEngine
from polar.gateway.session import SessionRegistry
from polar.gateway.storage import SessionStore
from polar.gateway.transform import TransformManager


class _CapturingInference:
    def __init__(self) -> None:
        self.engine = DynamoEngine()
        self.calls: list[tuple[dict[str, Any], dict[str, str]]] = []

    async def completion(
        self,
        request: dict[str, Any],
        *,
        identity_headers: dict[str, str] | None = None,
    ) -> dict[str, Any]:
        self.calls.append((request, dict(identity_headers or {})))
        return {
            "id": "chatcmpl-1",
            "object": "chat.completion",
            "model": "served-model",
            "choices": [
                {
                    "index": 0,
                    "message": {"role": "assistant", "content": "ok"},
                    "finish_reason": "stop",
                }
            ],
        }


def test_native_identity_reaches_both_gateway_completion_paths() -> None:
    async def run() -> tuple[_CapturingInference, list[httpx.Response]]:
        inference = _CapturingInference()
        old_state = server._state
        server._state = SimpleNamespace(
            inference=inference,
            node=SimpleNamespace(model_served="served-model"),
            transform_manager=TransformManager(),
            session_registry=SessionRegistry(),
            storage=SessionStore(),
        )
        try:
            transport = httpx.ASGITransport(app=server.app)
            async with httpx.AsyncClient(
                transport=transport,
                base_url="http://polar",
            ) as client:
                responses = []
                for stream in (False, True):
                    responses.append(
                        await client.post(
                            "/v1/chat/completions",
                            headers={
                                # Polar uses this API key as rollout-session metadata;
                                # it must never become the Dynamo program identity.
                                "authorization": "Bearer rollout-session-7",
                                "x-claude-code-session-id": "root-1",
                                "x-claude-code-agent-id": "child-1",
                            },
                            json={
                                "model": "requested-model",
                                "messages": [{"role": "user", "content": "hi"}],
                                "stream": stream,
                            },
                        )
                    )
                return inference, responses
        finally:
            server._state = old_state

    inference, responses = asyncio.run(run())

    assert all(response.status_code == 200 for response in responses)
    assert responses[1].text.endswith("data: [DONE]\n\n")
    assert len(inference.calls) == 2
    for request, identity_headers in inference.calls:
        assert request["stream"] is False
        assert identity_headers == {
            "x-dynamo-session-id": "child-1",
            "x-dynamo-parent-session-id": "root-1",
        }
        assert "rollout-session-7" not in identity_headers.values()
