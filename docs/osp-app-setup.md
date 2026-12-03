# Setting up JupyterLab in an OSP portal

We'll be building an app that opens JupyterLab in your browser: notebooks, a file
browser and a terminal, running on the cluster. It is the plain JupyterLab base;
the same steps set up any Jupyter app built on it, such as JupyterLab with the
scientific Python packages.

This is an interactive app: it runs as a job, and while the job runs you
connect to it from the portal with a private link that works only for you.

*Creation steps, streamlined for a tutorial walk-through. The values below are
for the tutorial on Expanse; for another system, use its own system and
scheduler profile. What each value does is in [osp-portal.md](osp-portal.md).
Interactive apps are offered to other users only on systems OSP staff have
validated ([osp-staff.md](osp-staff.md)).*

## 0. Put the image on the system

Log in to the system (Expanse) and pull the image into a folder under your
home directory:

```bash
mkdir -p $HOME/singularity/jupyter
cd $HOME/singularity/jupyter
singularity pull oras://ghcr.io/onescienceplace/app-jupyter-sif:latest
```

This makes `app-jupyter-sif_latest.sif` in that folder.

## 1. Create the app

Navigate to the left-hand menu -> **Create** -> **App**.

You will be taken to the "Create App" form, where you can fill in the
following values.

| Form name | Value |
|---|---|
| App Name | `<username> JupyterLab` |
| App ID | `<username>.apps.tutorial.jupyter.web.expanse` |
| App version | `0.1.0` |
| Summary | JupyterLab |
| App type | Web |
| Container runtime | Singularity |
| Singularity runtime options | Singularity run |
| Scheduler profile | Add existing -> start typing "expanse" -> select and add "Expanse scheduler profile for ospdev" |
| Container image name | `$HOME/singularity/jupyter/app-jupyter-sif_latest.sif` |
| Available system | Expanse ospdev |
| Default system | Expanse ospdev |
| Input type | Form |
| **Parameters** | |
| -> Environment variables | `TMPDIR=${PWD}/tmp` |
| -> Container launch arguments | `--contain --pid --ipc --cleanenv --no-mount bind-paths,cwd --pwd ${PWD} --bind ${PWD}:${PWD}` |
| **Runtime resources** | |
| -> Memory | 4000 MBs |

The container launch arguments are OSP's interactive run profile: the session
sees only its own job directory, its home and `/tmp` are private and empty, and
no other session can see its processes. Copy them exactly.

Environment variables never go in the container launch arguments as `--env`:
each one goes in the **Environment variables** box under **Parameters**, as
`NAME=value`. `TMPDIR` puts large temporary files in the job
directory.

You don't set a port or a token: the portal and the proxy make both for each
job, as `OSP_APP_PORT` and the session token, when it is launched. Step 2 tells
the portal what name the app expects the token under.

When all the above look OK, click **Save** at the bottom. You should get a
banner notification that the app was created and that you can now configure
the form.

## 2. Configure the app form

The app reads its session token from the environment variable `OSP_APP_TOKEN`.
Without this step the token never reaches it, and no **Connect** button
appears.

a) View the app you just saved, and click the **Configure app form** button.

b) At the top, move the selected tab name from **View** -> **Build**.

c) Edit the **Session token binding** element: set **Environment variable
name** to `OSP_APP_TOKEN`.

d) When finished, select **Save**.

## 3. Test run

At the top, move the selection from **Build** back to **View**.

Enter an Allocation ID, and choose a run time long enough for your session.

Then click **Submit**!

## 4. Connect

After submitting, the status page shows the job's progress. Possible statuses
include Staging, Processing inputs, Queued, Running, Finished, Failed.

Once the job is Running and the app has started, a **Connect** button
appears. Click it. JupyterLab opens in a new browser tab, on the job directory.

- **Closing the tab does not end the session.** Click **Connect** again to get back.
- **To end it,** choose **File > Shut Down** in JupyterLab. The job then shows
  Finished, and the notebooks you saved are in its output.
- **The session also ends** when the job's run time is up, or when you click
  **Terminate Job**.

## If something is wrong

- **No Connect button while the job is Running:** check step 2: the session
  token binding must name `OSP_APP_TOKEN`, exactly. Then submit a new job.
- **Connect opens a page that says only "403 Forbidden":** the app did not
  receive the session token, so it made up its own and refuses the link.
  Check step 2 the same way.
- **The job fails at once:** open **Output** and read the job's messages. A
  line starting `[session]`, `[supervise]` or `[app]` says what stopped it.
