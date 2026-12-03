# How OSP runs app-jupyter

For people who write the Tapis app definition, maintain the launcher, or
release the image. To build and try the image yourself, see
[local-testing.md](local-testing.md); for the design, see
[how-it-works.md](how-it-works.md).

## The path from the portal to JupyterLab

```
browser ──https──▶ Satellite proxy ──reverse SSH tunnel──▶ 127.0.0.1:OSP_APP_PORT on the node
                                                            (the gate, inside the container)
```

1. A user starts the app on an OSP site. The portal submits a Tapis job for
   the app's definition, which names the image (`<version>@sha256:<digest>`),
   the system and the run options.
2. On the node, the launcher (`tapis_osp_scripts`) starts the container with
   the session's token in its environment and opens a reverse SSH tunnel from
   the node's `127.0.0.1:OSP_APP_PORT` to a Satellite proxy. It should hand
   out the link only once the gate's `/healthz` answers `200`
   ([below](#readiness-and-the-end-of-a-session)).
3. The user gets
   `https://<session-label>.<sat-id>.sat.<domain>/?token=<token>`. The Satellite
   proxy holds the TLS certificate; the gate checks the token, swaps it for a
   cookie, and passes the browser through to JupyterLab.

JupyterLab never sees the token: its own login is off, and only the gate
checks.

## The run profile

The flags go, unchanged, into the Tapis app definition (the owning module's
`tapis/apps/`, or `site-<osp-site>/tapis/apps/` for an app of one OSP site).
They are never built into the image. `${JobWorkingDir}` is Tapis's macro for the
job directory.

In the portal's app form, the flags go in **Parameters** -> **Container launch
arguments**, with `${PWD}` for the job directory (the launcher starts the
container there), and every environment variable goes in **Parameters** ->
**Environment variables**, as `NAME=value`, never as `--env` in the launch
arguments ([osp-app-setup.md](osp-app-setup.md)).

**Apptainer / Singularity**, interactive:

```
--contain --pid --ipc --cleanenv --no-mount bind-paths,cwd --pwd ${JobWorkingDir} --bind ${JobWorkingDir}:${JobWorkingDir}
```

with these values passed to the container (what the app definition and the
launcher must do; the image relies on it):

| Variable | How | Value |
|---|---|---|
| `OSP_APP_TOKEN` | made by the portal for each job; the app form's **Session token binding** names it `OSP_APP_TOKEN`. On the node, **environment only**: `APPTAINERENV_OSP_APP_TOKEN` and `SINGULARITYENV_OSP_APP_TOKEN` | a new token per session, at most 200 characters of `A-Z a-z 0-9 . _ ~ -` |
| `OSP_APP_PORT` | made by the portal and the launcher for each job; not set in the form | the port the tunnel connects to (≥ 1024) |
| `TMPDIR` | **Parameters** -> **Environment variables** | `${PWD}/tmp` in the form (`${JobWorkingDir}/tmp`) |
| `OSP_APP_TOKEN_NAME` | **Parameters** -> **Environment variables**, optional | the URL parameter the token arrives in; default `token` |
| `OSP_APP_BIND` | not passed | the image defaults to `127.0.0.1`, where the tunnel connects |

The token never goes on a command line: `ps` shows every command line to every
user of the node. The launcher also unsets `APPTAINER_BIND`,
`APPTAINER_BINDPATH`, `SINGULARITY_BIND` and `SINGULARITY_BINDPATH`, so a
compute site's default binds cannot widen what the container sees.

What each flag closes, and what a system may add (GPUs, a license path), is in
[app-template's `CONVENTIONS.md`](https://github.com/OneSciencePlace/app-template/blob/main/CONVENTIONS.md#2a-security-model-shared-accounts),
§2a. Never add a bind of a scratch parent such as `/scratch`: it shows the
session every other job directory of the same account.

**Docker** (planned; not yet used on OSP): the Docker profile in the same
section of `CONVENTIONS.md`, on a network of the job's own, with
`OSP_APP_BIND=0.0.0.0`, a fixed `OSP_APP_PORT` and the token in the job's
`--env-file`.

Adding the profile to an existing Tapis app, or changing it, makes a new app
version; so does a new image digest (osp-conventions, "Versions").

## A persistent home

The profile gives every session an empty home. For a home that lasts between
sessions (a folder per student on a course's system, say), the app definition
replaces the job-directory pair with the user's folder as the home. In the
app form, **Parameters** -> **Container launch arguments**:

```
--contain --pid --ipc --cleanenv --no-mount bind-paths,cwd --home <that user's folder>:/home/ospuser --pwd /home/ospuser
```

and **Parameters** -> **Environment variables** (in place of
`TMPDIR=${PWD}/tmp`):

```
TMPDIR=/home/ospuser/.osp_tmp
XDG_CACHE_HOME=/home/ospuser/.osp_tmp/cache
MPLCONFIGDIR=/home/ospuser/.osp_tmp/matplotlib
```

- `--home`, not `--bind`: under `--contain` a bind onto the home's path ends
  up empty.
- Each session binds only its own user's folder, never a parent folder
  other users' homes sit under. Under a shared account the code that starts the
  session is the only thing that tells users apart, so it must pick the right
  folder.
- Set `XDG_CACHE_HOME` and `MPLCONFIGDIR` as above: their defaults are a new
  folder under `$TMPDIR` every session, which nothing removes.
- Through the portal a home is an addition to the profile, recorded with its
  reason in each pairing's validation record (part C).

The details, and Docker's equivalent, are in app-template's
[`web/README.md`](https://github.com/OneSciencePlace/app-template/blob/main/web/README.md#a-persistent-home).
What a Jupyter session keeps between sessions with a persistent home, and what
it doesn't, is in [how-it-works.md](how-it-works.md#what-a-persistent-home-keeps).

## Readiness and the end of a session

- **Ready:** `GET /healthz` on the gate is not behind the token. It answers
  `503` until JupyterLab answers on its socket (the gate asks it for `/api`),
  then `200` `ok`. It returns nothing from JupyterLab. The launcher should hand
  out the link only after a `200`.
- **Ended:** the container's exit status says how.

  | Exit status | Meaning |
  |---|---|
  | `0` | the user chose **File > Shut Down** |
  | `1` | JupyterLab or the gate died |
  | `143` | the job was canceled (SIGTERM) |

- **Closing the browser tab** ends nothing: the session keeps running until
  the user shuts it down, the job is canceled, or the job's time runs out.
- **Logs:** JupyterLab's and the gate's output reaches the job's stderr with a
  `[name] ` prefix. The token never appears in it, unless the container had to
  make its own token because none was passed.

## Images and versions

| Image | What it is | Pinned by |
|---|---|---|
| `ghcr.io/onescienceplace/app-jupyter` | the Docker (OCI) image | Docker app definitions; the `FROM` line of images built on this one |
| `ghcr.io/onescienceplace/app-jupyter-sif` | the Apptainer `.sif`, an ORAS artifact | Apptainer app definitions, validation records |

The two have different digests. App definitions pin `<version>@sha256:<digest>`,
never `latest`. The version is JupyterLab's (`4.6.3`), with `-osp<n>` for a
change OSP makes without a new JupyterLab (`4.6.3-osp4`); a release is a git
tag `v<version>`. A rebuild, a release included, is a new digest: it is
validated again before the portal offers it.
