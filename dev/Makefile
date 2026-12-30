# Local development for javo-pack on kind.
#
# Creates a kind cluster with the Nebari stack the operator's own dev scripts
# install (MetalLB, Envoy Gateway, cert-manager, Keycloak, nebari-operator)
# and CloudNativePG,
# installs the pack with both NebariApps enabled, and signs in to Tapas through
# the gateway with a Keycloak user (verify-signin.sh).
#
# Prerequisites: docker, kind, helm, kubectl, curl, jq, openssl.
#
# The kubeconfig lives in dev/.cache/kubeconfig, so ~/.kube/config is never
# touched. Export it to use kubectl yourself:
#   export KUBECONFIG=$(pwd)/.cache/kubeconfig
#
# Usage:
#   make cluster        Create the cluster and the Nebari stack (about a minute)
#   make vendor-javo    Package the Tapas chart from JAVO_CHART_DIR into ../charts/
#   make load-image     Load JAVO_IMAGE into the kind nodes
#   make up             Install the pack (needs vendor-javo and load-image first)
#   make verify         Sign in through the gateway with Keycloak and open Tapas
#   make check-upgrade  Check that an install on SQLite is not upgraded onto an empty database
#   make down           Delete the cluster
#
# Before the Tapas chart is published, point JAVO_CHART_DIR at a checkout:
#   make vendor-javo JAVO_CHART_DIR=~/src/javo/deploy/helm/javo
# After it is published, `helm dependency build ..` pulls it from GHCR instead.

CLUSTER_NAME   ?= javo-pack-dev
export CLUSTER_NAME
CACHE_DIR      := .cache
KUBECONFIG     := $(abspath $(CACHE_DIR))/kubeconfig
export KUBECONFIG

CHART_DIR      := ..
NAMESPACE      ?= javo
RELEASE        ?= javo-pack
JAVO_CHART_DIR ?=
JAVO_IMAGE     ?= quay.io/nebari/javo:0.1.0
VALUES         ?= ../examples/kind-values.yaml
# Extra helm flags, for example -f my-overrides.yaml
HELM_ARGS      ?=

# The images the pack's pods start with (Tapas and its Postgres, by digest,
# from the vendored javo chart) and verify-signin.sh's app, pulled into the
# node while the stack starts (cluster.sh). Empty before the chart is vendored.
PACK_IMAGES = $(shell helm template $(RELEASE) $(CHART_DIR) -n $(NAMESPACE) -f $(VALUES) \
	--api-versions admissionregistration.k8s.io/v1/ValidatingAdmissionPolicy 2>/dev/null | \
	sed -n 's/^ *\(image\|imageName\): *"\([^"]*@sha256:[0-9a-f]*\)"$$/\2/p' | sort -u) \
	$(shell sed -n 's/^APP_IMAGE=.*:-\(.*\)}$$/\1/p' verify-signin.sh)

.PHONY: cluster vendor-javo load-image up verify check-upgrade down

# Every pin (charts, manifests, images) and what each part does: cluster.sh.
cluster:
	PREPULL_IMAGES="$(PACK_IMAGES)" ./cluster.sh

vendor-javo:
	@test -n "$(JAVO_CHART_DIR)" || { echo "set JAVO_CHART_DIR to the javo chart directory"; exit 1; }
	mkdir -p $(CHART_DIR)/charts
	helm package $(JAVO_CHART_DIR) -d $(CHART_DIR)/charts

load-image:
	kind load docker-image $(JAVO_IMAGE) --name $(CLUSTER_NAME)

up:
	kubectl create namespace $(NAMESPACE) --dry-run=client -o yaml | kubectl apply -f -
	kubectl label namespace $(NAMESPACE) nebari.dev/managed=true --overwrite
	helm upgrade --install $(RELEASE) $(CHART_DIR) -n $(NAMESPACE) -f $(VALUES) $(HELM_ARGS) --wait --timeout 5m
	kubectl wait -n $(NAMESPACE) --for=condition=Ready nebariapp --all --timeout=180s
	kubectl get nebariapp -n $(NAMESPACE)
	@# When each pod started and became ready.
	@kubectl get pods -n $(NAMESPACE) --sort-by=.status.startTime -o custom-columns='POD:.metadata.name,STARTED:.status.startTime,READY:.status.conditions[?(@.type=="Ready")].lastTransitionTime,RESTARTS:.status.containerStatuses[*].restartCount'

verify:
	NAMESPACE=$(NAMESPACE) ./verify-signin.sh

check-upgrade:
	./check-upgrade.sh

down:
	kind delete cluster --name $(CLUSTER_NAME) --kubeconfig $(KUBECONFIG)
