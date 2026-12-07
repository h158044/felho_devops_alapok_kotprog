#!/bin/sh
# kind klaszter + Argo CD + környezeti Secretek (futásidőben generált jelszóval) + Application-ök
set -eu
ARGO_VERSION=v2.13.2
kind get clusters | grep -qx watchdog || kind create cluster --name watchdog

kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd --server-side -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGO_VERSION}/manifests/install.yaml"
kubectl -n argocd rollout status deploy/argocd-server --timeout=300s

for env in dev staging prod; do
  ns="watchdog-$env"
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -
  if ! kubectl -n "$ns" get secret watchdog-secrets >/dev/null 2>&1; then
    pw=$(openssl rand -hex 16)
    kubectl -n "$ns" create secret generic watchdog-secrets \
      --from-literal=POSTGRES_USER=watchdog \
      --from-literal=POSTGRES_PASSWORD="$pw" \
      --from-literal=POSTGRES_DB=watchdog \
      --from-literal=DATABASE_URL="postgresql+psycopg://watchdog:${pw}@postgres:5432/watchdog"
  fi
done

kubectl apply -f deploy/argocd/
echo "Kész. Állapot: kubectl -n argocd get applications"
