ARG TRAINER_IMAGE=docker.io/ishandhanani/slime@sha256:551d2e6c49b299a38a70845c564d6de278386f0566a107383349ff9c63e6965a
FROM ${TRAINER_IMAGE}

COPY slime/train.py /root/slime/train.py
COPY slime/slime/ray/actor_group.py /root/slime/slime/ray/actor_group.py
COPY slime/slime/backends/megatron_utils/actor.py /root/slime/slime/backends/megatron_utils/actor.py
COPY slime/tests/test_actor_group_teardown.py /root/slime/tests/test_actor_group_teardown.py

RUN cd /root/slime \
    && python3 -m pytest -q \
        tests/test_actor_group_teardown.py \
        tests/test_external_sglang_engines.py
