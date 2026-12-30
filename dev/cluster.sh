#!/usr/bin/env bash
# Creates the kind cluster and the Nebari stack the nebari-operator's own dev
# scripts install (MetalLB, Envoy Gateway, cert-manager, Keycloak with the
# nebari realm, the operator) and CloudNativePG, each part at the same time as
# the others: only what one part needs from another is waited for, on the
# condition itself (a CRD established, a webhook answering, a pod ready).
#
# What it sets up is what nebari-operator v0.1.2's dev/scripts/services
# install.sh and keycloak/setup.sh set up, with every chart, manifest and
# image pinned (by sha256 and digest) and the realm made through Keycloak's
# admin REST API in one port-forward instead of one kubectl exec of kcadm.sh
# per call.
#
# Every image the stack runs is pulled into the node as soon as its
# containerd answers, while the control plane starts. PREPULL_IMAGES names
# more (the pack's, from dev/Makefile).
#
# Usage: KC_PASSWORD=<realm user password> dev/cluster.sh
#   CLUSTER_NAME (javo-pack-dev) and KUBECONFIG (dev/.cache/kubeconfig).
#   KC_ADMIN_PASSWORD: Keycloak's master admin password; random by default.
#   Each part's output goes to the log as it comes, prefixed with its name.
set -euo pipefail
cd "$(dirname "$0")"

: "${KC_PASSWORD:?set KC_PASSWORD to the password the Keycloak realm user gets (verify-signin.sh signs in with it)}"
CLUSTER_NAME=${CLUSTER_NAME:-javo-pack-dev}
cache=$(pwd)/.cache
export KUBECONFIG=${KUBECONFIG:-$cache/kubeconfig}
KC_ADMIN_PASSWORD=${KC_ADMIN_PASSWORD:-$(openssl rand -hex 24)}
KC_PORT=${KC_PORT:-18081}
node=$CLUSTER_NAME-control-plane

# --- Pins ---------------------------------------------------------------------
# Checked 2026-12-30. The versions are the ones the operator's dev scripts and
# this Makefile used before; what is new is the sha256 of each chart and the
# digest of each image (read from the registries), and the keycloakx chart,
# which was not pinned at all: 7.4.0 (codecentric/helm-charts, published
# 2026-10-14; 7.4.1 is 12 days old) with Keycloak 26.8.1 (quay.io tag pushed
# 2026-10-31). OSV: Keycloak 26.8.1 (org.keycloak:keycloak-services), MetalLB
# 0.14.8, cert-manager 1.16.2 and CloudNativePG 1.30.3 have none; Envoy
# Gateway 1.2.4 has 20, as it did in the operator's script: kept at the
# version the operator is developed against, in a cluster that lives for one
# test and serves only the runner.
# kind v0.33.0's default node image (its release notes give the digest).
NODE_IMAGE=docker.io/kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
# MetalLB v0.14.8's manifest at the tag's commit.
METALLB_URL=https://raw.githubusercontent.com/metallb/metallb/80fa562f23fdf05b578329adbcfc4c5da534760f/config/manifests/metallb-native.yaml
METALLB_SHA256=11b5906021fde56040cf10d1bcbaf5c2b7a4206045ebb103915347dfcc533f0e
METALLB_CONTROLLER=quay.io/metallb/controller:v0.14.8@sha256:93b83b39d06bbcb0aedc0eb750c9e43e3c46dc08a6f88400ed96105224d784ec
METALLB_SPEAKER=quay.io/metallb/speaker:v0.14.8@sha256:fd86bfc502601d6525739d411a0045e7085a4008a732be7e271c851800952142
# CloudNativePG 1.30.3: the release's manifest and the image it names.
CNPG_URL=https://github.com/cloudnative-pg/cloudnative-pg/releases/download/v1.30.3/cnpg-1.30.3.yaml
CNPG_SHA256=31b9ff24a7e69de6d2742ffc7f3bfb0363da0a98f5f1495bc625a2ee48177251
CNPG_IMAGE=ghcr.io/cloudnative-pg/cloudnative-pg:1.30.3@sha256:9f17767e19b273220953f92a5554da7ed6b4aef8c99eae64340c3f8215136357
# Envoy Gateway v1.2.4 (the version the operator's script installs): the
# chart oci://docker.io/envoyproxy/gateway-helm, its image, and the Envoy
# image v1.2.4 runs proxies with by default (api/v1alpha1/shared_types.go).
EG_CHART=oci://docker.io/envoyproxy/gateway-helm
EG_VERSION=v1.2.4
EG_SHA256=2339cc9574e06789f34990518facf107227d70f45f7f9fc8ca2fb4ff654a559b
EG_IMAGE=docker.io/envoyproxy/gateway:v1.2.4@sha256:f0f10c071ee3bde13873ffeb5387a8325c451c276b693bfe4b20ce8082552f54
ENVOY_IMAGE=docker.io/envoyproxy/envoy:distroless-v1.32.2@sha256:11de2e75de4dce39e38ff8da8077096ba9f6f784d6f6866a663fe8d2c809227e
# cert-manager v1.16.2 (the operator script's version) and its images.
CM_CHART=oci://quay.io/jetstack/charts/cert-manager
CM_VERSION=v1.16.2
CM_SHA256=0fa89dcaf2878a18a9aabd3c43d36394cc672e13c526dbd72f65a73c36b58cef
CM_CONTROLLER=sha256:0eec9c89554011c9aa16eea88ab89a91b32dc8d6eb96307b7fc2dcd6bbbc7fcf
CM_WEBHOOK=sha256:64c4d5dd55d7d00e5b162e21887f9bffbf1e531ee0668eaf801fae9bd54e536d
CM_CAINJECTOR=sha256:593abc7bf8b926d6fcb9c63b91504ad85e1379b25056aa5dee90b35505ab3211
# Keycloak: codecentric's keycloakx chart 7.4.0 (the sha256 of the release
# asset, as the chart repository's index lists it) and its Keycloak 26.8.1.
KC_CHART_URL=https://github.com/codecentric/helm-charts/releases/download/keycloakx-7.4.0/keycloakx-7.4.0.tgz
KC_CHART_SHA256=9adcfc34dadced0c788e6cac0715bc9e9914c05304062e970fd6da3b8da46f1e
KC_IMAGE_DIGEST=sha256:3f3c5f8e03c614774b4bd9173b88391fefa4153bfc010d8012d59ad825377332
# nebari-operator v0.1.2's release install.yaml and the image it names.
OPERATOR_URL=https://github.com/nebari-dev/nebari-operator/releases/download/v0.1.2/install.yaml
OPERATOR_SHA256=7d65d40b8039d41fee349d9df0755a3907664236b9b35a9a4b2901bd16eb7e28
OPERATOR_IMAGE=quay.io/nebari/nebari-operator:v0.1.2@sha256:04f05044cd188c5d6cfbe1dd2eb649d3141bc5166d8b84000f490379035bba7d

# Exactly the references the pods name, so the kubelet finds them pulled.
images=(
  "$METALLB_CONTROLLER" "$METALLB_SPEAKER" "$CNPG_IMAGE" "$EG_IMAGE" "$ENVOY_IMAGE"
  "quay.io/jetstack/cert-manager-controller@$CM_CONTROLLER"
  "quay.io/jetstack/cert-manager-webhook@$CM_WEBHOOK"
  "quay.io/jetstack/cert-manager-cainjector@$CM_CAINJECTOR"
  "quay.io/keycloak/keycloak:26.8.1@$KC_IMAGE_DIGEST" "$OPERATOR_IMAGE"
)
# shellcheck disable=SC2206
images+=(${PREPULL_IMAGES:-})

# --- Running parts at the same time ---------------------------------------------
state=$(mktemp -d)
mkdir -p "$cache"
# Ends a part and everything it started.
killtree() {
  local c
  for c in $(pgrep -P "$1"); do killtree "$c"; done
  kill "$1" 2>/dev/null || true
}
cleanup() {
  local rc=$? p
  for p in $(jobs -p); do killtree "$p"; done
  rm -rf "$state"
  exit "$rc"
}
trap cleanup EXIT

# part <name> <function>: runs it in the background, its output prefixed
# with [name] and the seconds since the start; touches done.<name> or
# failed.<name> when it ends.
pids=()
part() {
  local name=$1
  shift
  (
    set +e
    # errexit holds inside the part (it would not under an if).
    (set -e; "$@") 2>&1 | while IFS= read -r line; do printf '%4ss [%s] %s\n' "$SECONDS" "$name" "$line"; done
    if [ "${PIPESTATUS[0]}" = 0 ]; then
      printf '%4ss [%s] done\n' "$SECONDS" "$name"
      touch "$state/done.$name"
    else
      printf '%4ss [%s] FAILED\n' "$SECONDS" "$name"
      touch "$state/failed.$name"
      exit 1
    fi
  ) &
  pids+=($!)
}
# after <name>...: wait until those parts are done; fail if one failed.
after() {
  local n
  for n in "$@"; do
    until [ -e "$state/done.$n" ]; do
      [ -e "$state/failed.$n" ] && { echo "$n failed"; return 1; }
      sleep 0.2
    done
  done
}
# fetch <url> <sha256> <file>: download; fail unless it has that sha256.
fetch() {
  curl -fsSLo "$3" "$1"
  echo "$2  $3" | sha256sum -c - >/dev/null || { echo "$3: sha256 differs from $2"; return 1; }
}
# wait_for <kubectl get args...>: until the resource exists (waiting on its
# condition fails while it does not).
wait_for() { until kubectl get "$@" -o name >/dev/null 2>&1; do sleep 0.5; done; }
# apply_when_accepted <file>: apply, again until a webhook that must admit it answers.
apply_when_accepted() {
  local i
  for i in $(seq 1 120); do
    kubectl apply -f "$1" 2>"$state/apply.err" && return 0
    sleep 1
  done
  cat "$state/apply.err"
  return 1
}

# --- The parts ----------------------------------------------------------------
# One node, as kind makes it by default, with three of Kubernetes' intervals
# shortened so the cluster acts on a change at once instead of on its next
# tick (each is a wait, not a check):
#   syncFrequency 60 s -> 5 s: a Secret's new content reaches the pods that
#     mount it (MetalLB's controller waited up to a minute for its webhook
#     certificate, and its liveness probe restarted it meanwhile);
#   nodeStatusUpdateFrequency 10 s -> 1 s and node-monitor-period 5 s -> 1 s:
#     the node is Ready, and untainted for pods, as soon as its network is.
cluster() {
  cat >"$state/kind.yaml" <<'KIND'
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
kubeadmConfigPatches:
- |
  kind: KubeletConfiguration
  syncFrequency: 5s
  nodeStatusUpdateFrequency: 1s
- |
  apiVersion: kubeadm.k8s.io/v1beta4
  kind: ClusterConfiguration
  controllerManager:
    extraArgs:
    - name: node-monitor-period
      value: 1s
KIND
  kind create cluster --name "$CLUSTER_NAME" --image "$NODE_IMAGE" --kubeconfig "$KUBECONFIG" --config "$state/kind.yaml"
  # A second kind cluster on the same Docker VM can exhaust inotify instances
  # and crash-loop kube-proxy; raise the limit on this node.
  docker exec "$node" sysctl -w fs.inotify.max_user_instances=1024
}

downloads() {
  fetch "$METALLB_URL" "$METALLB_SHA256" "$cache/metallb-native.yaml" &
  fetch "$CNPG_URL" "$CNPG_SHA256" "$cache/cnpg.yaml" &
  fetch "$OPERATOR_URL" "$OPERATOR_SHA256" "$cache/nebari-operator-install.yaml" &
  fetch "$KC_CHART_URL" "$KC_CHART_SHA256" "$cache/keycloakx.tgz" &
  mkdir -p "$cache/eg" "$cache/cm"
  (helm pull "$EG_CHART" --version "$EG_VERSION" -d "$cache/eg" >/dev/null &&
    fetch "file://$cache/eg/gateway-helm-$EG_VERSION.tgz" "$EG_SHA256" "$cache/gateway-helm.tgz") &
  (helm pull "$CM_CHART" --version "$CM_VERSION" -d "$cache/cm" >/dev/null &&
    fetch "file://$cache/cm/cert-manager-$CM_VERSION.tgz" "$CM_SHA256" "$cache/cert-manager.tgz") &
  local rc=0 p
  for p in $(jobs -p); do wait "$p" || rc=1; done
  return "$rc"
}

# Pulls every image into the node's containerd, all at once, as soon as it
# answers (kind starts the control plane meanwhile).
prepull() {
  until docker exec "$node" crictl info >/dev/null 2>&1; do
    [ -e "$state/failed.cluster" ] && return 1
    sleep 0.2
  done
  local img
  # One that fails here is pulled by the kubelet when a pod needs it.
  for img in "${images[@]}"; do
    (docker exec "$node" crictl pull "$img" >/dev/null && echo "pulled $img" || echo "could not pull $img now") &
  done
  wait
}

metallb() {
  after cluster downloads
  sed -e "s|image: quay.io/metallb/controller:v0.14.8\$|image: $METALLB_CONTROLLER|" \
    -e "s|image: quay.io/metallb/speaker:v0.14.8\$|image: $METALLB_SPEAKER|" \
    "$cache/metallb-native.yaml" | kubectl apply -f - >/dev/null
  kubectl wait -n metallb-system --for=condition=available deployment/controller --timeout=180s
  kubectl rollout status -n metallb-system daemonset/speaker --timeout=180s
  # The pool on the kind network's IPv4 subnet; its webhook (the controller)
  # must admit it.
  local base
  base=$(docker network inspect kind -f '{{range .IPAM.Config}}{{.Subnet}}{{"\n"}}{{end}}' | grep '\.' | head -n1 | awk -F. '{print $1"."$2}')
  cat >"$state/pool.yaml" <<EOF
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: kind-pool
  namespace: metallb-system
spec:
  addresses:
  - $base.255.200-$base.255.250
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: kind-l2
  namespace: metallb-system
spec:
  ipAddressPools:
  - kind-pool
EOF
  apply_when_accepted "$state/pool.yaml"
}

cnpg() {
  after cluster downloads
  sed "s|\(ghcr.io/cloudnative-pg/cloudnative-pg:1.30.3\)\$|$CNPG_IMAGE|" "$cache/cnpg.yaml" |
    kubectl apply --server-side -f - >/dev/null
  kubectl wait --for=condition=available deployment/cnpg-controller-manager -n cnpg-system --timeout=180s
}

envoy_gateway() {
  after cluster downloads
  helm upgrade --install eg "$cache/gateway-helm.tgz" -n envoy-gateway-system --create-namespace \
    --set global.images.envoyGateway.image="$EG_IMAGE" \
    --set config.envoyGateway.provider.kubernetes.shutdownManager.image="$EG_IMAGE" 2>&1 |
    grep -v "unrecognized format"
  kubectl wait --for=condition=established --timeout=2m \
    crd/gateways.gateway.networking.k8s.io crd/httproutes.gateway.networking.k8s.io \
    crd/gatewayclasses.gateway.networking.k8s.io crd/envoyproxies.gateway.envoyproxy.io
  # The proxies' Envoy by digest: the default image of v1.2.4, named by the
  # GatewayClass's EnvoyProxy.
  kubectl apply -f - <<EOF
apiVersion: gateway.envoyproxy.io/v1alpha1
kind: EnvoyProxy
metadata:
  name: envoy-gateway
  namespace: envoy-gateway-system
spec:
  provider:
    type: Kubernetes
    kubernetes:
      envoyDeployment:
        container:
          image: $ENVOY_IMAGE
---
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata:
  name: envoy-gateway
spec:
  controllerName: gateway.envoyproxy.io/gatewayclass-controller
  parametersRef:
    group: gateway.envoyproxy.io
    kind: EnvoyProxy
    name: envoy-gateway
    namespace: envoy-gateway-system
EOF
  kubectl wait --for=condition=Available deployment/envoy-gateway -n envoy-gateway-system --timeout=180s
  kubectl wait --for=condition=Accepted gatewayclass/envoy-gateway --timeout=1m
}

cert_manager() {
  after cluster downloads
  # Without the chart's startupapicheck Job, which only waits until the
  # webhook admits requests (helm waited up to 55 s for it): applying the
  # issuers below waits for exactly that.
  helm upgrade --install cert-manager "$cache/cert-manager.tgz" -n cert-manager --create-namespace \
    --set crds.enabled=true \
    --set config.apiVersion=controller.config.cert-manager.io/v1alpha1 \
    --set config.kind=ControllerConfiguration \
    --set config.enableGatewayAPI=true \
    --set image.digest="$CM_CONTROLLER" --set webhook.image.digest="$CM_WEBHOOK" \
    --set cainjector.image.digest="$CM_CAINJECTOR" --set startupapicheck.enabled=false \
    --timeout 5m
  kubectl wait --for=condition=Available -n cert-manager --timeout=180s \
    deployment/cert-manager deployment/cert-manager-webhook deployment/cert-manager-cainjector
  cat >"$state/issuers.yaml" <<'EOF'
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: selfsigned-issuer
spec:
  selfSigned: {}
---
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: nebari-ca-certificate
  namespace: cert-manager
spec:
  isCA: true
  commonName: nebari-dev-ca
  secretName: nebari-ca-secret
  privateKey:
    algorithm: ECDSA
    size: 256
  issuerRef:
    name: selfsigned-issuer
    kind: ClusterIssuer
---
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: nebari-ca-issuer
spec:
  ca:
    secretName: nebari-ca-secret
EOF
  apply_when_accepted "$state/issuers.yaml"
  kubectl wait --for=condition=Ready certificate/nebari-ca-certificate -n cert-manager --timeout=60s
  # The wildcard certificate goes in the gateway's namespace, which the
  # Envoy Gateway part creates.
  wait_for namespace envoy-gateway-system
  kubectl apply -f - <<'EOF'
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: nebari-gateway-cert
  namespace: envoy-gateway-system
spec:
  secretName: nebari-gateway-tls
  issuerRef:
    name: nebari-ca-issuer
    kind: ClusterIssuer
  commonName: "*.nebari.local"
  dnsNames:
  - "*.nebari.local"
  - "nebari.local"
EOF
  kubectl wait --for=condition=Ready certificate/nebari-gateway-cert -n envoy-gateway-system --timeout=60s
}

# The shared Gateway, programmed once Envoy Gateway runs its proxy, the
# certificate is issued and MetalLB gives it an address.
gateway() {
  after envoy-gateway
  kubectl apply -f - <<'EOF'
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: nebari-gateway
  namespace: envoy-gateway-system
spec:
  gatewayClassName: envoy-gateway
  listeners:
  - name: http
    protocol: HTTP
    port: 80
    allowedRoutes:
      namespaces:
        from: All
  - name: https
    protocol: HTTPS
    port: 443
    allowedRoutes:
      namespaces:
        from: All
    tls:
      mode: Terminate
      certificateRefs:
      - name: nebari-gateway-tls
        kind: Secret
EOF
  after cert-manager metallb
  kubectl wait --for=condition=Programmed gateway/nebari-gateway -n envoy-gateway-system --timeout=180s
}

# Keycloak in dev mode at /auth, as the operator's script installs it. Its
# master admin password is KC_ADMIN_PASSWORD (from the Secret the operator
# reads), not admin/admin. No CPU limit (the script's 1 CPU made its start
# the longest wait) and its probes asked every second from the start.
keycloak() {
  after cluster downloads
  kubectl create namespace keycloak --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  # The operator reads the master realm admin from nebari-realm-admin-credentials.
  local s
  for s in keycloak-admin-credentials:admin-username:admin-password nebari-realm-admin-credentials:username:password; do
    IFS=: read -r name ukey pkey <<<"$s"
    kubectl create secret generic "$name" -n keycloak \
      --from-literal="$ukey=admin" --from-literal="$pkey=$KC_ADMIN_PASSWORD" \
      --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  done
  cat >"$state/keycloak-values.yaml" <<'EOF'
replicas: 1
resources:
  requests:
    memory: "1Gi"
    cpu: "500m"
  limits:
    memory: "2Gi"
command:
  - "/opt/keycloak/bin/kc.sh"
  - "start-dev"
extraEnv: |
  - name: KC_BOOTSTRAP_ADMIN_USERNAME
    value: "admin"
  - name: KC_BOOTSTRAP_ADMIN_PASSWORD
    valueFrom:
      secretKeyRef:
        name: keycloak-admin-credentials
        key: admin-password
  - name: JAVA_OPTS_APPEND
    value: "-Xms512m -Xmx1536m"
http:
  relativePath: "/auth"
startupProbe: |
  httpGet:
    path: /auth/health/started
    port: http-internal
  initialDelaySeconds: 0
  periodSeconds: 1
  timeoutSeconds: 1
  failureThreshold: 300
readinessProbe: |
  httpGet:
    path: /auth/health/ready
    port: http-internal
  initialDelaySeconds: 0
  periodSeconds: 1
  timeoutSeconds: 1
EOF
  helm upgrade --install keycloak "$cache/keycloakx.tgz" -n keycloak \
    --set image.digest="$KC_IMAGE_DIGEST" --values "$state/keycloak-values.yaml" >/dev/null
  wait_for pod keycloak-keycloakx-0 -n keycloak
  kubectl wait --for=condition=Ready pod/keycloak-keycloakx-0 -n keycloak --timeout=300s
  realm
}

# The nebari realm as keycloak/setup.sh makes it, through the admin REST API.
realm() {
  kubectl port-forward -n keycloak svc/keycloak-keycloakx-http "$KC_PORT:80" >"$state/pf.log" 2>&1 &
  local pf=$! kc=http://127.0.0.1:$KC_PORT/auth token uid cid role
  until curl -fs -o /dev/null "$kc/realms/master"; do
    kill -0 "$pf" 2>/dev/null || { cat "$state/pf.log"; return 1; }
    sleep 0.2
  done
  token=$(curl -fsS "$kc/realms/master/protocol/openid-connect/token" \
    --data-urlencode grant_type=password --data-urlencode client_id=admin-cli \
    --data-urlencode username=admin --data-urlencode "password=$KC_ADMIN_PASSWORD" | jq -er .access_token)
  api() { curl -fsS -H "Authorization: Bearer $token" -H 'Content-Type: application/json' "$@"; }
  api -X POST "$kc/admin/realms" -d '{"realm":"nebari","enabled":true,"displayName":"Nebari","sslRequired":"external",
    "registrationAllowed":false,"loginWithEmailAllowed":true,"resetPasswordAllowed":true,"bruteForceProtected":true}'
  echo "realm nebari"
  for role in admin:"Administrator role" user:"Regular user role" developers:"Developers group" data-scientists:"Data Scientists group"; do
    api -X POST "$kc/admin/realms/nebari/roles" \
      -d "$(jq -n --arg n "${role%%:*}" --arg d "${role#*:}" '{name: $n, description: $d}')"
  done
  echo "roles admin, user, developers, data-scientists"
  api -X POST "$kc/admin/realms/nebari/users" -d '{"username":"admin","enabled":true,"emailVerified":true,
    "firstName":"Admin","lastName":"User","email":"admin@nebari.local"}'
  uid=$(api "$kc/admin/realms/nebari/users?username=admin&exact=true" | jq -er '.[0].id')
  api -X PUT "$kc/admin/realms/nebari/users/$uid/reset-password" \
    -d "$(jq -n --arg p "$KC_PASSWORD" '{type: "password", value: $p, temporary: false}')"
  api -X POST "$kc/admin/realms/nebari/users/$uid/role-mappings/realm" \
    -d "[$(api "$kc/admin/realms/nebari/roles/admin"),$(api "$kc/admin/realms/nebari/roles/user")]"
  echo "user admin, with its password and the roles admin and user"
  # Keycloak 26's lightweight access tokens leave out preferred_username and
  # sub; setup.sh adds them to admin-cli's access tokens in the realm.
  cid=$(api "$kc/admin/realms/nebari/clients?clientId=admin-cli" | jq -er '.[0].id')
  api -X POST "$kc/admin/realms/nebari/clients/$cid/protocol-mappers/models" -d '{"name":"at-preferred-username",
    "protocol":"openid-connect","protocolMapper":"oidc-usermodel-attribute-mapper","config":{"user.attribute":"username",
    "claim.name":"preferred_username","jsonType.label":"String","id.token.claim":"false","access.token.claim":"true",
    "userinfo.token.claim":"false","lightweight.claim":"false"}}'
  api -X POST "$kc/admin/realms/nebari/clients/$cid/protocol-mappers/models" -d '{"name":"at-sub",
    "protocol":"openid-connect","protocolMapper":"oidc-sub-mapper","config":{"access.token.claim":"true","lightweight.claim":"false"}}'
  echo "admin-cli mappers at-preferred-username, at-sub"
  kill "$pf"
}

operator() {
  after cluster downloads
  sed "s|image: quay.io/nebari/nebari-operator:v0.1.2\$|image: $OPERATOR_IMAGE|" "$cache/nebari-operator-install.yaml" |
    kubectl apply -f - >/dev/null
  kubectl wait --for=condition=available deployment/nebari-operator-controller-manager \
    -n nebari-operator-system --timeout=180s
}

if kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
  echo "Cluster '$CLUSTER_NAME' already exists, skipping setup"
  exit 0
fi

part cluster cluster
part downloads downloads
part prepull prepull
part metallb metallb
part cnpg cnpg
part envoy-gateway envoy_gateway
part cert-manager cert_manager
part gateway gateway
part keycloak keycloak
part operator operator

# The first part to fail ends the others.
for _ in "${pids[@]}"; do
  if ! wait -n; then
    echo "failed: $(ls "$state" | sed -n 's/^failed\.//p' | xargs)"
    exit 1
  fi
done
echo "cluster and Nebari stack ready in $SECONDS s"
# When each pod started and became ready, and how often it restarted.
kubectl get pods -A --sort-by=.status.startTime -o custom-columns='NAMESPACE:.metadata.namespace,POD:.metadata.name,STARTED:.status.startTime,READY:.status.conditions[?(@.type=="Ready")].lastTransitionTime,RESTARTS:.status.containerStatuses[*].restartCount'
kubectl get node -o jsonpath='{range .items[0].status.conditions[*]}{.type}={.status} since {.lastTransitionTime}{"\n"}{end}'
date -u +%FT%TZ
# Why a pod restarted.
kubectl get pods -A -o jsonpath='{range .items[?(@.status.containerStatuses[0].restartCount>0)]}{.metadata.namespace} {.metadata.name}{"\n"}{end}' |
  while read -r ns pod; do
    echo "--- $ns/$pod, before its restart:"
    kubectl logs -n "$ns" "$pod" --previous --all-containers --tail=15 || true
  done
