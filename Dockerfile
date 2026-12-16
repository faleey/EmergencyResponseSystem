# Builds and runs the board as a release. See "Run on the internet" in README.md.
# Keep the Elixir and Erlang versions the same as in .tool-versions.
FROM hexpm/elixir:1.20.5-erlang-29.2-debian-trixie-20261123-slim AS build

RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential ca-certificates git \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app
ENV MIX_ENV=prod
RUN mix local.hex --force && mix local.rebar --force

COPY mix.exs mix.lock ./
RUN mix deps.get --only prod
COPY config/config.exs config/prod.exs config/
RUN mix deps.compile && mix assets.setup

COPY lib lib
COPY priv priv
COPY assets assets
RUN mix compile && mix assets.deploy

COPY config/runtime.exs config/
RUN mix release

FROM debian:trixie-20261123-slim

RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates curl libncurses6 libsctp1 libstdc++6 openssl tzdata \
  && rm -rf /var/lib/apt/lists/*

RUN useradd --system --uid 1000 --home-dir /app board \
  && install -d -o board -g board /data
WORKDIR /app
COPY --from=build --chown=board:board /app/_build/prod/rel/emergency_response ./

USER board
ENV LANG=C.UTF-8 PHX_SERVER=true RELEASE_DISTRIBUTION=none PUBLIC_SCHEME=https DATA_DIR=/data
VOLUME /data
EXPOSE 4000
# Docker shows whether the board is up; docker-compose.yml starts Caddy only then.
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
  CMD curl -fsS -o /dev/null "http://127.0.0.1:${PORT:-4000}/health" || exit 1
CMD ["bin/emergency_response", "start"]
