# ProRL / Polar × Dynamo exploration

Date: 2026-08-21

## Baselines

| Repository | Checkout | Revision | Branch | Initial modifications |
|---|---|---|---|---|
| Dynamo | `/home/ubuntu/dynamo-wt/pro-rl-integration-base` | `a6261680a974ca7c74dcf49592a7376d7de99380` | detached from `origin/main` | none |
| ProRL Agent Server (Polar) | `/home/ubuntu/pro-rl-agent-server-wt/dynamo-integration` | `6a1ead6bfac054fce6c1e62d1a77b330d96c58db` | `idhanani/dyn-pro-rl-integration`, based on `stable` | none |

The primary `/home/ubuntu/dynamo` checkout is older and contains unrelated user files. It is not used as evidence or as an edit target.

## Current request paths

### Harness → Dynamo

- Claude Code sends `x-claude-code-session-id` for the root, `x-claude-code-agent-id` for a child, and `x-claude-code-parent-agent-id` for a nested child's immediate parent. Dynamo maps the effective child ID to `agent_context.session_id` and the immediate parent to `agent_context.parent_session_id`; a top-level child falls back to the root as parent (`lib/llm/src/protocols/agents.rs:11-114`).
- Codex sends `thread-id` for the effective thread and `x-codex-parent-thread-id` for the parent. Dynamo maps those to the same canonical agent context (`lib/llm/src/protocols/agents.rs:15-16`, `lib/llm/src/protocols/agents.rs:38-43`).
- Canonical `x-dynamo-session-id` and `x-dynamo-parent-session-id` take precedence over native headers (`lib/llm/src/protocols/agents.rs:19-20`, `lib/llm/src/protocols/agents.rs:71-114`).
- Both OpenAI chat and Anthropic handlers extract the context from HTTP headers before preprocessing (`lib/llm/src/http/service/openai.rs:1951-2003`, `lib/llm/src/http/service/anthropic.rs:294-316`).

### Harness → Polar → SGLang

- Polar accepts OpenAI, Anthropic, Google, and Responses requests at the FastAPI wildcard boundary, records all inbound headers for API/session detection, transforms the body to an OpenAI chat request, and calls one `InferenceClient` (`src/polar/gateway/server.py:609-668`).
- The upstream call is always non-streaming `POST /v1/chat/completions`; Polar synthesizes a client stream after receiving the full response (`src/polar/gateway/proxy.py:107-136`, `src/polar/gateway/server.py:704-768`).
- The current upstream headers are only `Content-Type: application/json`; harness identity is dropped (`src/polar/gateway/proxy.py:121-126`).
- SGLang mode asks for `return_prompt_token_ids` and `return_meta_info`, then normalizes prompt IDs, completion IDs, and sampled-token logprobs into Polar's canonical shape (`src/polar/gateway/engine.py:75-137`).
- Polar's pause/resume endpoints gate new calls locally and drain in-flight inference. They do not call engine administration routes (`src/polar/gateway/proxy.py:138-171`, `src/polar/gateway/server.py:436-456`).
- Rollout dispatch retries gateway-node placement in Polar (`src/polar/rollout/pipeline.py:165-214`). Engine-level request retry/failover remains Dynamo's responsibility once the request enters Dynamo.

### Harness → Polar → Dynamo → SGLang (selected)

- Polar keeps the same OpenAI chat boundary and sends `POST /v1/chat/completions` to the Dynamo frontend. This preserves Dynamo model routing, request preprocessing, fault handling, and the configured router instead of bypassing the frontend with a direct worker call.
- At the Polar HTTP boundary, recognized native headers are converted to the two canonical Dynamo headers. Only `Content-Type`, `x-dynamo-session-id`, and (when valid and different) `x-dynamo-parent-session-id` are sent upstream. Authorization, API keys, arbitrary client headers, and Polar rollout IDs are not forwarded.
- Dynamo mode requests sampled-token logprobs plus `nvext.extra_fields` for `prompt_token_ids`, `completion_token_ids`, and `prompt_logprobs`. Polar normalizes the three response surfaces into its existing canonical training shape; downstream storage, trace construction, and Slime schemas remain unchanged.
- Client streaming behavior remains Polar's existing synthetic stream. The Polar→Dynamo request remains non-streaming, so the Dynamo response extension is aggregated once and normalized before persistence.

## Decisions

1. **Can Polar forward native identity unchanged?** Not currently. Its upstream request drops every inbound header except the newly constructed content type. Forwarding native headers unchanged would also make the upstream allowlist larger and would duplicate Dynamo's mapping policy.
2. **Where should identity be captured and propagated?** Capture it at `proxy_request` before request transformation, map it with Dynamo-equivalent precedence and parent rules, then explicitly thread the resulting canonical header dictionary through both non-streaming and streaming handlers into `InferenceClient.completion`.
3. **Where does Polar keep the rollout/sample ID?** `RolloutManager` creates a distinct `sk-polar-<uuid>` API/session ID (`src/polar/rollout/manager.py:196-205`). The gateway resolves it from the injected API key (`src/polar/gateway/session.py:194-244`), stores completions under it, and emits it in Polar completion metadata (`src/polar/gateway/server.py:371-377`, `src/polar/gateway/storage.py:78-139`). It remains Polar metadata and is never used as a Dynamo session or parent ID.
4. **Can Polar create exact `input_ids` for Dynamo `/generate`?** No. Polar's gateway transformer produces OpenAI messages, not the installed model's rendered prompt tokens, and the gateway has no model tokenizer. Dynamo `/generate` requires non-empty token input and a native SGLang streaming response. Re-tokenizing decoded text would violate exact trajectory accounting.
5. **Which current Dynamo interface returns all Polar training fields?** None. OpenAI chat can return sampled-token logprobs, `nvext.completion_token_ids`, and `nvext.prompt_logprobs`, but has no supported response field for the complete rendered prompt ID sequence. `prompt_logprobs` cannot recover the first prompt token because its first position is null. `nvext.token_data` is request-side tokenizer bypass, not a response. `/generate` returns backend-native data only after the client already supplies exact input IDs. The `query_instance_id` token response is an internal split/KV-router query-only path and is not available across ordinary router modes (`lib/llm/src/kv_router/push_router.rs:541-590`).
6. **Smallest compatibility adapter?** Add one backend-neutral, opt-in Dynamo response field, `nvext.prompt_token_ids`, populated from the already-rendered `PreprocessedRequest.token_ids`, alongside the existing named `completion_token_ids` and `prompt_logprobs` fields. Add a Polar `dynamo` engine strategy that requests and normalizes these fields. This avoids raw SGLang passthrough, a second tokenization request, local tokenizer drift, and changes to the direct-SGLang path. The original exploration prompt required explicit approval before a Dynamo public API change; the user approved a Dynamo worktree change on 2026-08-21 and asked execution to continue through completion.
7. **Which RL administration routes apply?** `/v1/rl/workers` and its advertised direct administration URLs are vLLM-only. SGLang does not register with that discovery API. SGLang can expose explicitly configured `/engine/<path>` calls backed by tokenizer-manager or engine methods, including pause/continue and weight-update methods (`components/src/dynamo/sglang/engine_routes.py`, `components/src/dynamo/sglang/tests/test_engine_routes.py:211-230`). `--enable-rl` also enables SGLang's backend-specific `/engine/call_tokenizer_manager` path. This integration does not invent discovery, fan-out, pause, or weight-update semantics; Polar's current local rollout gate remains unchanged and training control stays on existing backend-specific routes.
8. **Which Dynamo components retain serving behavior?** The frontend HTTP service owns API parsing and model endpoint selection; the runtime endpoint discovery and push-router layer remove unhealthy workers and dispatch/fail over according to configured routing; `KvPushRouter` and its scheduler own KV-overlap placement and active-sequence tracking (`lib/llm/src/kv_router/push_router.rs:541-590`). Agent session affinity is derived from `AgentContext` before the KV router (`lib/llm/src/kv_router.rs:83-105`). Because Polar calls the normal frontend route and does not pin a worker, these behaviors remain active. Round-robin deployments retain round-robin behavior; KV-aware placement requires Dynamo to be configured in KV mode.

## Field contract

| Polar canonical field | Direct SGLang source | Dynamo source after selected change |
|---|---|---|
| `choice.input_token_ids` | `choice.prompt_token_ids` | `response.nvext.prompt_token_ids` |
| `choice.token_ids` | SGLang `meta_info.output_token_logprobs[*][1]` | `response.nvext.completion_token_ids` |
| `choice.logprobs.content[*].token_id` | stamped from normalized completion IDs | Dynamo OpenAI logprob entry or stamped from `completion_token_ids` |
| `choice.logprobs.content[*].logprob` | OpenAI/SGLang sampled-token logprob | Dynamo OpenAI sampled-token logprob |
| prompt logprobs | SGLang response metadata where requested | `response.nvext.prompt_logprobs` retained in the normalized response |

Polar's `Trace` and Slime adapter contracts are not changed: prompt IDs and response IDs remain exact integer arrays and every trainable response token retains one aligned sampled-token logprob (`src/polar/trajectory/models.py:89-123`, `src/polar/trajectory/builder/record_utils.py:23-140`).

## Dynamo RL capability audit and non-duplication check

The selected change was checked against the full current RL surface, not only the chat handler:

| Existing capability | Current contract | Why it does not duplicate `prompt_token_ids` response opt-in |
|---|---|---|
| `nvext.token_data` | Request-side exact token input that bypasses frontend tokenization (`lib/llm/src/protocols/common/extensions.rs:197-215`, `lib/llm/src/preprocessor.rs:2975-3001`). | Polar starts with harness messages and does not possess the authoritative model-rendered token sequence. This is an input, not a response field. |
| `nvext.extra_fields` | Opt-in named response fields including completion IDs, prompt logprobs, routed experts, engine data, worker/timing data. | The selector has no complete prompt-token-ID field. Prompt logprobs start with null and cannot reconstruct token zero. Raw `engine_data` is backend-specific and is not a stable cross-backend contract. |
| SGLang `/generate` | Native token-in, streaming token-out SGLang API routed through the frontend. | It requires exact non-empty `input_ids` before inference. Polar's message transformer cannot produce those IDs. |
| Generic `/inference/v1/generate` | Dynamo token-in/token-out engine API. | It also requires pre-tokenized input and does not solve message rendering. |
| `query_instance_id` annotation | Internal query-only KV/split-router path returning selected worker and token data without execution. | It is router-mode-specific, changes a generation into a selection query, and is not the normal RL completion contract. Using it would require a second request and would not work across all supported router modes. |
| SGLang metadata upload | `nvext.metadata_upload.url` uploads cumulative backend `meta_info` per choice when `--enable-rl` is set. | It is an out-of-band SGLang-only backend payload, omits inline metadata, and is intentionally not a stable cross-backend response schema. |
| `/v1/rl/workers` | Dedicated-port, read-only discovery. The frontend finds live `dyn://<namespace>.<component>.rl` endpoints, asks each for `method=routes`, and returns direct system URLs and advertised routes (`lib/rl/src/lib.rs:4-16`, `lib/rl/src/lib.rs:189-214`, `lib/rl/src/lib.rs:216-379`). | Current workers publish the `rl` endpoint only for RL-enabled vLLM (`components/src/dynamo/vllm/worker_factory.py:1128-1145`, `components/src/dynamo/vllm/worker_factory.py:1390-1396`). Discovery does not run inference, proxy administration, tokenize prompts, or fan out mutations. |
| vLLM engine administration | Direct system routes for liveness, pause/resume, cache flush, abort, disk/distributed/tensor weight updates, weight-group lifecycle/version, and optional LoRA load/unload (`components/src/dynamo/vllm/worker_factory.py:1712-1772`). | These are worker lifecycle/control operations, not response shaping. Polar must call a selected worker's system URL separately if it later owns vLLM weight orchestration. |
| SGLang built-in administration | Direct system routes for profiling, memory release/resume, disk/tensor/distributed/IPC weight updates, weight version, optional elastic EP, and model taints (`components/src/dynamo/sglang/request_handlers/handler_base.py:978-1020`). | These are direct backend-specific controls. SGLang does not advertise them through `/v1/rl/workers`. |
| SGLang configured engine routes | Trusted opt-in exposure of an engine or tokenizer-manager method as `/engine/<path>` (`components/src/dynamo/sglang/backend_args.py:141-159`, `components/src/dynamo/sglang/engine_routes.py`). | Configuration can expose methods such as pause/continue or a distributed weight update, but there is deliberately no catch-all tokenizer-manager route and no frontend render-response contract (`components/src/dynamo/sglang/tests/test_engine_routes.py:203-230`). |
| Dynamo Snapshot and memory occupation | Backend lifecycle controllers pause, release memory, checkpoint/restore, and resume. | This is deployment lifecycle, not rollout token accounting. |
| Model Express, LoRA, routed experts, and cache salt | Weight distribution, adapter placement, MoE telemetry, and cache partitioning. | These remain available around the selected normal frontend request; none carry the missing canonical prompt ID array. |

Agent identity is orthogonal to all RL fields and routes. It enters from approved HTTP headers, becomes `AgentContext`, and affects affinity/routing. It is not accepted from the Polar rollout ID, `nvext`, engine administration bodies, or trainer metadata. The proposed response field therefore does not duplicate or overload an identity/control-plane surface.

## Validation plan

- Polar unit/integration tests: root, top-level child, nested child, malformed/self-parent identity, canonical precedence, missing identity, strict upstream header allowlist, Dynamo request fields, response normalization, streaming propagation, direct-SGLang regression, and canonical trajectory equivalence.
- Dynamo tests: response-field parsing, chat response aggregation, no opt-in/no field, exact prompt IDs, and existing completion/prompt-logprob regression coverage.
- Teleport cluster: deploy or revive the smallest available Dynamo+SGLang stack in `idhanani-dynamo`; run one fixed direct-SGLang request and the same request through Polar→Dynamo; compare prompt IDs, completion IDs, token count, and sampled-token logprobs exactly; issue root/child/nested requests and inspect Dynamo JSONL trace identity.
- ThunderAgent: run one small child-agent program through Polar→Dynamo and confirm the child is independently routed with the immediate parent attached. No ThunderAgent scheduler policy or feature is added.
- Overhead: measure at least 100 fixed fake-upstream gateway calls for adapter overhead and a small real cluster sample for end-to-end latency; report p50/p99 for direct Polar→SGLang and Polar→Dynamo→SGLang without claiming a performance win.

## Known limits

- The selected path is single-choice because Dynamo's named completion token ID field is defined for one prompt and one generated choice.
- Prompt logprob parity on SGLang is reliable for aggregated deployments; Dynamo's current guide does not claim parity-complete disaggregated SGLang prompt logprobs.
- SGLang engine administration remains backend-specific and undiscovered. This integration only changes rollout inference and identity propagation.
- Polar continues to buffer upstream generation before synthesizing harness streaming responses.
