#!/bin/sh
# Valós GitHub/Argo/Kubernetes állapot rögzítése; titkos adatot nem olvas ki.
set -eu
mode=${1:-}
case "$mode" in
  rollback) out=evidence/gitops-07-rollback.txt; app=watchdog-prod; ns=watchdog-prod ;;
  promotion) out=evidence/gitops-prod-promotion.txt; app=watchdog-prod; ns=watchdog-prod ;;
  drift) out=evidence/gitops-drift.txt; app=watchdog-dev; ns=watchdog-dev ;;
  *) echo "Használat: $0 {rollback|promotion|drift}" >&2; exit 2 ;;
esac
mkdir -p evidence
{
  echo "Rögzítve: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Mód: $mode"
  echo "Git HEAD: $(git rev-parse --short HEAD)"
  echo "Git commit:"
  git log -1 --oneline
  if [ "$mode" = promotion ]; then
    echo "\nLegutóbbi prod promóciós workflow futások:"
    gh run list --workflow promote-prod.yml --limit 5
  fi
  echo "\nArgo CD alkalmazás: $app"
  argocd app get "$app"
  echo "\nAPI rollout history ($ns):"
  kubectl -n "$ns" rollout history deployment/watchdog-api
  echo "\nAPI image és replikaállapot ($ns):"
  kubectl -n "$ns" get deployment watchdog-api -o wide
  kubectl -n "$ns" get deployment watchdog-api -o jsonpath='image={.spec.template.spec.containers[0].image} desired={.spec.replicas} ready={.status.readyReplicas}{"\\n"}'
} > "$out" 2>&1
printf 'Bizonyíték rögzítve: %s\n' "$out"