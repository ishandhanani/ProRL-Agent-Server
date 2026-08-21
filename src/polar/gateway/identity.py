"""Strict coding-agent identity mapping for the Dynamo inference backend."""

from __future__ import annotations

from collections.abc import Mapping

_DYNAMO_SESSION_ID = "x-dynamo-session-id"
_DYNAMO_PARENT_SESSION_ID = "x-dynamo-parent-session-id"
_CLAUDE_ROOT_ID = "x-claude-code-session-id"
_CLAUDE_CHILD_ID = "x-claude-code-agent-id"
_CLAUDE_PARENT_ID = "x-claude-code-parent-agent-id"
_CODEX_THREAD_ID = "thread-id"
_CODEX_PARENT_ID = "x-codex-parent-thread-id"
_MAX_IDENTITY_BYTES = 1024


def canonical_dynamo_identity_headers(headers: Mapping[str, str]) -> dict[str, str]:
    """Map recognized native identity to Dynamo's two canonical headers.

    The precedence and parent rules mirror Dynamo's HTTP boundary. Invalid
    values suppress identity instead of falling back to a shared root.
    """

    lowered = {str(name).lower(): str(value) for name, value in headers.items()}

    canonical_present, session_id = _identity_value(lowered, _DYNAMO_SESSION_ID)
    if canonical_present:
        if session_id is None:
            return {}
        parent_present, parent_id = _identity_value(lowered, _DYNAMO_PARENT_SESSION_ID)
        if parent_present and parent_id is None:
            return {}
        return _canonical_headers(session_id, parent_id)

    claude_present, root_id = _identity_value(lowered, _CLAUDE_ROOT_ID)
    if claude_present:
        if root_id is None:
            return {}
        child_present, child_id = _identity_value(lowered, _CLAUDE_CHILD_ID)
        if child_present and child_id is None:
            return {}
        session_id = child_id if child_present else root_id
        assert session_id is not None

        parent_id: str | None = None
        if session_id != root_id:
            parent_present, explicit_parent = _identity_value(lowered, _CLAUDE_PARENT_ID)
            if parent_present and explicit_parent is None:
                return {}
            parent_id = explicit_parent or root_id
        return _canonical_headers(session_id, parent_id)

    codex_present, thread_id = _identity_value(lowered, _CODEX_THREAD_ID)
    if codex_present:
        if thread_id is None:
            return {}
        parent_present, parent_id = _identity_value(lowered, _CODEX_PARENT_ID)
        if parent_present and parent_id is None:
            return {}
        return _canonical_headers(thread_id, parent_id)

    return {}


def _identity_value(headers: Mapping[str, str], name: str) -> tuple[bool, str | None]:
    if name not in headers:
        return False, None
    value = headers[name].strip()
    if not value or len(value.encode("utf-8")) > _MAX_IDENTITY_BYTES:
        return True, None
    if any(ord(char) < 0x21 or ord(char) > 0x7E for char in value):
        return True, None
    return True, value


def _canonical_headers(session_id: str, parent_id: str | None) -> dict[str, str]:
    result = {_DYNAMO_SESSION_ID: session_id}
    if parent_id is not None and parent_id != session_id:
        result[_DYNAMO_PARENT_SESSION_ID] = parent_id
    return result
