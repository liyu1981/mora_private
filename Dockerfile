# Mora ad server — multi-stage build.
#
# Stage 1 compiles the release with the toolchain pinned in .tool-versions, so the
# image does not depend on whatever Erlang happens to be installed on the host.
# Stage 2 carries only the release and its shared libraries.

ARG ELIXIR_VERSION=1.20.4
ARG OTP_VERSION=27.3.4.15
ARG DEBIAN_VERSION=bookworm-20250630-slim

ARG BUILDER_IMAGE="hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}"
ARG RUNNER_IMAGE="debian:${DEBIAN_VERSION}"

FROM ${BUILDER_IMAGE} AS builder

# build-essential is needed for the NIFs in the dep tree; git for hex deps
RUN apt-get update -y \
  && apt-get install -y --no-install-recommends build-essential git ca-certificates \
  && apt-get clean && rm -rf /var/lib/apt/lists/*

WORKDIR /app

RUN mix local.hex --force && mix local.rebar --force

ENV MIX_ENV="prod"

# Dependencies first, as their own layer, so a source change does not invalidate the
# (slow) dependency build.
COPY mix.exs mix.lock ./
RUN mix deps.get --only $MIX_ENV
RUN mkdir config
# config/config.exs and config/runtime.exs are needed before deps.compile, because
# runtime.exs reads env vars that must exist at compile time for a prod release
COPY config/config.exs config/prod.exs config/runtime.exs config/${MIX_ENV}.exs config/
RUN mix deps.compile

COPY priv priv
COPY lib lib
COPY assets assets

# static assets must be digested before the release is built, or the endpoint logs a
# missing cache_manifest.json on every boot and cannot serve fingerprinted assets
RUN mix assets.deploy
RUN mix compile
RUN mix release --overwrite

# --- runtime -------------------------------------------------------------------

FROM ${RUNNER_IMAGE}

RUN apt-get update -y \
  && apt-get install -y --no-install-recommends libstdc++6 openssl libncurses5 locales ca-certificates \
  && apt-get clean && rm -rf /var/lib/apt/lists/*

# The BEAM file server needs a UTF-8 locale; without it, string handling in
# production differs from development in ways that are very hard to debug.
RUN sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && locale-gen
ENV LANG=en_US.UTF-8 LANGUAGE=en_US:en LC_ALL=en_US.UTF-8

WORKDIR /app

# run as an unprivileged user
RUN useradd --create-home --shell /bin/sh mora
RUN chown mora:mora /app
USER mora

ENV MIX_ENV="prod"
# required for the release to boot the endpoint
ENV PHX_SERVER=true

COPY --from=builder --chown=mora:mora /app/_build/prod/rel/mora ./

EXPOSE 4000

# The release runs migrations as a separate command rather than at boot: two replicas
# starting at once would race, and a failed migration should not be masked by a
# container restart. Run `bin/mora eval "Mora.Release.migrate()"` as a deploy step.
CMD ["/app/bin/mora", "start"]
