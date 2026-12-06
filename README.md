# k8s-observability

A reproducible Kubernetes monitoring lab: **Prometheus, Alertmanager and Grafana** (kube-prometheus-stack) on a 3-node **kind** cluster, with alert routing to Discord and dashboards provisioned from git. One command builds it, one command tears it down.

It's the monitoring foundation for my AI-infrastructure homelab: the same patterns (ServiceMonitors, recording rules, alert routing, dashboards as code) carry over to GPU nodes (dcgm-exporter) and Slurm clusters later.

![lint](https://github.com/<your-user>/k8s-observability/actions/workflows/lint.yml/badge.svg)

## Architecture

```mermaid
flowchart LR
  subgraph kind["kind cluster 'obs' (1 control plane + 2 workers)"]
    direction LR
    subgraph targets["Scrape targets"]
      NE[node-exporter<br/>DaemonSet]
      KSM[kube-state-metrics]
      CP[apiserver, etcd, scheduler,<br/>controller-manager, kube-proxy]
      APP[podinfo demo app<br/>namespace demo]
    end
    OP[Prometheus Operator]
    PROM[(Prometheus)]
    AM[Alertmanager]
    GF[Grafana + dashboard sidecar]
    targets -->|scrape /metrics| PROM
    OP -->|ServiceMonitors + PrometheusRules| PROM
    PROM -->|firing alerts| AM
    PROM --> GF
  end
  GIT[(This repo:<br/>values, rules, dashboard JSON)] -->|helm / kubectl apply| OP
  GIT -->|ConfigMap| GF
  AM -->|webhook| DC[Discord #alerts]
```

Nothing is configured by hand in a web UI: Prometheus config comes from Kubernetes objects the Operator watches, and Grafana loads dashboards from labelled ConfigMaps.

## What it demonstrates

- **Helm with pinned versions:** kube-prometheus-stack installed from its OCI registry at a fixed chart version, configured through one `values.yaml`.
- **Control-plane metrics on kubeadm/kind:** kubeadm binds the controller-manager, scheduler, etcd and kube-proxy metrics to `127.0.0.1`. The kind config patches them to `0.0.0.0` at cluster creation so every target is scraped.
- **Monitoring your own app:** a hand-written `ServiceMonitor` for the podinfo demo app (Service label → endpoints → named port → `/metrics`).
- **PromQL and recording rules:** `PrometheusRule` objects that pre-compute CPU per namespace and node memory use, named by the `level:metric:operations` convention.
- **Alerting:** a critical alert (`PodinfoDown`, built on `absent()`) and a warning alert that reuses a recording rule. Alertmanager groups, routes (Watchdog muted) and inhibits them, then posts to Discord with resolve notifications.
- **Secrets kept out of git:** the Grafana admin password is generated at deploy time; the Discord webhook URL lives in an untracked `.env`, goes into a Kubernetes Secret, and Alertmanager reads it from a mounted file (`webhook_url_file`).
- **Dashboards as code:** dashboard JSON in `dashboards/`, turned into a labelled ConfigMap by kustomize and loaded by Grafana's sidecar.
- **CI:** GitHub Actions lints every YAML file and validates the dashboard JSON on each push.

## Requirements

- Linux or WSL2 with Docker
- [kind](https://kind.sigs.k8s.io/), kubectl, [Helm](https://helm.sh/) 3.8+ (for OCI charts), make, openssl
- About 6 GB of free RAM
- A Discord server where you can create a webhook (for alerts)

## Quickstart

```bash
git clone git@github.com:<your-user>/k8s-observability.git
cd k8s-observability

cp .env.example .env
nano .env          # DISCORD_WEBHOOK_URL=<your webhook URL>

make up            # cluster, secrets, monitoring stack, demo app, rules, dashboards (~5 min)
```

Open the web UIs (each command in the background):

```bash
kubectl -n monitoring port-forward svc/kps-grafana 3000:80 >/dev/null &
kubectl -n monitoring port-forward svc/kps-prometheus 9090:9090 >/dev/null &
kubectl -n monitoring port-forward svc/kps-alertmanager 9093:9093 >/dev/null &

# Grafana login: admin / this password
kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
```

| UI | URL |
| --- | --- |
| Grafana | http://localhost:3000 |
| Prometheus | http://localhost:9090 |
| Alertmanager | http://localhost:9093 |

Tear everything down:

```bash
make down
```

### Make targets

| Target | What it does |
| --- | --- |
| `make up` | Runs all of the targets below in order |
| `make cluster` | Creates the kind cluster from `kind/cluster.yaml` |
| `make secrets` | Creates the `monitoring` namespace, a random Grafana admin password and the Discord webhook Secret |
| `make stack` | Installs or upgrades kube-prometheus-stack with `helm/values.yaml` |
| `make apps` | Installs podinfo, its ServiceMonitor and the rule files |
| `make dashboards` | Applies the dashboard ConfigMap (`kubectl apply --server-side -k`) |
| `make down` | Deletes the cluster |

## Try it

**Every target is up.** In Prometheus, `up == 0` returns no data.

**Fire an alert.**

```bash
kubectl -n demo scale deployment podinfo --replicas=0   # PodinfoDown: Pending → Firing after 1 min → Discord
kubectl -n demo scale deployment podinfo --replicas=2   # RESOLVED message within ~5 min
```

**Generate traffic** for the podinfo panel (half the requests return HTTP 500):

```bash
kubectl -n demo run load --image=busybox:1.36 --restart=Never -- \
  sh -c 'while true; do wget -qO- http://podinfo:9898/ >/dev/null; wget -qO- http://podinfo:9898/status/500 >/dev/null 2>&1; sleep 0.2; done'
```

**Useful queries:**

```promql
# CPU cores used per namespace (recording rule)
namespace:container_cpu_usage:sum_rate5m

# podinfo requests per second by HTTP status
sum by (status) (rate(http_request_duration_seconds_count{namespace="demo"}[2m]))

# API server p99 latency (seconds)
histogram_quantile(0.99, sum by (le) (rate(apiserver_request_duration_seconds_bucket{verb!="WATCH"}[5m])))
```

## Repository layout

```text
k8s-observability/
├── Makefile                       # make up / make down
├── .env.example                   # copy to .env, add the Discord webhook URL
├── kind/cluster.yaml              # 3 nodes + kubeadm patches exposing control-plane metrics
├── helm/values.yaml               # kube-prometheus-stack settings and Alertmanager routing
├── manifests/
│   ├── podinfo-servicemonitor.yaml
│   └── rules/
│       ├── recording.yaml         # PrometheusRule: recording rules
│       └── alerts.yaml            # PrometheusRule: alert rules
├── dashboards/
│   ├── kustomization.yaml         # JSON → ConfigMap labelled grafana_dashboard: "1"
│   └── homelab-overview.json
└── .github/workflows/lint.yml     # yamllint + dashboard JSON validation
```

## Versions

| Component | Version |
| --- | --- |
| kube-prometheus-stack (Helm chart) | 94.5.0 (Prometheus Operator v0.95.2) |
| podinfo (Helm chart) | 6.17.0 |
| Kubernetes | kind's default node image |

Chart versions are pinned in the `Makefile`.

## Lessons learned

| Problem | Cause | Fix |
| --- | --- | --- |
| controller-manager, scheduler, etcd and kube-proxy targets down with "connection refused" | kubeadm binds their metrics endpoints to `127.0.0.1`; Prometheus runs in another pod | `kubeadmConfigPatches` in `kind/cluster.yaml` set them to `0.0.0.0` at cluster creation |
| Patching those manifests on the running cluster timed out the API server | Editing `etcd.yaml` restarts etcd, and the API server can't answer while etcd is down | Configure it declaratively at creation instead of patching a live control plane |
| A new ServiceMonitor or rule is ignored | By default Prometheus only selects objects labelled with the Helm release | `*SelectorNilUsesHelmValues: false` in `values.yaml` |
| Port-forward dies after `helm upgrade` | `port-forward` is tied to one pod; an upgrade replaces the pod | Reconnect, or expose the UIs through NodePort + kind `extraPortMappings` |
| `unknown function "label_values"` in a Grafana panel | `label_values()` is a Grafana variable function, not PromQL | Use it only in dashboard variables |
| Helm's install notes point to a Grafana secret that doesn't exist | The notes are a static template that ignores `admin.existingSecret` | Read the password from the `grafana-admin` Secret |

## Roadmap

- [ ] Permanent access to the UIs (NodePort + kind `extraPortMappings`)
- [ ] `promtool check rules` in CI
- [ ] Runbook links in alert annotations
- [ ] GPU metrics with dcgm-exporter and a GPU dashboard
- [ ] Slurm cluster metrics with prometheus-slurm-exporter
