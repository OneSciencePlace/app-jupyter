# Building and testing app-jupyter on your own computer

How to build the image from this repository, run it the way OSP does, and run
its own tests. For what the pieces do, see [how-it-works.md](how-it-works.md);
for how OSP runs it, see [osp-portal.md](osp-portal.md).

You need Docker on an Intel or AMD (amd64) machine, and Apptainer for the
second half (Linux only).

## Build

```bash
bash -n entrypoint.sh                  # a syntax check, before anything else
docker build -t app-jupyter:dev .
```

The build pulls the kit image named on the first `FROM` line of the
`Dockerfile` (`ghcr.io/onescienceplace/app-kit`), which holds the shared
session files. Its last step, `osp/finish-build.sh`, prints `WARNING` lines for
anything amiss; one about the debugger is always there
([how-it-works.md](how-it-works.md#the-debugger)).

**Apple Silicon:** the image is linux/amd64 only. It builds under emulation
(`--platform linux/amd64`, slowly), but a session does not start there: the
session supervisor checks each program it starts by its name in
`/proc/<pid>/comm`, and under emulation JupyterLab shows as `python3.14`, not
`jupyter-lab`, so the start-up check ends the session. Run sessions on an
amd64 machine.

## Run with Docker

```bash
export OSP_APP_TOKEN=$(openssl rand -hex 32)
docker run --rm --user "$(id -u):$(id -g)" \
  -p 127.0.0.1:8888:8888 -v "$PWD:/data" \
  -e OSP_APP_PORT=8888 -e OSP_APP_BIND=0.0.0.0 -e OSP_APP_TOKEN \
  app-jupyter:dev
```

Then open `http://localhost:8888/?token=` followed by the token.

- `-e OSP_APP_TOKEN` with no `=value` copies the token from your environment,
  so it never appears on a command line, where `ps` would show it to every user
  of the machine. Leave it out and the container makes its own token and
  prints the link.
- `-e OSP_APP_BIND=0.0.0.0` because Docker's `-p` cannot reach a container's
  loopback address. `-p 127.0.0.1:…` still publishes the port on your
  computer's loopback only.
- **Use `localhost`, not your computer's IP address.** The gate's cookie is
  marked `Secure`; browsers accept it over plain `http` only on `localhost`.
  Through OSP the scheme is `https` and the entry path is otherwise the same.
- JupyterLab refuses to run as uid 0, so the entrypoint passes
  `--ServerApp.allow_root=True` for a `docker run` without `--user`. It changes
  nothing with `--user` or under Apptainer.

### Why `--user`

Without `--user`, Docker runs the container as root, and anything it writes
into the bind-mounted folder is owned by `root` on your disk and needs `sudo` to
delete. `--user "$(id -u):$(id -g)"` makes the container write as you, which is
also how Apptainer always runs it.

To reclaim files a run as root left behind:

```bash
sudo chown -R "$(id -u):$(id -g)" .
```

The one side effect: your uid has no entry in the container's `/etc/passwd`, so
`whoami` fails and `ls -l` shows numbers. Nothing breaks (only code that calls
`getpwuid()` notices), and Apptainer makes the entry itself, so this never
happens on OSP. If you want a name locally:

```bash
# 1. Let the entrypoint add one. /etc/passwd is group-writable in this image,
#    so running with group 0 is enough. You become `ospuser`
#    (OSP_APP_USER changes the name).
docker run --rm --user "$(id -u):0" ...

# 2. Or show the container your own identity, keeping your own gid, so that
#    whoami returns your username.
docker run --rm --user "$(id -u):$(id -g)" \
  -v /etc/passwd:/etc/passwd:ro -v /etc/group:/etc/group:ro ...
```

## Run with Apptainer, as OSP does

Test the `.sif`, not just the Docker image: problems with a read-only file
system and the small private `/tmp` never show up under `docker run`.
`apptainer build` from a saved image needs neither root nor fakeroot.

```bash
docker save app-jupyter:dev -o app-jupyter.tar
apptainer build app-jupyter.sif docker-archive://app-jupyter.tar

export OSP_APP_TOKEN=$(openssl rand -hex 32)
export APPTAINERENV_OSP_APP_TOKEN="$OSP_APP_TOKEN"   # SingularityCE: SINGULARITYENV_OSP_APP_TOKEN
mkdir -p tmp
apptainer run \
  --contain --pid --ipc --cleanenv --no-mount bind-paths,cwd \
  --pwd "$PWD" --bind "$PWD:$PWD" \
  --env OSP_APP_PORT=8888 --env TMPDIR="$PWD/tmp" \
  app-jupyter.sif
```

The flags on the `apptainer run` line are OSP's interactive run profile
([osp-portal.md](osp-portal.md#the-run-profile)). `APPTAINERENV_<NAME>` reaches
the container as `<NAME>`, even with `--cleanenv`.

To try a published image instead of your own build:

```bash
apptainer pull app-jupyter.sif oras://ghcr.io/onescienceplace/app-jupyter-sif:latest
```

On a cluster node, forward the port to your computer first
(`ssh -L 8888:127.0.0.1:8888 <node>`), then open the link on `localhost`.

To try a persistent home, see [osp-portal.md](osp-portal.md#a-persistent-home).

## Check that it ended properly

| How the session ended | Exit status |
|---|---|
| **File > Shut Down** in JupyterLab | `0` |
| JupyterLab or the gate died or was killed | `1` |
| `docker stop`, `kill`, or a canceled job (SIGTERM) | `143` |
| Ctrl+C in the terminal that started it (SIGINT) | `130` |

Each time, nothing of the session should be left running, kernels included:

```bash
ps -u "$USER" -o pid,comm | grep -E 'jupyter|nginx|python' || echo "nothing left"
```

The session's log names what ended it, in its last `[supervise]` line.

## This image's own tests

`test/run.sh` builds a small image on app-jupyter, the way "Build your own
Jupyter image on this one" in the README says, and checks what app-jupyter
promises to such images: the build tools, the session hooks for Dask and Ray,
and that packages in a home directory are ignored. It needs Docker on an amd64
machine, and tests the Docker image, not the `.sif`:

```bash
bash test/run.sh app-jupyter:dev --negative
```

`--negative` adds seven builds that must succeed with a stated warning. What
each check covers is in [test/README.md](../test/README.md). Run it whenever
`osp/` changes, and before a release
([osp-portal.md](osp-staff.md#testing-before-a-release)).
