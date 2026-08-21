ARG DYNAMO_IMAGE=docker.io/ishandhanani/dynamo-sglang@sha256:a64f9de3d5aa6fa491899ab93449cf1fe2ee07809e63c2a815dde6b681e6a5dc
FROM ${DYNAMO_IMAGE}

USER root
ENV DEBIAN_FRONTEND=noninteractive \
    CUDA_DEVICE_MAX_CONNECTIONS=1 \
    PYTHONUNBUFFERED=1 \
    TORCH_CUDA_ARCH_LIST="10.0 10.3"

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential cmake git libaio-dev libopenmpi-dev ninja-build \
        openssh-client patch pkg-config rsync \
    && rm -rf /var/lib/apt/lists/*

RUN python3 -m pip install --no-cache-dir \
        packaging pybind11 pyproject-metadata scikit-build-core setuptools wheel

ARG TRANSFORMER_ENGINE_COMMIT=c9877beb87ad7e711e1869dd0b5062167ede447a
RUN NVTE_CUDA_ARCHS="100a;103a" MAX_JOBS=24 \
    python3 -m pip install --no-cache-dir --no-build-isolation \
        "git+https://github.com/NVIDIA/TransformerEngine.git@${TRANSFORMER_ENGINE_COMMIT}"

ARG APEX_COMMIT=10417aceddd7d5d05d7cbf7b0fc2daad1105f8b4
RUN NVCC_APPEND_FLAGS="--threads 4" MAX_JOBS=24 \
    python3 -m pip install --no-cache-dir --no-build-isolation --no-deps \
        --config-settings "--build-option=--cpp_ext --cuda_ext --parallel 8" \
        "git+https://github.com/NVIDIA/apex.git@${APEX_COMMIT}"

ARG MEGATRON_COMMIT=1dcf0dafa884ad52ffb243625717a3471643e087
RUN git clone --recursive https://github.com/NVIDIA/Megatron-LM.git /root/Megatron-LM \
    && cd /root/Megatron-LM \
    && git checkout ${MEGATRON_COMMIT}

COPY slime/docker/patch/latest/megatron.patch /tmp/megatron.patch
RUN cd /root/Megatron-LM \
    && git apply /tmp/megatron.patch --3way \
    && ! grep -R -n '^<<<<<<< ' . \
    && rm /tmp/megatron.patch \
    && python3 -m pip install --no-cache-dir --no-build-isolation -e .

ENV PYTHONPATH="/root/Megatron-LM:/root/slime:/root/polar"

RUN python3 -m pip install --no-cache-dir \
        "ray[default]" accelerate anthropic blake3 blobfile datasets \
        "httpx[http2]" numba omegaconf openai pillow pylatexenc pyyaml \
        safetensors tensorboard transformers wandb xxhash zstandard pytest

COPY slime /root/slime
RUN python3 -m pip install --no-cache-dir --no-build-isolation --no-deps -e /root/slime \
    && python3 -m pip install --no-cache-dir --no-build-isolation --no-deps \
        /root/slime/slime/backends/megatron_utils/kernels/int4_qat

COPY polar /root/polar
RUN python3 -m pip install --no-cache-dir --no-build-isolation -e /root/polar \
    && python3 -m pip install --no-cache-dir --force-reinstall \
        "numpy==1.26.4" "scipy==1.14.1" \
    && cd /root/slime \
    && python3 -m pytest -q \
        tests/test_actor_group_teardown.py \
        tests/test_external_sglang_engines.py \
    && python3 train.py --help >/tmp/slime-help.txt \
    && test "$(wc -l </tmp/slime-help.txt)" -gt 2500

WORKDIR /root/slime
CMD ["/bin/bash"]
