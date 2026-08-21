FROM node:22-bookworm-slim AS node

FROM python:3.12-slim-bookworm

COPY --from=node /usr/local/ /usr/local/

ENV DEBIAN_FRONTEND=noninteractive \
    HOME=/home/polar \
    NPM_CONFIG_PREFIX=/home/polar/.local \
    NPM_CONFIG_UPDATE_NOTIFIER=false \
    PATH=/home/polar/.local/bin:/home/polar/.venv/bin:${PATH}

RUN apt-get update \
    && apt-get install -y --no-install-recommends bash ca-certificates curl git sudo \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -s /bin/bash polar \
    && echo 'polar ALL=(ALL) NOPASSWD:ALL' >> /etc/sudoers \
    && mkdir -p /polar/session /home/polar/.local /home/polar/.venv \
    && chown -R polar:polar /polar/session /home/polar

USER polar
RUN npm install -g @openai/codex@0.125.0

WORKDIR /polar/session
