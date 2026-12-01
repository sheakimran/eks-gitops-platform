#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

terraform -chdir="$ROOT/terraform" output -json > "$TMP"
python3 - "$TMP" "$ROOT" <<'PY'
import json
import pathlib
import string
import sys

outputs = json.loads(pathlib.Path(sys.argv[1]).read_text())
root = pathlib.Path(sys.argv[2])
templates = root / "gitops" / "values" / "templates"
generated = root / "gitops" / "values" / "generated"

values = {
    "external-secrets.yaml": {
        "EXTERNAL_SECRETS_ROLE_ARN": outputs["external_secrets_role_arn"]["value"],
    },
    "cluster-autoscaler.yaml": {
        "CLUSTER_AUTOSCALER_ROLE_ARN": outputs["cluster_autoscaler_role_arn"]["value"],
        "CLUSTER_NAME": outputs["cluster_name"]["value"],
        "AWS_REGION": outputs["aws_region"]["value"],
    },
    "aws-load-balancer-controller.yaml": {
        "LBC_ROLE_ARN": outputs["aws_load_balancer_controller_role_arn"]["value"],
        "CLUSTER_NAME": outputs["cluster_name"]["value"],
        "AWS_REGION": outputs["aws_region"]["value"],
        "VPC_ID": outputs["vpc_id"]["value"],
    },
}

for filename, mapping in values.items():
    source = templates / f"{filename}.tmpl"
    target = generated / filename
    target.write_text(string.Template(source.read_text()).substitute(mapping))
    print(f"rendered {target.relative_to(root)}")
PY

echo
echo "Generated values contain account-specific IRSA ARNs. Commit them only if"
echo "the repository is private; otherwise let the bootstrap pipeline render them."
