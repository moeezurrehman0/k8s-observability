KPS_VERSION     ?= 94.5.0
PODINFO_VERSION ?= 6.17.0
KPS_CHART       := oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack

.PHONY: up down cluster secrets stack apps dashboards

up: cluster secrets stack apps dashboards
	@echo "Grafana: kubectl -n monitoring port-forward svc/kps-grafana 3000:80"

cluster:
	kind create cluster --config kind/cluster.yaml

secrets:
	kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
	kubectl -n monitoring create secret generic grafana-admin \
	  --from-literal=admin-user=admin \
	  --from-literal=admin-password="$$(openssl rand -base64 18)" \
	  --dry-run=client -o yaml | kubectl apply -f -
	set -a; . ./.env; set +a; \
	kubectl -n monitoring create secret generic alertmanager-discord \
	  --from-literal=webhook-url="$$DISCORD_WEBHOOK_URL" \
	  --dry-run=client -o yaml | kubectl apply -f -

stack:
	helm upgrade --install kps $(KPS_CHART) --version $(KPS_VERSION) \
	  -n monitoring -f helm/values.yaml --wait --timeout 10m

apps:
	helm upgrade --install podinfo oci://ghcr.io/stefanprodan/charts/podinfo \
	  --version $(PODINFO_VERSION) -n demo --create-namespace --set replicaCount=2
	kubectl apply -f manifests/podinfo-servicemonitor.yaml -f manifests/rules/

dashboards:
	kubectl apply --server-side -k dashboards/

down:
	kind delete cluster --name obs
