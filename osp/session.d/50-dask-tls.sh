# shellcheck shell=bash
# 50-dask-tls.sh - Dask: TLS for the session's clusters, with a certificate made
# for this session. Sourced by entrypoint.sh at every session start (see
# README.md here).
#
# A self-signed certificate and key, made now, in the session directory, and
# Dask's own configuration variables pointing at them. Dask then uses TLS for
# every connection of the clusters this session starts and of the clients it
# connects; notebooks need no change. Only file paths go into the environment.
# A job that sets these variables itself keeps its values.
#
# Dask's dashboard, which LocalCluster starts on 0.0.0.0:8787, is not
# changed; LocalCluster(dashboard_address=None) turns it off.
#
# Nothing to do unless Dask's distributed package is installed.
if osp_has_module distributed; then
    _dask="$OSP_APP_SOCK_DIR/dask"
    mkdir -p "$_dask"
    export DASK_DISTRIBUTED__COMM__REQUIRE_ENCRYPTION="${DASK_DISTRIBUTED__COMM__REQUIRE_ENCRYPTION:-True}"
    if openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
            -days 400 -subj /CN=osp-session \
            -keyout "$_dask/key.pem" -out "$_dask/cert.pem" 2>/dev/null \
       && cat "$_dask/key.pem" "$_dask/cert.pem" > "$_dask/session.pem"; then
        export DASK_DISTRIBUTED__COMM__TLS__CA_FILE="${DASK_DISTRIBUTED__COMM__TLS__CA_FILE:-$_dask/cert.pem}" \
               DASK_DISTRIBUTED__COMM__TLS__SCHEDULER__CERT="${DASK_DISTRIBUTED__COMM__TLS__SCHEDULER__CERT:-$_dask/session.pem}" \
               DASK_DISTRIBUTED__COMM__TLS__WORKER__CERT="${DASK_DISTRIBUTED__COMM__TLS__WORKER__CERT:-$_dask/session.pem}" \
               DASK_DISTRIBUTED__COMM__TLS__CLIENT__CERT="${DASK_DISTRIBUTED__COMM__TLS__CLIENT__CERT:-$_dask/session.pem}"
        echo "[app] Dask: TLS with this session's certificate"
    else
        # With encryption required and no certificate, Dask clusters do not
        # start.
        echo "[app] Dask: could not make a certificate; Dask clusters will not start" >&2
    fi
fi
