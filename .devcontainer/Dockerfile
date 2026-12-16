# The same Elixir and Erlang as .tool-versions and the Dockerfile of the release.
FROM hexpm/elixir:1.20.5-erlang-29.2-debian-trixie-20261123-slim

# inotify-tools lets the dev server reload pages when a file changes.
RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential ca-certificates curl git inotify-tools sudo \
  && rm -rf /var/lib/apt/lists/*

RUN useradd --create-home --shell /bin/bash --uid 1000 dev \
  && echo "dev ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/dev

ENV LANG=C.UTF-8
