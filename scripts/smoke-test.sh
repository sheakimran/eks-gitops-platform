#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-hello-sre}"

echo "==> waiting for the hello-sre rollout"
kubectl -n "$NAMESPACE" rollout status deployment \
  -l app.kubernetes.io/name=hello-sre --timeout=180s

SERVICE="$(kubectl -n "$NAMESPACE" get svc \
  -l app.kubernetes.io/name=hello-sre \
  -o jsonpath='{.items[0].metadata.name}')"

kubectl -n "$NAMESPACE" port-forward "svc/$SERVICE" 8080:80 >/tmp/hello-sre-port-forward.log 2>&1 &
PF_PID=$!
trap 'kill "$PF_PID" 2>/dev/null || true' EXIT

for _ in $(seq 1 30); do
  curl -fsS http://127.0.0.1:8080/healthz >/dev/null 2>&1 && break
  sleep 1
done

echo "==> health, readiness and metrics"
curl -fsS http://127.0.0.1:8080/healthz
echo
curl -fsS http://127.0.0.1:8080/readyz
echo
for _ in $(seq 1 25); do curl -fsS 'http://127.0.0.1:8080/work?items=2' >/dev/null; done
curl -fsS http://127.0.0.1:8080/metrics | grep -E '^http_requests_total|^http_request_duration_seconds_count' | head -10

echo
echo "Smoke test passed. Check Argo CD sync status with: kubectl -n argocd get applications"
