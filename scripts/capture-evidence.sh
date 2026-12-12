#!/usr/bin/env bash
set -u

mode=${1:?Használat: scripts/capture-evidence.sh promotion|drift|rollback}

echo "Rögzítve: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "Típus: $mode"
echo "Aktuális Git állapot:"
git status --short
echo
echo "Argo CD alkalmazás:"
case "$mode" in
  promotion|rollback)
    kubectl -n argocd get application watchdog-prod -o wide
    echo
    echo "Prod API deployment:"
    kubectl -n watchdog-prod get deployment watchdog-api -o wide
    kubectl -n watchdog-prod get deployment watchdog-api \
      -o jsonpath='image={.spec.template.spec.containers[0].image} desired={.spec.replicas} ready={.status.readyReplicas}{"\n"}'
    echo
    kubectl -n watchdog-prod get pods -o wide
    if [[ "$mode" == promotion ]]; then
      echo
      echo "Promóciós workflow futások:"
      if command -v gh >/dev/null 2>&1; then
        gh run list --workflow promote-prod.yml --limit 5
      else
        echo "A gh nincs telepítve; a workflow futáslista kimaradt."
      fi
    fi
    if [[ "$mode" == rollback ]]; then
      echo
      echo "Ez az aktuális prod állapot pillanatképe. Önmagában nem bizonyít rollbacket."
    fi
    ;;
  drift)
    echo "Drift előtti deployment:"
    kubectl -n watchdog-dev get deployment watchdog-api -o wide
    echo
    echo "Replikaszám átállítása 5-re:"
    kubectl -n watchdog-dev scale deployment/watchdog-api --replicas=5
    kubectl -n watchdog-dev get deployment watchdog-api -o wide

    original=$(kubectl -n watchdog-dev get deployment watchdog-api \
      -o jsonpath='{.spec.replicas}')
    echo
    echo "Várakozás, hogy az Argo CD visszaállítsa a Gitben megadott értéket..."
    for _ in $(seq 1 60); do
      current=$(kubectl -n watchdog-dev get deployment watchdog-api \
        -o jsonpath='{.spec.replicas}')
      if [[ "$current" != "5" ]]; then
        break
      fi
      sleep 2
    done

    echo
    echo "Argo CD alkalmazás és visszaállt deployment:"
    kubectl -n argocd get application watchdog-dev -o wide
    kubectl -n watchdog-dev get deployment watchdog-api -o wide
    kubectl -n watchdog-dev get pods -o wide
    ;;
  *)
    echo "Ismeretlen típus: $mode" >&2
    exit 2
    ;;
esac
