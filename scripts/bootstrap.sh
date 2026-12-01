#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENVIRONMENT="${ENVIRONMENT:-dev}"
REGION="${AWS_REGION:-us-east-1}"
CLUSTER_NAME="${CLUSTER_NAME:-eks-gitops-${ENVIRONMENT}}"

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 1; }; }
need terraform
need aws
need kubectl
need helm
need python3

TFVARS="$ROOT/terraform/envs/$ENVIRONMENT/terraform.tfvars"
BACKEND="$ROOT/terraform/envs/$ENVIRONMENT/backend.hcl"
if [[ ! -f "$TFVARS" ]]; then
  echo "Create $TFVARS from terraform.tfvars.example first." >&2
  exit 1
fi
if grep -q "REPLACE_WITH_BOOTSTRAP" "$BACKEND"; then
  echo "Update $BACKEND with the bucket and lock table from terraform/bootstrap." >&2
  exit 1
fi

echo "==> terraform init and apply ($ENVIRONMENT)"
terraform -chdir="$ROOT/terraform" init -backend-config="envs/$ENVIRONMENT/backend.hcl"
terraform -chdir="$ROOT/terraform" apply -var-file="envs/$ENVIRONMENT/terraform.tfvars"

echo "==> kubeconfig"
aws eks update-kubeconfig --region "$REGION" --name "$CLUSTER_NAME"

echo "==> install Argo CD"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null
helm repo update >/dev/null
helm upgrade --install argocd argo/argo-cd \
  --namespace argocd --create-namespace \
  --version 7.7.0 \
  --set server.service.type=ClusterIP \
  --wait --timeout 10m

kubectl -n argocd rollout status deployment/argocd-server --timeout=300s >/dev/null
kubectl wait --for=condition=established crd/applications.argoproj.io --timeout=120s >/dev/null

echo "==> create the Grafana admin secret before the monitoring stack starts"
kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f - >/dev/null
if ! kubectl -n monitoring get secret grafana-admin >/dev/null 2>&1; then
  GRAFANA_PASSWORD="${GRAFANA_PASSWORD:-$(openssl rand -base64 24 | tr -d '/+=' | cut -c1-24)}"
  kubectl -n monitoring create secret generic grafana-admin \
    --from-literal=admin-user=admin \
    --from-literal=admin-password="$GRAFANA_PASSWORD" >/dev/null
  echo "Grafana admin password (store it now): $GRAFANA_PASSWORD"
fi

echo "==> render IRSA values from Terraform outputs"
"$ROOT/scripts/render-gitops.sh"

echo "==> register the AppProject and app-of-apps"
kubectl apply -f "$ROOT/gitops/projects/platform.yaml"
kubectl apply -f "$ROOT/gitops/bootstrap/root-app.yaml"

echo
echo "Argo CD:  kubectl -n argocd port-forward svc/argocd-server 8081:443"
echo "Login:    argocd admin initial-password -n argocd"
echo "Grafana:  kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80"
echo "App:      $ROOT/scripts/smoke-test.sh"
