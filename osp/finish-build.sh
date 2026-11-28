#!/bin/sh
# osp/finish-build.sh - the last RUN line of app-jupyter's Dockerfile and of
# every image built FROM it:
#
#   RUN /app/osp/finish-build.sh
#
# It strips setuid and setgid bits (a default an image may turn off), then
# looks the image over and prints a WARNING for each problem it finds. It
# never fails the build (osp-ops plan D-13: image authors are not stopped at
# build time); what decides whether an image is offered on shared-account
# systems is its validation (part B). Read the warnings: most of them mean a
# session that will not start, or protections an image's users lose.
#
#   1. debugpy: installed (ipykernel's dependency), so JupyterLab offers its
#      debugger; a warning about what turning it on exposes;
#   2. the Jupyter server, kernel and transport at the versions app-jupyter
#      was built with (/app/osp/constraints.txt);
#   3. Jupyter Server can listen on a Unix socket (--ServerApp.sock): without
#      it no session starts;
#   4. pip's dependency check;
#   5. what the session files in /app/web need (the kit's check-deps.sh), and
#      openssl, which makes each session's Dask certificate;
#   6. the session hooks (/app/osp/session.d) are valid bash, and Ray, if
#      installed, is 2.52 or later (before that it has no authentication);
#   7. app-jupyter's own files -- the entrypoint, /app/web/, the build tools,
#      its hooks, the constraints -- are the ones it was built with
#      (/app/osp/manifest.sha256);
#   8. setuid and setgid bits stripped (S-7), unless the build sets
#      OSP_KEEP_SETUID=1: /etc/passwd is group-writable in this image, and
#      under Docker without no-new-privileges a setuid program plus a
#      writable passwd is a way to root inside the container. Setuid files
#      fail the image's validation.
set -u

warnings=0
warn() { printf 'finish-build.sh: WARNING: %s\n' "$*" >&2; warnings=$((warnings + 1)); }

root=1
if [ "$(id -u)" != 0 ]; then
    root=
    warn "not running as root (a USER line before it?): step 8 cannot strip setuid and setgid bits"
fi

echo "[finish] 1. debugpy"
if pip show -q debugpy >/dev/null 2>&1; then
    warn "debugpy is installed, so JupyterLab offers its debugger. Turning it on makes the kernel listen on a TCP port on the node's loopback, with no login, until the kernel restarts: any process on the node can then attach to that kernel, pause it and read its variables. The user's choice; say so in your README."
else
    echo "[finish]    not installed: JupyterLab offers no debugger"
fi

echo "[finish] 2. Jupyter versions"
python3 /app/osp/jupyter_pins.py check /app/osp/constraints.txt \
    || warn "the Jupyter server, kernel or transport differ from app-jupyter's (above): this image runs Jupyter software app-jupyter was not tested with"

echo "[finish] 3. Jupyter Server on a Unix socket"
if jupyter-lab --help-all 2>/dev/null | grep -q -- '--ServerApp.sock='; then
    echo "[finish]    --ServerApp.sock"
else
    warn "Jupyter Server has no --ServerApp.sock: no session of this image will start"
fi

echo "[finish] 4. pip check"
_broken=$(PIP_DISABLE_PIP_VERSION_CHECK=1 pip check 2>&1 \
    | grep -v -e '^No broken requirements found' \
              -e '^ipykernel [^ ]* requires debugpy, which is not installed\.$' || true)
if [ -n "$_broken" ]; then
    printf '%s\n' "$_broken" >&2
    warn "installed packages need versions that are not installed (above)"
fi

echo "[finish] 5. session files and tools"
# The kit's check-deps.sh prints its own WARNING lines (and, before kit 1.2.0,
# exits 1 instead).
if ! _deps=$(/app/web/check-deps.sh 2>&1) || printf '%s\n' "$_deps" | grep -q WARNING; then
    printf '%s\n' "$_deps" >&2
    warn "the image lacks what the session files need (above): sessions will fail at start-up"
else
    printf '%s\n' "$_deps"
fi
if command -v openssl >/dev/null; then
    echo "[finish]    openssl"
else
    warn "openssl is missing: the Dask hook cannot make a session certificate, so Dask clusters will not start"
fi

echo "[finish] 6. session hooks"
for _h in /app/osp/session.d/*.sh; do
    [ -f "$_h" ] || continue
    if bash -n "$_h"; then
        echo "[finish]    ${_h##*/}"
    else
        warn "${_h##*/} is not valid bash (above): sessions will fail when the entrypoint sources it"
    fi
done
python3 - <<'PY' || warn "Ray older than 2.52 (above) has no authentication: a cluster started in a session lets anyone on the node run code in it, and the Ray hook does nothing"
import importlib.metadata as md, sys
try:
    v = md.version("ray")
except md.PackageNotFoundError:
    sys.exit(0)
from packaging.version import Version
if Version(v) < Version("2.52.0"):
    print(f"finish-build.sh: ray {v} (token authentication came in 2.52.0)", file=sys.stderr)
    sys.exit(1)
print(f"[finish]    ray {v}: token authentication available")
PY

echo "[finish] 7. app-jupyter's own files"
if [ -f /app/osp/manifest.sha256 ]; then
    if _bad=$(cd / && sha256sum -c --quiet /app/osp/manifest.sha256 2>&1); then
        echo "[finish]    $(grep -c . /app/osp/manifest.sha256) files as app-jupyter built them"
    else
        printf '%s\n' "$_bad" >&2
        warn "files of app-jupyter were changed (above): the image may run without the protections they give (the session directory, PYTHONNOUSERSITE, the session hooks); its validation shows what is left"
    fi
else
    warn "/app/osp/manifest.sha256 is missing: app-jupyter's own files cannot be checked"
fi

echo "[finish] 8. setuid and setgid bits"
if [ "${OSP_KEEP_SETUID:-}" = 1 ]; then
    echo "[finish]    kept (OSP_KEEP_SETUID=1)"
elif [ -n "$root" ]; then
    find / -xdev -type f -perm /6000 -exec chmod a-s {} + 2>/dev/null || true
fi
_left=$(find / -xdev -type f -perm /6000 2>/dev/null | head -5)
if [ -n "$_left" ]; then
    printf '%s\n' "$_left" >&2
    warn "setuid/setgid files (above): the image fails its validation (part B), so it is not offered on shared-account systems"
else
    echo "[finish]    none"
fi

if [ "$warnings" = 0 ]; then
    echo "[finish] ok"
else
    echo "[finish] done, with $warnings warning(s) (above)"
fi
exit 0
