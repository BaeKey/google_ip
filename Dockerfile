# syntax=docker/dockerfile:1
FROM ghcr.io/astral-sh/uv:0.6 AS uv

FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    MALLOC_ARENA_MAX=2 \
    REANCHOR_HOME=/data \
    TZ=UTC

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        cron \
        tzdata \
    && rm -rf /var/lib/apt/lists/*

COPY --from=uv /uv /uvx /bin/

WORKDIR /app

# 先装依赖，利用 Docker 层缓存加速后续构建
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev --no-install-project

# 复制运行所需的代码与数据文件
COPY reanchor.py regions.json ./
COPY seed_keywords ./seed_keywords
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

ENV PATH="/app/.venv/bin:${PATH}"

VOLUME ["/data"]

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
