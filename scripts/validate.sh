#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

echo "==> terraform fmt"
terraform -chdir=terraform fmt -check -recursive

echo "==> terraform validate"
terraform -chdir=terraform init -backend=false -input=false >/dev/null
terraform -chdir=terraform validate

echo "==> terraform bootstrap validate"
terraform -chdir=terraform/bootstrap init -backend=false -input=false >/dev/null
terraform -chdir=terraform/bootstrap validate

echo "==> python tests"
PYTHONPATH=app python -m pytest -q app/tests

echo "==> helm lint and template"
helm lint charts/hello-sre
helm template hello-sre charts/hello-sre -f charts/hello-sre/values-prod.yaml > /tmp/hello-sre-rendered.yaml

if command -v kubeconform >/dev/null 2>&1; then
  echo "==> kubeconform"
  kubeconform -strict -summary -ignore-missing-schemas /tmp/hello-sre-rendered.yaml
fi

if command -v actionlint >/dev/null 2>&1; then
  echo "==> actionlint"
  actionlint
fi

if command -v shellcheck >/dev/null 2>&1; then
  echo "==> shellcheck"
  shellcheck scripts/*.sh
fi

if command -v hadolint >/dev/null 2>&1; then
  echo "==> hadolint"
  hadolint app/Dockerfile
fi

echo "All available checks passed."
