# syntax=docker/dockerfile:1
# One image with three entry points (ADR-0014):
#   giv-api               the API (default)
#   giv-worker            the outbox relay
#   giv-job <name>        one scheduled job, run by a Container Apps job
# Build from the repository root: docker build -f deploy/Dockerfile .

FROM ghcr.io/astral-sh/uv:0.14 AS uv

FROM python:3.14-slim AS build
COPY --from=uv /uv /usr/local/bin/uv
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never
WORKDIR /app
# Dependencies first, so code changes do not rebuild this layer.
COPY pyproject.toml uv.lock README.md ./
RUN uv sync --locked --no-dev --no-install-project
COPY src ./src
RUN uv sync --locked --no-dev --no-editable

FROM python:3.14-slim AS runtime
RUN groupadd --system giv && useradd --system --gid giv --home-dir /app --no-create-home giv
WORKDIR /app
COPY --from=build --chown=giv:giv /app/.venv /app/.venv
ENV PATH="/app/.venv/bin:${PATH}" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    GIV_API_HOST=0.0.0.0
USER giv
EXPOSE 8000
CMD ["giv-api"]
