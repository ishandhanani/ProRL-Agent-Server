from __future__ import annotations

from polar.gateway.engine import SGLangEngine
from polar.gateway.identity import canonical_dynamo_identity_headers


def test_claude_root_identity() -> None:
    assert canonical_dynamo_identity_headers({"x-claude-code-session-id": "root-1"}) == {
        "x-dynamo-session-id": "root-1"
    }


def test_claude_top_level_child_uses_root_as_parent() -> None:
    assert canonical_dynamo_identity_headers(
        {
            "x-claude-code-session-id": "root-1",
            "x-claude-code-agent-id": "child-1",
        }
    ) == {
        "x-dynamo-session-id": "child-1",
        "x-dynamo-parent-session-id": "root-1",
    }


def test_claude_nested_child_preserves_immediate_parent() -> None:
    assert canonical_dynamo_identity_headers(
        {
            "X-Claude-Code-Session-Id": "root-1",
            "X-Claude-Code-Agent-Id": "child-2",
            "X-Claude-Code-Parent-Agent-Id": "child-1",
        }
    ) == {
        "x-dynamo-session-id": "child-2",
        "x-dynamo-parent-session-id": "child-1",
    }


def test_codex_child_identity() -> None:
    assert canonical_dynamo_identity_headers(
        {
            "thread-id": "codex-child",
            "x-codex-parent-thread-id": "codex-root",
        }
    ) == {
        "x-dynamo-session-id": "codex-child",
        "x-dynamo-parent-session-id": "codex-root",
    }


def test_canonical_identity_takes_precedence_and_drops_self_parent() -> None:
    assert canonical_dynamo_identity_headers(
        {
            "x-dynamo-session-id": "canonical",
            "x-dynamo-parent-session-id": "canonical",
            "x-claude-code-session-id": "native-root",
        }
    ) == {"x-dynamo-session-id": "canonical"}


def test_malformed_child_does_not_fall_back_to_shared_root() -> None:
    assert (
        canonical_dynamo_identity_headers(
            {
                "x-claude-code-session-id": "root-1",
                "x-claude-code-agent-id": "malformed child",
            }
        )
        == {}
    )


def test_empty_or_missing_identity_is_not_forwarded() -> None:
    assert canonical_dynamo_identity_headers({}) == {}
    assert canonical_dynamo_identity_headers({"thread-id": "  "}) == {}
    assert canonical_dynamo_identity_headers({"x-claude-code-agent-id": "orphan"}) == {}


def test_direct_sglang_mode_never_forwards_agent_identity() -> None:
    assert SGLangEngine().identity_headers({"x-claude-code-session-id": "root-1"}) == {}
