#!/usr/bin/env bash
# kubeadm binds these metrics endpoints to 127.0.0.1; Prometheus needs 0.0.0.0.
set -euo pipefail
CP=obs-control-plane

# Static pods: kubelet restarts them when their manifest changes
docker exec "$CP" sed -i 's/--bind-address=127.0.0.1/--bind-address=0.0.0.0/' \
  /etc/kubernetes/manifests/kube-controller-manager.yaml \
  /etc/kubernetes/manifests/kube-scheduler.yaml
docker exec "$CP" sed -i 's#--listen-metrics-urls=http://127.0.0.1:2381#--listen-metrics-urls=http://0.0.0.0:2381#' \
  /etc/kubernetes/manifests/etcd.yaml

# kube-proxy reads its config from a ConfigMap
kubectl -n kube-system get configmap kube-proxy -o yaml \
  | sed 's/metricsBindAddress: ""/metricsBindAddress: 0.0.0.0:10249/' \
  | kubectl apply -f -
kubectl -n kube-system rollout restart daemonset kube-proxy
EOF
