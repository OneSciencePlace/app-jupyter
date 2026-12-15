# Session hooks

Small bash files that the entrypoint runs at the start of every session,
before JupyterLab starts. Whatever a hook exports reaches JupyterLab, its
kernels and its terminals. They live in `/app/osp/session.d/` and run in name
order.

## The image's hooks

Some Python packages start servers when a notebook calls them: Dask's
`Client()`, Ray's `ray.init()`. This image ships two hooks that set those up
for the session through the packages' own settings: the session gets its own
certificate or token, and the notebook does not change. Each does nothing
unless its package is installed.

| Hook | Package | What it sets up |
|---|---|---|
| `50-dask-tls.sh` | Dask (`distributed`) | TLS with a certificate made for the session |
| `50-ray-token.sh` | Ray (2.52 or later) | token authentication with a token made for the session |

Dask's dashboard (`0.0.0.0:8787`) is left as it is;
`LocalCluster(dashboard_address=None)` turns it off.

## Adding your own

In an image built on app-jupyter, put hooks in a `session.d/` folder beside
`requirements.txt`. `install.sh` adds them to the image; it warns (and goes
on) when one replaces a hook the image has, or is not valid bash: a session
fails to start on a hook that is not. Name them
`NN-what.sh`: `NN` sets the order (the image's own use `50`; use `60` or more
to run after them).

A hook should:

- **do nothing when its package is absent.** Start with
  `if osp_has_module <python module>; then ... fi` (`osp_has_module` is
  defined by the entrypoint).
- **put the files it makes in `$OSP_APP_SOCK_DIR`**, the session directory.
- **keep what the job set.** Use `"${NAME:-default}"`, so an app definition
  can still choose otherwise.
- **be quick and quiet.** One line on stdout saying what it set up.

It is sourced by bash with `set -eu` and `umask 077`: an unset variable or a
failing command stops the session from starting. Names starting with `_` are
free for its own use.

## Worked example: `50-dask-tls.sh`

```bash
if osp_has_module distributed; then                 # 1. only if Dask is installed
    _dask="$OSP_APP_SOCK_DIR/dask"                  # 2. its files in the session directory
    mkdir -p "$_dask"
    export DASK_DISTRIBUTED__COMM__REQUIRE_ENCRYPTION="${DASK_DISTRIBUTED__COMM__REQUIRE_ENCRYPTION:-True}"
    if openssl req -x509 ... -keyout "$_dask/key.pem" -out "$_dask/cert.pem" ...; then
        export DASK_DISTRIBUTED__COMM__TLS__CA_FILE="${...:-$_dask/cert.pem}" ...   # 3. paths only
        echo "[app] Dask: TLS with this session's certificate"                     # 4. one line
    else
        echo "[app] Dask: could not make a certificate; ..." >&2                   # 5. no certificate:
    fi                                                                              #    TLS stays required
fi
```

1. Dask's `distributed` package is what starts servers; plain `dask` does not.
2. The certificate and its key are made fresh every session, in
   `$OSP_APP_SOCK_DIR/dask`.
3. Dask reads `DASK_*` variables as its configuration. Requiring encryption
   and naming the certificate files is all it takes: every scheduler, worker
   and client in the session uses them.
4. The job log says the hook ran.
5. If `openssl` fails, encryption is still required but there is no
   certificate, so Dask does not start a cluster.

`50-ray-token.sh` follows the same steps with a random token
(`RAY_AUTH_MODE=token`, `RAY_AUTH_TOKEN_PATH`).

To find out whether another package can be handled this way, look in its
documentation for authentication or TLS that is switched on by environment
variables or a configuration file, and that works for a cluster started by
the notebook itself.
