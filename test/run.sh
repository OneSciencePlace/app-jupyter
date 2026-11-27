#!/bin/bash
# test/run.sh <app-jupyter image> [--negative] - test an app-jupyter image as the
# base for images built on it. Needs Docker; run from anywhere.
#
#   bash test/run.sh ghcr.io/onescienceplace/app-jupyter:sha-<short>
#
# 1. Builds test/child/ FROM the image, as the README tells people to: Dask,
#    Ray, jupyter-console (depends on ipykernel, and so on debugpy) and sudo
#    (setuid), plus a hook of its own. Checks the build log and the image:
#    debugpy kept and warned about (plan D-13), no other warning, hooks
#    installed and checked, Ray's version accepted, no setuid files.
# 2. Starts a session of it (docker run, as uid 1000, the token through the
#    environment only) and runs test/session-checks.py: as a notebook would
#    (the hooks' settings, Dask and Ray clusters that work), then as an
#    outsider without the session's secrets (each refused).
# 3. With --negative, seven builds that must warn, each with its stated
#    warning, and still succeed: install.sh and finish-build.sh never fail a
#    build on their own account (plan D-13).
#
# This tests what app-jupyter itself promises (osp/install.sh,
# osp/finish-build.sh, the session hooks). It is not part B: an image's part B
# is tools/validate.sh in osp-ops, under the run profile.
#
# OSP_TEST_BUILD_ARGS: extra `docker build` arguments (a proxy, --network host).
# On Apple Silicon the image runs as linux/amd64 under emulation: the builds
# (1, 3) work, slowly, but no session can start (2 is skipped): the session
# supervisor checks each program by its name in /proc/<pid>/comm, and under
# emulation JupyterLab shows as its interpreter, python3.14. Run 2 on an amd64
# host, such as the test VM.
set -u
base=${1:?usage: test/run.sh <app-jupyter image> [--negative]}
negative=${2:-}
here=$(cd "$(dirname "$0")" && pwd)
plat="--platform linux/amd64"
# shellcheck disable=SC2206  # word-splitting wanted
extra=(${OSP_TEST_BUILD_ARGS:-})
# macOS's /bin/bash is 3.2, where set -u calls an empty array unbound: so the
# array is always expanded as ${extra[@]+"${extra[@]}"}, nothing when empty.
tag="osp-test-child:$$"
name="osp-test-session-$$"
work=$(mktemp -d)
failed=0
report() {  # ok|fail, what, detail
    [ "$1" = ok ] && p=PASS || { p=FAIL; failed=$((failed + 1)); }
    printf '%s  %-52s %s\n' "$p" "$2" "${3:-}"
}
cleanup() { docker rm -f "$name" >/dev/null 2>&1; docker rmi -f "$tag" >/dev/null 2>&1; rm -rf "$work"; }
trap cleanup EXIT

echo "== 1. build the test child FROM $base"
# --no-cache: the checks below read what install.sh and finish-build.sh print,
# and a cached build step prints nothing.
if docker build $plat ${extra[@]+"${extra[@]}"} --no-cache --progress plain --build-arg BASE="$base" -t "$tag" "$here/child" \
        > "$work/build.log" 2>&1; then
    report ok "the child builds"
else
    report fail "the child builds" "log: tail of it below"; tail -30 "$work/build.log"; exit 1
fi
has() { grep -q -- "$1" "$work/build.log"; }
has "\[install\] session hook 60-test-hook.sh" && report ok "install.sh added the child's hook" || report fail "install.sh added the child's hook"
has "WARNING: debugpy is installed" && report ok "finish-build.sh warned that debugpy is installed" || report fail "finish-build.sh warned that debugpy is installed"
has "\[finish\]    50-dask-tls.sh" && has "\[finish\]    50-ray-token.sh" && has "\[finish\]    60-test-hook.sh" \
    && has "\[finish\]    65-tries-user-site.sh" \
    && report ok "finish-build.sh checked all four hooks" || report fail "finish-build.sh checked all four hooks"
has "files as app-jupyter built them" && report ok "finish-build.sh: app-jupyter's files unchanged" \
    || report fail "finish-build.sh: app-jupyter's files unchanged"
has "token authentication available" && report ok "finish-build.sh accepted Ray's version" || report fail "finish-build.sh accepted Ray's version"
nwarn=$(grep -c "finish-build.sh: WARNING" "$work/build.log")
[ "$nwarn" = 1 ] && has "\[finish\] done, with 1 warning(s)" && report ok "finish-build.sh: no warning but debugpy's" \
    || { report fail "finish-build.sh: no warning but debugpy's" "$nwarn warnings"; grep "finish-build.sh: WARNING" "$work/build.log" | cut -c1-150; }

img=$(docker run --rm $plat --entrypoint sh "$tag" -c '
    printf "setuid=%s " "$(find / -xdev -type f -perm /6000 | wc -l)"
    pip show debugpy >/dev/null 2>&1 && printf "debugpy=present " || printf "debugpy=absent "
    printf "hooks=%s" "$(ls /app/osp/session.d | tr "\n" ,)"' 2>/dev/null)
case $img in *"setuid=0 "*) report ok "no setuid/setgid files (sudo stripped)";; *) report fail "no setuid/setgid files" "$img";; esac
case $img in *"debugpy=present"*) report ok "debugpy kept";; *) report fail "debugpy kept";; esac

echo "== 2. a session of it"
case "$(uname -m)" in
    arm64|aarch64)
        echo "SKIP  the session checks: this host is $(uname -m), and an amd64 image under emulation"
        echo "      cannot start a session (the supervisor's launch check sees python3.14, not"
        echo "      jupyter-lab). Run this script on an amd64 host for them."
        skip_session=1 ;;
    *)  skip_session= ;;
esac
if [ -z "$skip_session" ]; then
OSP_APP_TOKEN=$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')
export OSP_APP_TOKEN
docker run -d $plat --name "$name" --user 1000:1000 --shm-size 1g -e OSP_APP_TOKEN "$tag" >/dev/null
unset OSP_APP_TOKEN
up=
for _ in $(seq 240); do
    docker logs "$name" 2>&1 | grep -q '\[supervise\] supervising:' && { up=1; break; }
    sleep 0.5
done
[ -n "$up" ] && report ok "the session started" || { report fail "the session started"; docker logs "$name" 2>&1 | grep -v -i token | tail -20; exit 1; }
for l in "Dask: TLS with this session's certificate" "Ray: token authentication (token)" "test hook: ran" \
         "test hook: tried to turn user site packages back on"; do
    docker logs "$name" 2>&1 | grep -qF "[app] $l" && report ok "log: $l" || report fail "log: $l"
done
docker cp "$here/session-checks.py" "$name:/tmp/session-checks.py" >/dev/null
docker exec -u 1000:1000 "$name" python3 /tmp/session-checks.py inside > "$work/inside.log" 2>&1 &
inside=$!
for _ in $(seq 360); do
    docker exec "$name" test -f /tmp/osp-test/ready 2>/dev/null && break
    kill -0 "$inside" 2>/dev/null || break
    sleep 0.5
done
if docker exec "$name" test -f /tmp/osp-test/ready 2>/dev/null; then
    docker exec -u 1000:1000 "$name" python3 /tmp/session-checks.py outsider > "$work/outsider.log" 2>&1
    out_rc=$?
else
    echo "(the in-session clusters never came up)" > "$work/outsider.log"; out_rc=1
fi
docker exec -u 1000:1000 "$name" touch /tmp/osp-test/done 2>/dev/null
wait "$inside"; in_rc=$?
echo "-- as a notebook in the session:"; grep -E '^(PASS|FAIL)' "$work/inside.log" || tail -15 "$work/inside.log"
echo "-- as another session (no secrets):"; grep -E '^(PASS|FAIL)' "$work/outsider.log" || tail -15 "$work/outsider.log"
[ "$in_rc" = 0 ] || failed=$((failed + 1))
[ "$out_rc" = 0 ] || failed=$((failed + 1))
docker rm -f "$name" >/dev/null 2>&1
fi

if [ "$negative" = --negative ]; then
    echo "== 3. builds that must warn, and succeed"
    neg() {  # what, expected warning in the log, Dockerfile body after FROM, [file=content ...]
        local what=$1 expect=$2 body=$3; shift 3
        local d; d=$(mktemp -d "$work/neg.XXXXXX")
        printf 'ARG BASE\nFROM ${BASE}\n%b\n' "$body" > "$d/Dockerfile"
        for f in "$@"; do mkdir -p "$d/$(dirname "${f%%=*}")"; printf '%b\n' "${f#*=}" > "$d/${f%%=*}"; done
        if ! docker build $plat ${extra[@]+"${extra[@]}"} --progress plain --build-arg BASE="$base" "$d" > "$d/log" 2>&1; then
            report fail "warned: $what" "the build failed"; tail -5 "$d/log"
        elif grep -qF -- "$expect" "$d/log"; then
            report ok "warned: $what"
        else
            report fail "warned: $what" "built, but without: $expect"
        fi
    }
    std='COPY . /tmp/osp/\nRUN /app/osp/install.sh /tmp/osp\nRUN /app/osp/finish-build.sh'
    neg "a package that needs another JupyterLab" "install.sh: WARNING: pip could not install" "$std" "requirements.txt=jupyterlab==4.5.0"
    neg "a hook named like one of the image's" "replaces the image's hook of that name" "$std" "session.d/50-dask-tls.sh=true"
    neg "a hook that is not valid bash" "not valid bash" "$std" "session.d/60-bad.sh=if then fi"
    neg "pip around install.sh moves a pinned package" "differ from app-jupyter's" 'RUN pip install --no-cache-dir tornado==6.5.2\nRUN /app/osp/finish-build.sh'
    neg "a USER line before finish-build.sh" "not running as root" 'USER 1000\nRUN /app/osp/finish-build.sh'
    neg "a replaced entrypoint" "files of app-jupyter were changed" \
        'RUN printf "#!/bin/sh\\nexec jupyter-lab --ip=0.0.0.0\\n" > /app/entrypoint.sh\nRUN /app/osp/finish-build.sh'
    neg "setuid bits kept (OSP_KEEP_SETUID=1)" "the image fails its validation (part B)" \
        'COPY . /tmp/osp/\nRUN /app/osp/install.sh /tmp/osp\nRUN OSP_KEEP_SETUID=1 /app/osp/finish-build.sh' "apt.txt=sudo"
fi

echo
[ "$failed" = 0 ] && echo "all passed${skip_session:+ (the session checks skipped: run them on an amd64 host)}" \
    || echo "$failed failed"
[ "$failed" = 0 ]
