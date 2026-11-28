#!/bin/sh
# osp/install.sh <dir> - install an image's own packages and session hooks on
# top of app-jupyter, at build time, as root. In an image built FROM app-jupyter:
#
#   COPY . /tmp/osp/
#   RUN /app/osp/install.sh /tmp/osp
#   RUN /app/osp/finish-build.sh          # always the last RUN line
#
# <dir>/apt.txt           system packages, one or more per line: Debian names,
#                         as the image is python:3.14-slim (Debian 13).
#                         Only for system libraries and tools: Python packages
#                         installed with apt would land in the OS's Python, not
#                         the one JupyterLab and its kernels use.
# <dir>/requirements.txt  Python packages, in pip's requirements format.
# <dir>/session.d/*.sh    session hooks, added to /app/osp/session.d/: sourced
#                         by the entrypoint at every session start
#                         (/app/osp/session.d/README.md).
#
# All three are optional; '#' starts a comment in the two lists. pip installs
# under the constraints in /app/osp/constraints.txt, which hold JupyterLab,
# Jupyter Server, the kernel and their plumbing at the versions this image was
# built and validated with. If a package needs other versions of them, this
# script says so with pip's explanation and installs without the constraints:
# the image then runs Jupyter software app-jupyter was not tested with.
#
# Nothing here fails the build on its own account (osp-ops plan D-13: image
# authors are not stopped at build time): it prints a WARNING instead. The
# build still fails when apt-get or pip cannot install what was asked for.
set -u

warn() { printf 'install.sh: WARNING: %s\n' "$*" >&2; }

dir=${1:?usage: install.sh <directory holding apt.txt and/or requirements.txt>}
constraints=/app/osp/constraints.txt

[ "$(id -u)" = 0 ] || warn "not running as root (a USER line before it?): apt-get and pip will probably fail"
[ -d "$dir" ] || { echo "install.sh: no directory $dir" >&2; exit 1; }

# --- system packages ---------------------------------------------------------
if [ -f "$dir/apt.txt" ]; then
    pkgs=$(sed -e 's/#.*//' "$dir/apt.txt" | tr -s ' \t\r' '\n\n\n' | sed '/^$/d')
    if [ -n "$pkgs" ]; then
        for p in $pkgs; do
            case $p in
                -*|*[!a-z0-9.+:=~-]*)
                    warn "apt.txt: '$p' is not a Debian package name; passed to apt-get as written" ;;
            esac
        done
        echo "[install] apt.txt:" $pkgs
        apt-get update || exit 1
        # shellcheck disable=SC2086  # one word per package
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $pkgs || exit 1
        rm -rf /var/lib/apt/lists/*
    fi
fi

# --- Python packages ---------------------------------------------------------
if [ -f "$dir/requirements.txt" ] && sed -e 's/#.*//' "$dir/requirements.txt" | grep -q '[^[:space:]]'; then
    echo "[install] requirements.txt"
    if ! PIP_ROOT_USER_ACTION=ignore PIP_DISABLE_PIP_VERSION_CHECK=1 \
            pip install --no-cache-dir -c "$constraints" -r "$dir/requirements.txt"; then
        warn "pip could not install requirements.txt under $constraints (its reasons are above).
  If it names jupyterlab, jupyter-server, ipykernel, tornado, pyzmq or another
  package in that file, one of your packages needs a different version of the
  Jupyter software than app-jupyter provides. Installing without the
  constraints: the image will run Jupyter software app-jupyter was not tested
  with, and finish-build.sh will list what moved."
        PIP_ROOT_USER_ACTION=ignore PIP_DISABLE_PIP_VERSION_CHECK=1 \
            pip install --no-cache-dir -r "$dir/requirements.txt" || exit 1
    fi
fi

# --- session hooks -----------------------------------------------------------
if [ -d "$dir/session.d" ]; then
    for h in "$dir"/session.d/*.sh; do
        [ -f "$h" ] || continue
        name=${h##*/}
        case $name in
            *[!A-Za-z0-9._-]*)
                warn "session.d/$name: a name with characters other than letters, digits, '.', '_' and '-'" ;;
        esac
        if [ -e "/app/osp/session.d/$name" ]; then
            warn "session.d/$name replaces the image's hook of that name: what it did (see /app/osp/session.d/README.md) is now up to yours"
        fi
        bash -n "$h" || warn "session.d/$name: not valid bash (above): sessions will fail when the entrypoint sources it"
        install -m 0644 "$h" "/app/osp/session.d/$name" || exit 1
        echo "[install] session hook $name"
    done
fi
echo "[install] done"
