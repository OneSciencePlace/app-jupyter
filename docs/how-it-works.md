# How app-jupyter works

The design of the image, for people changing it or building an image on it.
The shared session files it uses (the gate, the session directory, the
supervisor) are described in
[app-template's `web/README.md`](https://github.com/OneSciencePlace/app-template/blob/main/web/README.md),
which is also in the image at `/app/web/README.md`.

## The shape

```
browser ──▶ $OSP_APP_BIND:$OSP_APP_PORT     nginx gate: token → cookie, or 403
                       │
                       ▼
            $OSP_APP_SOCK_DIR/app.sock      jupyter lab (its own login off)
```

The gate is the session's one TCP listener and checks the token. JupyterLab
listens on a Unix socket in the session's private directory,
`$OSP_APP_SOCK_DIR`. Every interactive OSP app has this shape.

## Why JupyterLab sits behind the gate

JupyterLab has its own `?token=` login, and this image used to rely on it,
binding a TCP port itself. It now sits behind the same nginx gate as every
other interactive app, for three reasons:

- **One shape for every interactive app.** The same single, authenticated TCP
  listener, the same `/healthz` for the launcher (the gate asks JupyterLab for
  `/api`), the same validation, the same access log that never records the
  token.
- **No TCP listener of Jupyter's.** JupyterLab listens on
  `$OSP_APP_SOCK_DIR/app.sock` (`0600`, in the session's `0700` directory),
  reachable only from inside the session.
- **The token stays with the gate.** JupyterLab runs with its own token off
  (`--IdentityProvider.token=`) and without `OSP_APP_TOKEN` in its
  environment, so neither it nor its kernels and terminals hold the session's
  secret. Its XSRF protection stays on.

JupyterLab is the session *leader* under the kit's `web/supervise.sh`:
**File > Shut Down** is a normal log-out and ends the session with status `0`;
JupyterLab or the gate dying ends it with `1`; SIGTERM with `143`.

Two settings matter behind the Satellite proxy and the gate:
`--ServerApp.trust_xheaders`, because TLS ends upstream and without it Jupyter
builds `ws://` websocket addresses on an `https://` page, which the browser
refuses; and `--ServerApp.allow_remote_access`, because Jupyter otherwise
rejects every request whose `Host` header is not `localhost`, which is every
request through the proxy.

## Kernels and the session directory

Kernels run over **Unix sockets, not TCP** (`--KernelManager.transport=ipc`).
Under Docker that would make no difference (loopback inside the container's
own network), but Apptainer has no network namespace, so TCP kernel ports would
be on the node's loopback, reachable by every other session there.

`JUPYTER_CONFIG_DIR`, `JUPYTER_DATA_DIR`, `JUPYTER_RUNTIME_DIR` and
`IPYTHONDIR` are in the session's private directory,
`$OSP_APP_SOCK_DIR/jupyter/…` (a fresh `0700` directory under the private
`/tmp`). The runtime directory holds the kernel connection files, with the
keys that authenticate every message to a kernel, and the kernels' sockets, so
it must never be on the shared storage `$TMPDIR` points at. A suffix with the
user's uid would not protect it: under a shared account every session has the
same uid.

One consequence: the key that signs notebooks is new every session, so
notebook *trust* does not last, and saved HTML and JavaScript output needs its
cells run again to show.

**One loopback listener remains:** each kernel's pipe for output from
subprocesses it forks (a port on `127.0.0.1`). It acts only on messages that
carry a random key of that kernel's, so another session can neither read from
it nor inject into it.

## The debugger

JupyterLab's debugger is available: `debugpy`, which ipykernel depends on, is
installed (until `4.6.3-osp3` this image removed it). Turning the debugger on
starts a debug server on a TCP port on the node's loopback, with no login, and
it keeps listening after the debugger is turned off, until the kernel
restarts. Under Apptainer loopback is shared by everything on the node, so
while it listens any process there (another session, another account) can
attach to that kernel, pause it and read its variables.

That exposes only the session whose user turned it on, so it is their choice:
leave it off for work you would not want read, and restart the kernel
afterwards. `osp/finish-build.sh` prints a warning about it in every build, and
the image's validation (part B in `osp-ops`) records it as a warning, not a
failure.

## No packages from a home directory

An app definition may mount a home directory into the session: a persistent
one per student, or a user account's own. Python would then load packages
installed there (`~/.local/lib/python3.14`, from `pip install --user`) ahead of
the image's, in JupyterLab and every kernel: a different Jupyter Server from
the one validated, or anything else ahead of the image's packages.

So the entrypoint sets `PYTHONNOUSERSITE=1` for JupyterLab, its kernels and
terminals, after the session hooks run, so that neither an image's `ENV` nor a
hook turns it off. It is a default, not a barrier: a user's own code can still
add a path deliberately, affecting only their own session. Packages everyone
needs belong in the image; a user's own go in an environment of their own
(next).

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
- What a user installs runs as their session, with no more privileges than the
  image has. A package that starts a server, or brings its own debugger, can
  expose that session to other processes on the node, as above.
- If the app definition archives the whole job directory, the environment
  goes into the archive too; Tapis's archive filter can leave out `tmp/`.

## Servers a notebook starts: session hooks

Some packages start servers when a notebook calls them: Dask's `Client()`,
Ray's `ray.init()`. Under Apptainer a session has no network of its own, so
they listen on the node's network, and without a login anyone who connects can
run code in the session. Where a package can require a login through its own
settings alone, a **session hook** does it: a small bash file the entrypoint
sources at every session start, which makes a secret in the session's private
directory and points the package's settings at it. The notebook does not
change.

This image has neither Dask nor Ray, but images built on it may, so it ships
the hooks for both; each does nothing unless its package is installed:

- `osp/session.d/50-dask-tls.sh`: Dask requires mutual TLS, with a certificate
  made for the session.
- `osp/session.d/50-ray-token.sh`: Ray requires its token authentication, with
  a token made for the session. `finish-build.sh` warns about Ray older than
  2.52, which has none (the hook then does nothing).

They are also the examples to copy: [`osp/session.d/README.md`](../osp/session.d/README.md)
explains why they are there, the rules a hook follows, and how to write one for
another package. Not covered: Dask's dashboard (`0.0.0.0:8787`, no login; it
shows tasks and logs and cannot run code;
`LocalCluster(dashboard_address=None)` turns it off), and servers that can only
be given a login where they are started (Bokeh or Panel servers, TensorBoard,
Streamlit, Gradio, PyTorch's distributed store).

## Scratch

Large temporary files go under `$TMPDIR`, which the run profile points at
`<job directory>/tmp`; caches go in a folder of the session's there
(`XDG_CACHE_HOME`, `MPLCONFIGDIR`). The entrypoint does not trust an inherited
`$TMPDIR` (a scheduler's `/scratch/$USER/job.N` is a host path Apptainer may
not bind): it tries `$TMPDIR`, `/tmp` and `$HOME` in turn and says on stderr
which it used. Never bind a scratch parent such as `/scratch` to make it work:
that shows the container every other job directory of the account.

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
  registered kernels and notebook trust. Jupyter's directories stay in the
  session's private directory, because the runtime directory holds the keys
  to the session's kernels.
- **Still ignored:** packages installed with `pip install --user`, which land
  in `~/.local` ([above](#no-packages-from-a-home-directory)).

## Variables

| Variable | Default | Meaning |
|---|---|---|
| `OSP_APP_PORT` | `8888` | the one TCP port, the gate's |
| `OSP_APP_BIND` | `127.0.0.1` | the address the gate listens on; `0.0.0.0` only for a local `docker run -p`, or inside a Docker job's own network |
| `OSP_APP_TOKEN` | made up, and printed | the session's secret; from the environment only, never a command-line argument |
| `OSP_APP_TOKEN_NAME` | `token` | the URL parameter (and cookie) the token arrives in |
| `OSP_APP_HEALTH_PATH` | `api` | what the gate's `/healthz` asks JupyterLab for |
| `OSP_APP_USER` | `ospuser` | the user name added under `docker run --user <uid>:0` ([local-testing.md](local-testing.md#why---user)) |
| `TMPDIR`, `XDG_CACHE_HOME`, `MPLCONFIGDIR` | per session, under `$TMPDIR` | large temporary files and caches; set them for a persistent home |

`OSP_APP_SOCK_DIR` and the `JUPYTER_*` directories are set at start-up, never
by whoever starts the container.
