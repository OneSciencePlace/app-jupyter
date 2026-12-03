# app-jupyter

JupyterLab in a container: notebooks, a file browser and a terminal in your
browser, running wherever the container runs. It has JupyterLab and Python and
little else on purpose: it is the base that OSP's Jupyter apps are built on.
To make a Jupyter app with your own Python packages, start from
[app-jupyter-scipy](https://github.com/OneSciencePlace/app-jupyter-scipy),
which is built on this image and only needs a list of packages.

This repository builds the image `ghcr.io/onescienceplace/app-jupyter` and its
Apptainer copy, `ghcr.io/onescienceplace/app-jupyter-sif`.

## Try it

You need Docker. In a terminal, from the folder with your notebooks:

```bash
docker run --rm --user "$(id -u):$(id -g)" \
  -p 127.0.0.1:8888:8888 -e OSP_APP_BIND=0.0.0.0 \
  -v "$PWD:/data" \
  ghcr.io/onescienceplace/app-jupyter:latest
```

Among the first lines it prints is one like this:

```
[session] entry path: /?token=3f9c…
```

Open `http://localhost:8888` followed by that path, for example
`http://localhost:8888/?token=3f9c…`. Use `localhost`, not your computer's
address. JupyterLab opens on the folder you started from.

The token in that link is a password for this one session. The container made
it up because you did not give it one; anyone with the link can use the
session, so don't share it. A line saying `whoami will fail (harmless)` is just
that; [docs/local-testing.md](docs/local-testing.md#why---user) explains it.

To stop, use **File > Shut Down** in JupyterLab, or press Ctrl+C in the
terminal.

The image is built for Intel and AMD processors. On a Mac with Apple Silicon
it builds and pulls under emulation, but a session does not start; use an
Intel or AMD machine.

## Using JupyterLab here

- **Your files are in the folder you started from** (on OSP, the job
  directory). Save your work there: the home directory is private to the
  session and starts empty each time.
- **Closing the tab does not end the session.** Open the link again to get
  back. **File > Shut Down** ends it.
- **Charts and widgets in a saved notebook need their cells run again** when
  you open it in a new session: Jupyter does not trust output from an earlier
  session, because its signing key is new each time.
- **To add Python packages of your own,** run `osp-venv` in a terminal (or
  `!osp-venv` in a notebook). It makes an environment that also sees this
  image's packages and adds a kernel, "Python 3 (mine)". In a notebook on that
  kernel, `%pip install <package>`. This needs internet access from the
  machine the session runs on, which many clusters do not give. Packages
  installed with `pip install --user` are ignored, on purpose
  ([why](docs/how-it-works.md#no-packages-from-a-home-directory)).
- **Leave JupyterLab's debugger off for work you would not want seen.** While
  it is on, and until you restart the kernel, other programs on the same
  machine can connect to your kernel and read its variables.

## On OSP

On OSP you start the app from the portal, which runs the container on a
cluster or cloud machine and gives you a private `https://` link. You don't
run any commands, and the link works only for your session. Everything in
"Using JupyterLab here" applies the same way.

To set the app up in a portal yourself, follow
[docs/osp-app-setup.md](docs/osp-app-setup.md). How OSP runs the image (the
run options, the token, a persistent home) is in
[docs/osp-portal.md](docs/osp-portal.md).

## Build your own Jupyter image on this one

The easiest way is to copy
[app-jupyter-scipy](https://github.com/OneSciencePlace/app-jupyter-scipy) and
follow its "Make your own". In short: an image with your own Python packages
is a repository with a `requirements.txt` (and, if needed, `apt.txt`) and this
`Dockerfile`:

```dockerfile
# The base: pin it by tag and the Docker image's digest (not the .sif's).
FROM ghcr.io/onescienceplace/app-jupyter:<version>@sha256:<digest>

COPY . /tmp/osp/
RUN /app/osp/install.sh /tmp/osp
# Your own build steps, if you need any, go here.
RUN /app/osp/finish-build.sh
```

Most images need only these three `RUN` lines. Your own build steps go
between `install.sh` and `finish-build.sh`; `finish-build.sh` stays last. The
build never fails because of a problem these tools find: read the `WARNING`
lines in its log.

Each step in detail (packages, build steps, session hooks, what the tools
check, packages that start servers): [docs/build-your-own.md](docs/build-your-own.md).

## Settings

Set these with `-e NAME=value` (Docker) or `--env NAME=value` (Apptainer). On
OSP, put them in the app form's **Parameters** -> **Environment variables**
box, as `NAME=value` ([docs/osp-app-setup.md](docs/osp-app-setup.md)).

| Variable | Default | What it does |
|---|---|---|
| `OSP_APP_PORT` | `8888` | the port JupyterLab is served on |

The full list is in [docs/how-it-works.md](docs/how-it-works.md#variables).

## More documentation

| Document | For |
|---|---|
| [docs/build-your-own.md](docs/build-your-own.md) | making your own app from this one: your program, your packages, the command it runs |
| [docs/local-testing.md](docs/local-testing.md) | building the image and running it on your own computer, with Docker or Apptainer; this image's tests |
| [docs/osp-app-setup.md](docs/osp-app-setup.md) | setting the app up in an OSP portal, step by step |
| [docs/osp-portal.md](docs/osp-portal.md) | how OSP runs the image: the run options, the token, a persistent home, versions |
| [docs/osp-staff.md](docs/osp-staff.md) | for OSP staff: testing and validation before a release |
| [docs/how-it-works.md](docs/how-it-works.md) | the design: the gate, kernels and the session directory, the debugger, `osp-venv`, session hooks |
| [osp/session.d/README.md](osp/session.d/README.md) | session hooks: securing servers your packages start |
| [test/README.md](test/README.md) | this image's own tests |
| [OVERVIEW.md](OVERVIEW.md) | the short description shown to users |
| [app-template](https://github.com/OneSciencePlace/app-template) | the shared session files (`web/README.md`) and the rules every OSP app follows (`CONVENTIONS.md`) |

## Files

| File | What it is |
|---|---|
| `Dockerfile` | the image: Python, JupyterLab, the gate's nginx, the build tools, and the shared session files from `app-kit` |
| `requirements.txt` | JupyterLab and the packages it needs, pinned |
| `entrypoint.sh` | starts JupyterLab and the gate, and watches them |
| `osp/` | the build tools (`install.sh`, `finish-build.sh`, `jupyter_pins.py`), `osp-venv`, and the session hooks (`session.d/`) |
| `test/` | the tests of what this image promises to images built on it |
| `.github/workflows/build-and-push.yml` | builds the image and its `.sif` on every commit to `main` and every release; the same file in every `app-*` repository |
| `docs/` | the documentation above |
