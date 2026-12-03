# The shared session files (web/: the session contract, the token gate, the
# supervisor) come from app-template's kit image rather than a copy kept in
# this repo: a fix to them reaches this image by bumping this line.
FROM ghcr.io/onescienceplace/app-kit:1.2.0@sha256:2e9689f335d1603147bdd9b2aa4e4d646ec84769c8c923f6d15ee9dd1fd228e9 AS kit

FROM python:3.14-slim

ENV DEBIAN_FRONTEND=noninteractive

# git and curl are what people expect to have inside a notebook session.
#
# nginx and gettext-base (envsubst) are the token gate's; bash is the
# entrypoint's shell (web/supervise.sh needs `wait -n`). Debian has no
# nginx-light: its nginx package is the small build. openssl makes each
# session's Dask certificate (osp/session.d/50-dask-tls.sh), for images built
# on this one that install Dask.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl git \
        nginx gettext-base bash openssl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# The build tools every image built FROM this one uses (README, "Build your
# own Jupyter image on this one"): install.sh installs its packages,
# finish-build.sh is its last RUN line -- and this image's, below. The
# constraints hold the Jupyter server, kernel and transport at the versions
# just installed; a package that needs others is installed without them,
# with a warning.
COPY osp/ /app/osp/
RUN python3 /app/osp/jupyter_pins.py write /app/osp/constraints.txt

# debugpy stays (ipykernel's dependency), so JupyterLab offers its debugger
# (osp-ops plan D-13; until 4.6.3-osp3 this image removed it). Once a user
# turns the debugger on, ipykernel starts debugpy listening on a TCP port on
# the node's loopback, and it keeps listening until the kernel restarts. Any
# process on the node can then attach to that kernel without a token -- pause
# it, read its stack and variables -- because loopback is shared between
# sessions under Apptainer. That exposes only the user who turned it on: their
# choice, explained in the README. finish-build.sh warns that it is there.

# A .sif is read-only and Apptainer runs as the invoking user, so every path
# Jupyter and its libraries write to has to be somewhere writable. These are
# the image's fallbacks, in /tmp.
ENV HOME=/tmp \
    XDG_CACHE_HOME=/tmp/.cache \
    MPLCONFIGDIR=/tmp/matplotlib
# The JUPYTER_* paths are NOT set here: entrypoint.sh puts them in the
# session's private directory, which only exists at run time. HOME and
# XDG_CACHE_HOME, and the other caches, are moved per session at run time while
# these /tmp defaults are still in effect (web/session-env.sh, entrypoint.sh).

# JupyterLab listens on a Unix socket in the session directory; the nginx gate
# owns OSP_APP_PORT and checks the session token. OSP_APP_TOKEN_NAME stays
# `token`, the gate's default.
# OSP_APP_TOKEN_NAME is deliberately NOT an ENV here. Its value is a parameter
# name, not a secret, but BuildKit's SecretsUsedInArgOrEnv check matches on
# the word TOKEN and warns. web/session-env.sh already defaults it to `token`,
# so the ENV was redundant. The gate binds $OSP_APP_BIND, 127.0.0.1 by
# default; a local `docker run -p` needs -e OSP_APP_BIND=0.0.0.0.
ENV OSP_APP_PORT=8888
EXPOSE 8888

# /etc/passwd group-writable so entrypoint can add an entry for the runtime uid
# when run as `--user "$(id -u):0"`. Harmless otherwise, and read-only under
# Apptainer, which supplies the entry itself.
RUN chmod g=u /etc/passwd /etc/group

COPY --from=kit /app/web/ /app/web/
COPY entrypoint.sh /app/entrypoint.sh
# Explicit modes. COPY preserves the build context's permissions, so a checkout
# made under a restrictive umask yields 0600/0700 files that the runtime user --
# `docker run --user`, or any user at all under Apptainer -- cannot even read.
# Git only tracks the exec bit, so this is not something the repo can guarantee.
# (The kit's files arrive with their modes set.) osp-venv: a user's own
# packages, in an environment of their own (docs/how-it-works.md, "Users' own packages").
RUN chmod -R a+rX /app \
    && chmod 0755 /app/entrypoint.sh /app/osp/install.sh /app/osp/finish-build.sh /app/osp/osp-venv.sh \
    && ln -s /app/osp/osp-venv.sh /usr/local/bin/osp-venv

# The notebook root is the caller's working directory: Docker gets it from
# WORKDIR, Apptainer from wherever the user ran the command.
# /data is a mount point. Make it writable by whoever runs the container, so a
# run without a bind mount still works for a non-root user.
RUN mkdir -p /data && chmod 1777 /data

# A record of this image's own files -- the entrypoint, the kit's session
# files, the build tools, this image's hooks, the Jupyter constraints -- so
# that finish-build.sh, in every image built on this one, can tell that none
# of them was replaced (plan J-20).
RUN cd / && sha256sum app/entrypoint.sh app/web/* app/osp/*.sh app/osp/jupyter_pins.py \
        app/osp/constraints.txt app/osp/session.d/*.sh > app/osp/manifest.sha256 \
    && chmod 0644 app/osp/manifest.sha256

# Last: setuid and setgid bits stripped (S-7), then warnings for anything
# amiss -- debugpy, Jupyter versions, the Unix socket, pip check, what web/
# needs (the kit's check-deps.sh), the files above unchanged. It never fails
# the build (plan D-13).
RUN /app/osp/finish-build.sh

WORKDIR /data

ENTRYPOINT ["/app/entrypoint.sh"]
