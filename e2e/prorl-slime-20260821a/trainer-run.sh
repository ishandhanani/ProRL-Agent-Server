#!/usr/bin/env bash
set -euo pipefail

artifact_dir=/shared/test-artifacts/prorl-slime-20260821a
mkdir -p "$artifact_dir/slime" "$artifact_dir/checkpoints-final"
sed "s/CALLBACK_HOST/${POD_IP}/" /e2e/polar-config.yaml > /tmp/polar-config.yaml

ray stop --force >/dev/null 2>&1 || true
ray start --head \
  --node-ip-address "$POD_IP" \
  --num-gpus 1 \
  --disable-usage-stats \
  --dashboard-host 0.0.0.0 \
  --dashboard-port 8265

cd /root/slime
python3 train.py \
  --actor-num-nodes 1 \
  --actor-num-gpus-per-node 1 \
  --rollout-num-gpus 1 \
  --rollout-num-gpus-per-engine 1 \
  --rollout-external \
  --rollout-external-rollout-url http://prorl-slime-20260821a-frontend.idhanani-dynamo.svc.cluster.local:8000 \
  --rollout-external-dynamic-discovery-path dynamo_discovery.discover \
  --rollout-function-path slime_bridge.rollout.generate_rollout_polar_async \
  --custom-rm-path slime_bridge.reward.reward_func \
  --custom-reward-post-process-path slime_bridge.reward_post_process.post_process_rewards \
  --reward-key score \
  --custom-config-path /tmp/polar-config.yaml \
  --hf-checkpoint /shared/hwoo-miles/Qwen3-4B \
  --ref-load /shared/hwoo-miles/Qwen3-4B_torch_dist \
  --save "$artifact_dir/checkpoints-final" \
  --save-interval 1 \
  --prompt-data /e2e/prompt.jsonl \
  --input-key prompt \
  --label-key label \
  --metadata-key metadata \
  --num-rollout 1 \
  --rollout-batch-size 1 \
  --n-samples-per-prompt 1 \
  --rollout-max-prompt-len 1024 \
  --rollout-max-response-len 512 \
  --rollout-temperature 1 \
  --global-batch-size 1 \
  --dynamic-history \
  --num-steps-per-rollout 1 \
  --update-weights-interval 1 \
  --advantage-estimator grpo \
  --optimizer adam \
  --lr 1e-6 \
  --lr-decay-style constant \
  --weight-decay 0 \
  --adam-beta1 0.9 \
  --adam-beta2 0.95 \
  --bf16 \
  --swiglu \
  --num-layers 36 \
  --hidden-size 2560 \
  --ffn-hidden-size 9728 \
  --num-attention-heads 32 \
  --group-query-attention \
  --num-query-groups 8 \
  --use-rotary-position-embeddings \
  --disable-bias-linear \
  --normalization RMSNorm \
  --norm-epsilon 1e-6 \
  --rotary-base 1000000 \
  --vocab-size 151936 \
  --kv-channels 128 \
  --qk-layernorm \
  --tensor-model-parallel-size 1 \
  --pipeline-model-parallel-size 1 \
  --context-parallel-size 1 \
  --expert-model-parallel-size 1 \
  --expert-tensor-parallel-size 1 \
  --recompute-granularity full \
  --recompute-method uniform \
  --recompute-num-layers 1 \
  --use-dynamic-batch-size \
  --max-tokens-per-gpu 4096 \
  --log-probs-chunk-size 128 \
  --attention-dropout 0 \
  --hidden-dropout 0 \
  --accumulate-allreduce-grads-in-fp32 \
  --attention-softmax-in-fp32 \
  --spec local spec \
  --attention-backend local \
  --distributed-timeout-minutes 15 \
  2>&1 | tee "$artifact_dir/slime/train.log"
