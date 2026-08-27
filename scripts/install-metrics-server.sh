#!/bin/bash
# ============================================================
# install-metrics-server.sh
# Instala metrics-server y aplica patch para clusters kubeadm locales
# ============================================================
set -euxo pipefail

KUBECONFIG=/etc/kubernetes/admin.conf
export KUBECONFIG

echo ">>> Instalando metrics-server"
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

echo ">>> Aplicando patch (kubelet insecure TLS + InternalIP)"
kubectl -n kube-system patch deployment metrics-server --type=json -p='[
  {"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"},
  {"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-preferred-address-types=InternalIP,Hostname,ExternalIP"}
]'

echo ">>> Esperando métricas del API"
kubectl -n kube-system rollout status deploy/metrics-server --timeout=180s
kubectl top nodes || true

echo ">>> install-metrics-server.sh COMPLETADO"
