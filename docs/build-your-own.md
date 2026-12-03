# Building your own Jupyter image on app-jupyter

app-jupyter is JupyterLab and Python with little else. An image with your own
packages is a small repository with this image as its base: you list packages,
and app-jupyter's build tools install and check them. Everything about the
session (the gate, the token, the session directory, kernels on Unix sockets)
comes from app-jupyter unchanged.

**The easiest way** is to copy
[app-jupyter-scipy](https://github.com/OneSciencePlace/app-jupyter-scipy) and
follow its "Make your own": five steps in GitHub's web pages, no command line.
This page is the same thing in more detail, for images that need more than a
list of packages.

## The files

```
Dockerfile          (below)
.dockerignore       (copy this repository's)
requirements.txt    Python packages, one per line, pinned: e.g. pandas==2.3.3
apt.txt             optional: system packages (Debian names), only if a package needs one
session.d/          optional: your own session hooks (osp/session.d/README.md)
.github/workflows/build-and-push.yml   (copy this repository's, unchanged)
```

```dockerfile
# The base: pin it by tag and the Docker image's digest (not the .sif's).
FROM ghcr.io/onescienceplace/app-jupyter:<version>@sha256:<digest>

COPY . /tmp/osp/
RUN /app/osp/install.sh /tmp/osp
# Your own build steps, if you need any, go here: download data or model
# weights, add a tutorial notebook, create a user.
RUN /app/osp/finish-build.sh
```

Name the repository `app-jupyter-<what it is for>`, lowercase, words joined by
hyphens (OSP's naming conventions, in
[osp-conventions](https://github.com/OneSciencePlace/osp-conventions)).

## Adding packages

- **Python packages go in `requirements.txt`**, one per line, as
  `name==version`. Pin the exact version, so the image builds the same way
  next month. Don't list JupyterLab: it comes with the base.
- **System packages go in `apt.txt`**, by their Debian names, and only when a
  Python package says it needs one (a library such as `libgdal`, a program
  such as `ffmpeg`). Never a Python package: apt's would land in the system's
  Python, which the kernels don't use.
- **Packages from another index** (PyTorch's CPU wheels, say) need an
  `--extra-index-url` line at the top of `requirements.txt`;
  [app-object-detection-jupyter](https://github.com/OneSciencePlace/app-object-detection-jupyter)
  does this.
- **Install at build time what everyone needs.** On a cluster the image is
  read-only and the machine is often offline. A user can still add packages
  of their own in a session with `osp-venv`, where the machine can reach the
  internet.

## Build steps of your own

Most images need only the three `RUN` lines above. If you need more
(downloading model weights or data, adding a tutorial notebook, creating a
user), put them **between `install.sh` and `finish-build.sh`**, and keep
`finish-build.sh` the last line, run as root (no `USER` line before it).
app-object-detection-jupyter is an example with its own steps.

- Anything a user will edit (a tutorial notebook) is built into `/app/` and
  copied into the working directory when the session starts, by a session
  hook: `/app` is read-only on a cluster. app-object-detection-jupyter's
  `session.d/70-tutorial.sh` does this, and opens JupyterLab on it.
- Write nothing the session needs into `/home` or `/tmp` at build time: under
  Apptainer both are empty and private in every session.

## Commands at the start of every session: hooks

A hook is a small bash file in `session.d/`, run at the start of every
session before JupyterLab starts. Use one to set an environment variable a
package needs, to copy a file into the working directory, or to secure a
server a package starts. Name it `NN-what.sh`, with `NN` of `60` or more so it
runs after the image's own. The rules a hook follows, and a worked example:
[osp/session.d/README.md](../osp/session.d/README.md).

## What the build tools check

- **`osp/install.sh`** installs `apt.txt`, then `requirements.txt` under
  `/app/osp/constraints.txt`: JupyterLab, Jupyter Server, ipykernel, pyzmq,
  tornado and the packages that join them stay at the versions app-jupyter was
  built and validated with. If a package needs other versions of them, it
  warns, with pip's explanation, and installs without the constraints: your
  image then runs Jupyter software app-jupyter was not tested with. Then it
  adds the hooks in `session.d/`, warning when one replaces a hook the image
  has, or is not valid bash.
- **`osp/finish-build.sh`** is always the last `RUN` line, as root. It strips
  setuid and setgid bits (anything `apt.txt` installed included;
  `RUN OSP_KEEP_SETUID=1 /app/osp/finish-build.sh` keeps them), then checks
  the Jupyter versions, the Unix socket, `pip check`, what the session files
  need, the session hooks (and that Ray, if installed, is 2.52 or later), and
  that app-jupyter's own files (the entrypoint, `/app/web/`, `/app/osp/`) are
  unchanged, against checksums recorded when app-jupyter was built.

Neither fails the build: each problem is a `WARNING` in the build log, and the
debugger's is always there. **Read them.** Most mean a session that will not
start, or protections your users lose. Setuid files, kept or left, fail the
image's validation, so it is then not offered on shared-account systems.

## Packages that start servers

Some packages start servers when a notebook calls them. Dask and Ray are
secured by app-jupyter's own hooks, with nothing for you to do. For anything
else (TensorBoard, Bokeh or Panel servers, Streamlit, Gradio…), write a hook
if the package can require a login through its own settings, or say in your
README how it is meant to be used. Keep a short script that starts them
(`test/kernel-code-example.py` is one, for Dask and Ray), so that OSP staff can
list every port they open when they validate the image
([osp-staff.md](osp-staff.md)).

## Test it, publish it

1. Build and run it on your own computer:
   [local-testing.md](local-testing.md) (replace `app-jupyter` with your
   image's name).
2. Put it on GitHub under `OneSciencePlace`: every push to `main` builds and
   publishes `ghcr.io/onescienceplace/<repository>` and its `.sif`.
3. Release it with a git tag, `v1.0.0` for the first.
4. Write your README and `OVERVIEW.md`: what the image is for, what it has,
   and any server a package starts.
5. Ask OSP staff to validate it before it is offered to other users.

## Keeping up with app-jupyter

Your image does not change when app-jupyter does. To take a new app-jupyter
release, change the `FROM` line to its version and the Docker image's digest,
rebuild and release.
