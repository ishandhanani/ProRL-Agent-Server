# Dynamo + Polar + Slime one-step E2E

This fixture is the minimal cluster validation used for the Dynamo integration. It runs one Qwen3-4B Polar trajectory through Dynamo, performs one Slime GRPO optimizer step, saves a Megatron checkpoint, streams the updated weights back to the Dynamo SGLang worker, and verifies native `/generate` at weight version 2.

The data path is:

```text
Slime rollout manager -> Polar gateway/rollout -> Dynamo OpenAI frontend
Slime trainer         -> Dynamo /engine weight controls -> SGLang worker
```

`dynamo.yaml` exposes only the SGLang administrative routes Slime needs. `trainer.yaml` is intentionally a one-GPU/one-sample test; its local attention shim handles that single packed sequence while retaining Transformer Engine checkpoint-compatible layers. It is not a general training configuration.

The full trainer image can be rebuilt with `trainer.Dockerfile`. `trainer-patch.Dockerfile` reproduces the validated thin layer containing the Slime weight-group teardown fix on top of the immutable base trainer image. The final manifests pin both trainer and Dynamo images by digest.

Before creating the trainer pod, create `prorl-slime-20260821a-files` from `trainer-run.sh`, `polar-config.yaml`, and `prompt.jsonl`. The run writes logs, trajectories, request traces, and checkpoints under `/shared/test-artifacts/prorl-slime-20260821a` on the `shared-model-cache` PVC.
