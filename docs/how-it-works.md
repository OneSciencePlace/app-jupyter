# How app-jupyter works

The design of the image, for people changing it or building an image on it.
The shared session files it uses (the gate, the session directory, the
supervisor) are described in
[app-kit's `web/README.md`](https://github.com/OneSciencePlace/app-kit/blob/main/web/README.md),
which is also in the image at `/app/web/README.md`.

## The shape

```
browser ──▶ $OSP_APP_BIND:$OSP_APP_PORT     the gate (nginx)
                       │
                       ▼
            $OSP_APP_SOCK_DIR/app.sock      jupyter lab (its own login off)
```

The gate listens on the session's TCP port; JupyterLab listens on a Unix
socket in the session directory, `$OSP_APP_SOCK_DIR`.

## JupyterLab behind the gate

JupyterLab runs with its own token off (`--IdentityProvider.token=`) on
`$OSP_APP_SOCK_DIR/app.sock`; the gate's `/healthz` asks it for `/api`. Its
XSRF checks stay on.

JupyterLab is the session *leader* under the kit's `web/supervise.sh`:
**File > Shut Down** is a normal log-out and ends the session with status `0`,
as does **End session** in the box the kit adds to the page (the kit's
`web/README.md`, "Time left and End session");
JupyterLab or the gate dying ends it with `1`; SIGTERM with `143`.

Two settings matter behind the Satellite proxy and the gate:
`--ServerApp.trust_xheaders`, because TLS ends upstream and without it Jupyter
builds `ws://` websocket addresses on an `https://` page, which the browser
refuses; and `--ServerApp.allow_remote_access`, because Jupyter otherwise
rejects every request whose `Host` header is not `localhost`, which is every
request through the proxy.

## Kernels and the session directory

Kernels run over **Unix sockets, not TCP** (`--KernelManager.transport=ipc`).

`JUPYTER_CONFIG_DIR`, `JUPYTER_DATA_DIR`, `JUPYTER_RUNTIME_DIR` and
`IPYTHONDIR` are in the session directory, `$OSP_APP_SOCK_DIR/jupyter/…` (a
fresh directory under `/tmp`). The runtime directory holds the kernel
connection files and the kernels' sockets.

One consequence: the key that signs notebooks is new every session, so
notebook *trust* does not last, and saved HTML and JavaScript output needs its
cells run again to show.

## The debugger

JupyterLab's debugger is available: `debugpy`, which ipykernel depends on, is
installed. Turning the debugger on starts a debug server on a TCP port on the
node's loopback, which stays until the kernel restarts.

## No packages from a home directory

An app definition may mount a home directory into the session: a persistent
one per student, or a user account's own. Python would then load packages
installed there (`~/.local/lib/python3.14`, from `pip install --user`) ahead of
the image's, in JupyterLab and every kernel.

So the entrypoint sets `PYTHONNOUSERSITE=1` for JupyterLab, its kernels and
terminals, again after the session hooks run. Packages everyone needs belong
in the image; a user's own go in an environment of their own (next).

## Users' own packages: `osp-venv`

In a session, `osp-venv` (in a terminal, or `!osp-venv` in a notebook) makes a
Python environment that sees the image's packages (`--system-site-packages`),
under `$TMPDIR/osp-venvs/mine` (the job directory under the run profile, so
there is room), and registers it as a kernel, "Python 3 (mine)", for this
session. `osp-venv <name>` makes another, or reuses one that exists. In a
notebook on that kernel, `%pip install <package>` installs into it; in a
terminal, `<environment>/bin/pip install <package>` (`osp-venv` prints the
path).

- The environment lasts as long as the job directory (or a persistent home);
  the kernel entry, only this session.
- Installing needs network access from the compute node, which many compute
  sites do not give.
- If the app definition archives the whole job directory, the environment
  goes into the archive too; Tapis's archive filter can leave out `tmp/`.

## Servers a notebook starts: session hooks

Some packages start servers when a notebook calls them: Dask's `Client()`,
Ray's `ray.init()`. A **session hook**, a small bash file the entrypoint
sources at every session start, sets such a package up for the session through
its own settings. The notebook does not change.

This image has neither Dask nor Ray, but images built on it may, so it ships
the hooks for both; each does nothing unless its package is installed:

- `osp/session.d/50-dask-tls.sh`: Dask uses TLS, with a certificate made for
  the session.
- `osp/session.d/50-ray-token.sh`: Ray uses its token authentication, with a
  token made for the session (Ray 2.52 or later).

They are also the examples to copy: [`osp/session.d/README.md`](../osp/session.d/README.md)
explains how a hook is written. Dask's dashboard (`0.0.0.0:8787`) is left as
it is; `LocalCluster(dashboard_address=None)` turns it off.

## Scratch

Large temporary files go under `$TMPDIR`, which the run profile points at
`<job directory>/tmp`; caches go in a folder of the session's there
(`XDG_CACHE_HOME`, `MPLCONFIGDIR`). A scheduler's `/scratch/$USER/job.N` is a
host path Apptainer may not bind, so the entrypoint tries `$TMPDIR`, `/tmp`
and `$HOME` in turn and says on stderr which it used.

## Notebook files, and what a persistent home keeps

The notebook root is the working directory: `/data` under Docker (with
`-v "$PWD:/data"`), the job directory under Apptainer. Nothing is stored in
the image, and nothing a user saves outside the working directory outlasts the
session.

### What a persistent home keeps

With a persistent home ([osp-portal.md](osp-portal.md#a-persistent-home)), the
working directory is the home. Between sessions:

- **Kept:** notebooks and other files in the home; dotfiles (`.bashrc`,
  `.gitconfig`); the caches; and `osp-venv` environments, under
  `$TMPDIR/osp-venvs/<name>`. Run `osp-venv <name>` again in each new session
  to get its kernel back: it reuses the environment.
- **Not kept:** JupyterLab's settings and workspace layout, IPython's history,
  registered kernels and notebook trust: Jupyter's directories stay in the
  session directory.
- **Still not used:** packages installed with `pip install --user`, which land
  in `~/.local` ([above](#no-packages-from-a-home-directory)).

## Variables

| Variable | Default | Meaning |
|---|---|---|
| `OSP_APP_PORT` | `8888` | the one TCP port, the gate's |
| `OSP_APP_BIND` | `127.0.0.1` | the address the gate listens on; `0.0.0.0` only for a local `docker run -p`, or inside a Docker job's own network |
| `OSP_APP_TOKEN` | made up, and printed | the session's token, from the environment |
| `OSP_APP_TOKEN_NAME` | `token` | the URL parameter (and cookie) the token arrives in |
| `OSP_APP_HEALTH_PATH` | `api` | what the gate's `/healthz` asks JupyterLab for |
| `OSP_APP_USER` | `ospuser` | the user name added under `docker run --user <uid>:0` ([local-testing.md](local-testing.md#why---user)) |
| `TMPDIR`, `XDG_CACHE_HOME`, `MPLCONFIGDIR` | per session, under `$TMPDIR` | large temporary files and caches; set them for a persistent home |

`OSP_APP_SOCK_DIR` and the `JUPYTER_*` directories are set at start-up.
