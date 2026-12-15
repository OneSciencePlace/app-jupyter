# shellcheck shell=bash
# 50-ray-token.sh - Ray: token authentication for the session's clusters, with
# a token made for this session. Sourced by entrypoint.sh at every session start
# (see README.md here).
#
# A random token, made now, in the session directory; RAY_AUTH_MODE=token (Ray
# accepts only that exact word) and RAY_AUTH_TOKEN_PATH pointing at the file.
# Clusters this session starts, and its own clients, use it; notebooks need no
# change. Token authentication needs Ray 2.52 or later. Only the file's path
# goes into the environment. A job that sets RAY_AUTH_MODE, RAY_AUTH_TOKEN or
# RAY_AUTH_TOKEN_PATH itself keeps its values.
#
# Nothing to do unless Ray is installed.
if osp_has_module ray; then
    export RAY_AUTH_MODE="${RAY_AUTH_MODE:-token}"
    if [ -z "${RAY_AUTH_TOKEN:-}" ] && [ -z "${RAY_AUTH_TOKEN_PATH:-}" ]; then
        _ray="$OSP_APP_SOCK_DIR/ray"
        mkdir -p "$_ray"
        od -An -tx1 -N32 /dev/urandom | tr -d ' \n' > "$_ray/auth_token"
        export RAY_AUTH_TOKEN_PATH="$_ray/auth_token"
    fi
    echo "[app] Ray: token authentication ($RAY_AUTH_MODE)"
fi
