FROM python:3.12-slim-bookworm

ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONUNBUFFERED=1

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates docker.io git \
    && rm -rf /var/lib/apt/lists/*

COPY polar /opt/polar
RUN python3 -m pip install --no-cache-dir setuptools \
    && python3 -m pip install --no-cache-dir --no-build-isolation -e /opt/polar

WORKDIR /opt/polar
CMD ["polar", "--help"]
