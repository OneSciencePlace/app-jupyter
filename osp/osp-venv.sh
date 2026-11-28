#!/bin/bash
# osp-venv [name] - a Python environment of your own in this session, for
# packages this image does not have (osp-ops plan J-21). Run it in a
# JupyterLab terminal, or in a notebook as `!osp-venv`:
#
#   osp-venv            # makes (or reuses) the environment "mine"
#   osp-venv geo        # another one, "geo"
#
# It makes a virtual environment that sees the image's packages
# (--system-site-packages), under $TMPDIR, which the run profile points at the
# job directory (room to grow), and registers it as a kernel, "Python 3
# (<name>)", for this session. In that kernel, `%pip install <package>`
# installs into the environment; in a terminal, `<dir>/bin/pip install`.
#
# What you install is yours: it runs as your session, with no more privileges
# than the image has. It can also expose your session -- a package that
# starts a server, or brings back JupyterLab's debugger -- to other processes
# on the node. The environment lasts as long as the job directory; the kernel
# entry, only this session. Installing needs network access from the compute
# node, which many compute sites do not give.
set -eu

name=${1:-mine}
case $name in
    ''|*[!A-Za-z0-9_-]*) echo "osp-venv: use letters, digits, '-' and '_' in the name" >&2; exit 2 ;;
esac
# $TMPDIR is the job directory's tmp/ under the run profile. Without the
# profile it may be unset or the container's own small /tmp: then use the
# working directory.
case ${TMPDIR:-} in
    ''|/tmp|/tmp/) base=$PWD ;;
    *) base=$TMPDIR ;;
esac
dir="$base/osp-venvs/$name"

if [ -x "$dir/bin/python" ]; then
    echo "osp-venv: reusing $dir"
else
    mkdir -p "$base/osp-venvs"
    python3 -m venv --system-site-packages "$dir"
    echo "osp-venv: made $dir"
fi
"$dir/bin/python" -m ipykernel install --user --name "osp-venv-$name" \
    --display-name "Python 3 ($name)" > /dev/null
cat <<EOF
osp-venv: kernel "Python 3 ($name)" registered for this session.
  In JupyterLab: File > New > Notebook, choose "Python 3 ($name)", then
      %pip install <package>
  In a terminal:
      $dir/bin/pip install <package>
  Installs need network access from the compute node. What you install runs
  as your session and may expose it (a server, the debugger) to other
  processes on the node: see the image's README.
EOF
