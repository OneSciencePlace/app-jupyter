#!/bin/sh
# osp/finish-build.sh - the last RUN line of app-jupyter's Dockerfile and of
# every image built FROM it:
#
#   RUN /app/osp/finish-build.sh
#
# It looks the image over and prints a WARNING for each problem it finds,
# then strips setuid and setgid bits (OSP_KEEP_SETUID=1 keeps them). It never
# fails the build. Read the warnings: they mean a session that will not start.
#
#   1. debugpy: whether it is installed (ipykernel's dependency), and so
#      whether JupyterLab offers its debugger;
#   2. the Jupyter server, kernel and transport at the versions app-jupyter
#      was built with (/app/osp/constraints.txt);
#   3. Jupyter Server can listen on a Unix socket (--ServerApp.sock): without
#      it no session starts;
#   4. pip's dependency check;
#   5. what the session files in /app/web need (the kit's check-deps.sh), and
#      openssl, which makes each session's Dask certificate;
#   6. the session hooks (/app/osp/session.d) are valid bash;
#   7. setuid and setgid bits stripped, unless the build sets
#      OSP_KEEP_SETUID=1.
set -u

warnings=0
warn() { printf 'finish-build.sh: WARNING: %s\n' "$*" >&2; warnings=$((warnings + 1)); }

root=1
if [ "$(id -u)" != 0 ]; then
    root=
    warn "not running as root (a USER line before it?): step 7 changes nothing in the image"
fi

echo "[finish] 1. debugpy"
if pip show -q debugpy >/dev/null 2>&1; then
    echo "[finish]    installed: JupyterLab offers its debugger"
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

echo "[finish] 7. setuid and setgid bits"
if [ "${OSP_KEEP_SETUID:-}" = 1 ]; then
    echo "[finish]    kept (OSP_KEEP_SETUID=1)"
elif [ -n "$root" ]; then
    find / -xdev -type f -perm /6000 -exec chmod a-s {} + 2>/dev/null || true
    echo "[finish]    stripped"
fi

if [ "$warnings" = 0 ]; then
    echo "[finish] ok"
else
    echo "[finish] done, with $warnings warning(s) (above)"
fi
exit 0
