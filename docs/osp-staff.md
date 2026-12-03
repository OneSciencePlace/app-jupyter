# app-jupyter: for OSP staff

What OSP staff test and validate before OSP offers this image, and when. The
procedures are in OSP's internal `osp-ops` repository
(`runbooks/validate-system.md`, with the scripts in `tools/`); this page has
what is particular to this image. How OSP runs the image is in
[osp-portal.md](osp-portal.md); how to set it up in the portal, in
[osp-app-setup.md](osp-app-setup.md).

## Validation

An interactive app is offered on a system only when three validations pass,
each recorded in OSP's internal `osp-ops` repository
(`inventory/validations.yml`):

| Part | What it shows | When |
|---|---|---|
| A, the system | the profile keeps a session's private places private there | per system, and after a change to its runtime or kernel |
| B, the image | the image keeps everything there, apart from its one authenticated listener, and starts, stops and cleans up properly; a kernel runs and holds no token | every new digest |
| C, the pairing | this image works on that system, through the Satellite proxy | after either side changes |

Where sessions share an account, users are told so (the notice is in
`CONVENTIONS.md` §2a).

## Testing before a release

On the branch image (`sha-<short>`), then again on the release:

1. This image's own tests, on an amd64 host with Docker, against the Docker
   image (not the `.sif`); [test/README.md](../test/README.md) says what they
   cover:

   ```bash
   bash test/run.sh ghcr.io/onescienceplace/app-jupyter:<tag> --negative
   ```

2. Part B, from an `osp-ops` checkout. Expect one WARN, "the kernel offers
   no debugger" (debugpy is kept; plan D-13):

   ```bash
   bash tools/validate.sh app --kind web \
     --image ghcr.io/onescienceplace/app-jupyter-sif:<tag> \
     --by "<your name>"
   ```

The order of a release, and what every repository runs: `osp-ops`,
`runbooks/validate-system.md`, "What to run, per repository".

## Images built on this one

app-jupyter-scipy, app-object-detection-jupyter and the images people make
from app-jupyter-scipy are built `FROM` this image. After a release, each
moves its `FROM` line to the new Docker image's digest (not the `.sif`'s),
is rebuilt, and repeats its own part B. Nothing reaches them until then.
