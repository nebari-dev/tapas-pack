#!/bin/sh
# Checks, on the dev cluster, that the pack refuses to start Tapas on a new
# Postgres database where it runs on SQLite, unless told to keep SQLite or a
# database was prepared to move to. Makes a namespace of its own with a
# stand-in for the old Deployment, and deletes it. Run it before make up: an
# installed pack owns the apps namespace, which a second one cannot take.
#
# Usage: make check-upgrade
set -eu
cd "$(dirname "$0")/.."

ns=javo-upgrade-check
trap 'kubectl delete namespace "$ns" --wait=false >/dev/null' EXIT
kubectl create namespace "$ns" >/dev/null
kubectl create deployment javo -n "$ns" --image=example.invalid/none --replicas=0 -- /javo --database-path=/data/javo.db >/dev/null

render() { helm template javo-pack . -n "$ns" --dry-run=server --is-upgrade --set global.domain=example.com "$@" 2>&1; }

if out=$(render); then echo "FAIL: rendered onto an empty database"; exit 1; fi
echo "$out" | grep -qF "Tapas runs on SQLite here" || { echo "FAIL: refused for another reason: $out"; exit 1; }

out=$(render --set javo.database.engine=sqlite --set javo.database.postgres.cnpg.enabled=false) ||
  { echo "FAIL: keeping SQLite did not render: $out"; exit 1; }

kubectl create -n "$ns" -f - >/dev/null <<EOF
{apiVersion: postgresql.cnpg.io/v1, kind: Cluster, metadata: {name: javo-db}, spec: {instances: 1, storage: {size: 1Gi}}}
EOF
out=$(render) || { echo "FAIL: a prepared database was refused: $out"; exit 1; }
echo "upgrade checks passed"
