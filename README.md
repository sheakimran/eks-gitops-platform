# Production EKS GitOps Platform

![ci](https://github.com/sheakimran/eks-gitops-platform/actions/workflows/ci.yml/badge.svg)
![deploy](https://github.com/sheakimran/eks-gitops-platform/actions/workflows/deploy.yml/badge.svg)

A production-shaped AWS EKS platform built with Terraform, Argo CD, Helm and GitHub Actions. It is designed to answer the interview question: **Can you build and operate the platform, not just deploy an app?**

## What this project proves

| Competency | Evidence in this repository |
|---|---|
| AWS network design | Three-AZ VPC, public/private subnets, per-AZ NAT, VPC flow logs, S3/DynamoDB gateway endpoints, optional interface endpoints |
| EKS operations | Managed node group, private nodes, KMS secret encryption, control-plane audit logs, managed add-ons, access entries |
| IAM without static keys | IRSA roles for External Secrets, Cluster Autoscaler and AWS Load Balancer Controller; no access keys anywhere |
| Infrastructure as Code | Reusable VPC and EKS modules, remote S3 state, DynamoDB locking, dev/prod tfvars, terraform validate in CI |
| GitOps | Argo CD app-of-apps, AppProject, ApplicationSet, automated sync, prune and self-heal |
| Kubernetes delivery | Hardened Helm chart with probes, HPA, PDB, topology spread, NetworkPolicy and ServiceMonitor |
| CI/CD | Test, build, lint, policy-check and release workflow that opens a GitOps pull request |
| Security | Private workers, restricted API CIDRs, non-root/read-only containers, dropped capabilities, encrypted storage |
| Observability | kube-prometheus-stack, Grafana, ServiceMonitor and an app exposing RED metrics |

## Architecture

```mermaid
flowchart LR
  Dev[Developer] -->|pull request| CI[GitHub Actions]
  CI -->|tests, build| GHCR[(GHCR image)]
  CI -->|tag bump PR| Git[(GitOps repo)]
  Git -->|sync| Argo[Argo CD]
  Argo --> Addons[Platform add-ons]
  Argo --> App[hello-sre workload]
  TF[Terraform] --> VPC[3-AZ VPC]
  TF --> EKS[EKS control plane + managed nodes]
  TF --> IAM[IRSA roles]
  Users[Users] --> NLB[AWS NLB] --> Ingress[ingress-nginx] --> App
  App -->|/metrics| Prom[Prometheus] --> Graf[Grafana]
  ESO[External Secrets] --> SM[AWS Secrets Manager]
  CA[Cluster Autoscaler] --> ASG[(Managed node group)]
  LBC[AWS Load Balancer Controller] --> NLB
```

### Request path

1. ingress-nginx is exposed through a network load balancer managed by the AWS Load Balancer Controller.
2. The controller authenticates with IRSA, so no AWS keys exist in the cluster.
3. Argo CD reconciles the Helm chart from Git every three minutes by default.
4. Prometheus discovers the app through its ServiceMonitor; Grafana reads Prometheus.

## Repository layout

```text
app/                         FastAPI workload, Prometheus metrics, tests, non-root Dockerfile
charts/hello-sre/            Helm chart (Deployment, Service, Ingress, HPA, PDB, NetworkPolicy)
terraform/                   Root module, reusable VPC/EKS modules, state bootstrap
terraform/envs/dev|prod/     Backend and tfvars examples for each environment
gitops/bootstrap/            Root Argo CD Application
gitops/apps/                 ApplicationSet + workload Applications
gitops/manifests/            StorageClass and External Secrets ClusterSecretStore
gitops/values/               Helm values, plus generated IRSA values
scripts/                     bootstrap, render, smoke test, validation
.github/workflows/           CI and release pipeline
docs/                        architecture decisions and operations runbook
```

## Local validation (no AWS account required)

Prerequisites: Python 3.12, Helm 3.16+, Terraform 1.9+, kubectl, and optionally kubeconform, hadolint, shellcheck, actionlint.

```bash
python -m pip install -r app/requirements-dev.txt
PYTHONPATH=app pytest -q app/tests
helm lint charts/hello-sre
helm template hello-sre charts/hello-sre -f charts/hello-sre/values-prod.yaml
terraform -chdir=terraform init -backend=false
terraform -chdir=terraform validate
./scripts/validate.sh
```

On Windows, run the Bash scripts from WSL or Git Bash. Terraform, Helm and Python are native Windows binaries in this workspace and were used for validation.

## Deploy to AWS: complete guide

### 0. What it costs

This is a real AWS deployment. A dev environment with two m6i.large nodes, one NAT gateway, one NLB, 50 GiB of Prometheus storage and 15 days of retention costs roughly **$250-$350/month** in us-east-1 at the time of writing. Production with three NAT gateways, three larger nodes and more storage is higher. Destroy the stack when you are finished; see Teardown.

### 1. Prerequisites

- AWS CLI v2 logged in with an account/role that can create VPC, EKS, IAM, KMS, CloudWatch and S3 resources.
- Terraform >= 1.9.0, Helm >= 3.16, kubectl >= 1.29, Python 3, Bash.
- An AWS region with at least three availability zones. Examples use us-east-1.
- The GitHub repository URL must match the manifests. This repo assumes https://github.com/sheakimran/eks-gitops-platform.git; replace it in gitops/ if you fork it.

```bash
aws sts get-caller-identity
aws configure get region
terraform version
helm version
kubectl version --client
```

### 2. Create the remote state bucket

```bash
cd terraform/bootstrap
terraform init
terraform apply
cd ../..
```

The bootstrap stack creates an encrypted, versioned S3 bucket, a KMS key, and a DynamoDB lock table. It has prevent_destroy on the bucket, which is intentional: losing Terraform state is worse than a failed destroy.

Copy the outputs into terraform/envs/dev/backend.hcl:

```hcl
bucket         = "eks-gitops-tfstate-xxxxxxxx"
key            = "eks-gitops/dev/terraform.tfstate"
region         = "us-east-1"
dynamodb_table = "eks-gitops-tfstate-lock"
encrypt        = true
```

Repeat for terraform/envs/prod/backend.hcl if you deploy production.

### 3. Configure the environment

```bash
cp terraform/envs/dev/terraform.tfvars.example terraform/envs/dev/terraform.tfvars
# edit project_name, region, node sizes, and API access CIDRs
```

For production, copy terraform/envs/prod/terraform.tfvars.example and replace the example 198.51.100.10/32 with your office or VPN egress CIDR. Never leave a production API endpoint open to 0.0.0.0/0.

### 4. Provision the platform and register GitOps

The bootstrap script is idempotent: it initializes state, applies Terraform, updates kubeconfig, installs Argo CD, creates the Grafana admin secret, renders IRSA ARNs, and applies the AppProject and root Application.

```bash
chmod +x scripts/*.sh
./scripts/bootstrap.sh
```

Equivalent manual steps:

```bash
terraform -chdir=terraform init -backend-config=envs/dev/backend.hcl
terraform -chdir=terraform apply -var-file=envs/dev/terraform.tfvars
aws eks update-kubeconfig --region us-east-1 --name eks-gitops-dev
helm repo add argo https://argoproj.github.io/argo-helm
helm upgrade --install argocd argo/argo-cd -n argocd --create-namespace --version 7.7.0 --wait
./scripts/render-gitops.sh
kubectl apply -f gitops/projects/platform.yaml
kubectl apply -f gitops/bootstrap/root-app.yaml
```

### 5. Verify the deployment

```bash
kubectl get nodes -o wide
kubectl -n argocd get applications
kubectl -n hello-sre get deploy,pods,hpa,pdb,svc,ingress
kubectl -n monitoring get servicemonitor
./scripts/smoke-test.sh
```

Expected: all Applications are Synced and Healthy; three hello-sre pods are spread across zones; the HPA has CPU metrics; the PDB allows one voluntary disruption; the smoke test prints Prometheus counters.

Get the NLB hostname and test through the ingress:

```bash
kubectl -n ingress-nginx get svc ingress-nginx-controller
curl -H 'Host: hello-sre.local' http://<NLB-HOSTNAME>/healthz
```

Argo CD UI:

```bash
kubectl -n argocd port-forward svc/argocd-server 8081:443
# https://localhost:8081
argocd admin initial-password -n argocd
```

Grafana:

```bash
kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
# http://localhost:3000  (user: admin, password printed by scripts/bootstrap.sh)
```

### 6. Release flow

```bash
git tag v1.0.1
git push origin v1.0.1
```

.github/workflows/deploy.yml builds and pushes ghcr.io/<owner>/hello-sre:v1.0.1, then opens a pull request that bumps charts/hello-sre/values-prod.yaml. Merge the PR; Argo CD detects the commit and performs a rolling update. This is the key GitOps property: **the cluster never receives an imperative kubectl set image from CI**.

## Engineering decisions

| Decision | Why | Trade-off |
|---|---|---|
| Managed node group + Cluster Autoscaler | Simple, supported, predictable for a portfolio platform | Karpenter is faster and more flexible for large, heterogeneous fleets; it is the natural next iteration |
| IRSA rather than Pod Identity | Mature, portable, easy to audit in IAM | Pod Identity removes the OIDC trust-policy boilerplate; the agent is installed so a migration is possible |
| Argo CD app-of-apps + ApplicationSet | One root Application bootstraps all add-ons; ApplicationSet keeps repetitive Helm apps DRY | A single root app can be a blast radius; AppProjects and PR review limit it |
| Helm for the workload | Standard, reviewable values, easy HPA/PDB/ServiceMonitor composition | Kustomize is better for pure manifest overlays; Helm is better for third-party charts |
| Private nodes, public API with CIDR allow-list | kubectl works without a bastion while access is restricted | A fully private endpoint needs a VPN/bastion and private DNS |
| One root module + per-environment tfvars | Less duplication than copy-pasted environments | Workspaces or Terragrunt become useful at larger scale |

## Security controls

- Worker nodes and pods run in private subnets; only the NLB and EKS API are public.
- EKS secrets are encrypted with a customer-managed KMS key; all five control-plane log types are enabled.
- No long-lived AWS credentials. External Secrets, Cluster Autoscaler and the Load Balancer Controller use IRSA.
- The app runs as UID 10001, non-root, with a read-only root filesystem, no privilege escalation, and all Linux capabilities dropped.
- NetworkPolicy limits ingress to the ingress and monitoring namespaces and egress to DNS.
- Images are built from a pinned base, run as non-root, and the release workflow generates SBOM and provenance attestations.
- GitHub Actions has least-privilege permissions per workflow; the release job uses GITHUB_TOKEN and OIDC only.
- Terraform state is encrypted, versioned and locked; the bucket blocks public access and insecure transport.

See docs/architecture.md for threat model details and known gaps.

## Reliability controls

- Three replicas in production, spread across zones with topologySpreadConstraints.
- Rolling updates with maxUnavailable: 0 and a 30-second termination grace period.
- Readiness and liveness probes; startup is fast enough that a separate startup probe is unnecessary.
- HPA on CPU with a conservative scale-down stabilization window.
- PodDisruptionBudget for voluntary disruptions.
- Automated Argo CD sync with self-heal and prune; drift is corrected continuously.
- Prometheus ServiceMonitor plus RED metrics (http_requests_total, http_request_duration_seconds).

## Operations

The detailed runbook is in docs/runbook.md. The most common checks are:

```bash
kubectl -n argocd get applications
kubectl -n hello-sre describe pod <pod>
kubectl -n hello-sre logs deploy/hello-sre-hello-sre --tail=100
kubectl -n kube-system logs deploy/cluster-autoscaler --tail=100
kubectl -n kube-system logs deploy/aws-load-balancer-controller --tail=100
kubectl -n external-secrets logs deploy/external-secrets --tail=100
```

## Validation performed in this workspace

| Check | Result |
|---|---|
| terraform fmt -check -recursive | pass |
| terraform init -backend=false && terraform validate | pass (root and bootstrap) |
| helm lint and helm template | pass (8 resources rendered) |
| kubeconform on rendered manifests | 7 valid, 1 CRD skipped, 0 invalid |
| Python unit tests | 4 passed |
| actionlint / shellcheck / hadolint | pass |

These are static checks, not a deployment. No AWS resources were created from this workspace; a live terraform apply requires the reader's credentials and will incur cost.

## Teardown

```bash
# Delete the app-of-apps first so Argo CD does not fight Terraform over shared resources.
kubectl delete -f gitops/bootstrap/root-app.yaml --ignore-not-found
kubectl delete -f gitops/projects/platform.yaml --ignore-not-found
terraform -chdir=terraform destroy -var-file=envs/dev/terraform.tfvars
```

The bootstrap S3 bucket has prevent_destroy. Remove the lifecycle block manually if you really want to delete the state bucket, then run terraform destroy in terraform/bootstrap.

## Limitations and next steps

- No multi-account AWS Organizations or Control Tower integration. This is a single-account platform building block.
- No Karpenter, service mesh, Velero backup, or multi-cluster failover. Those are deliberate scope boundaries, not hidden claims.
- No DNS/ACM automation; the demo uses an HTTP ingress. Add external-dns and cert-manager for TLS.
- No image signature verification in-cluster in this project; the DevSecOps project in this portfolio covers that end to end.
- The NLB is internet-facing for demonstration. Use an internal scheme and private API endpoint for regulated workloads.

## Interview walkthrough

**Situation:** the team needed a repeatable EKS platform instead of per-service snowflake clusters.
**Task:** provision the AWS foundation, make workload delivery GitOps-driven, and leave an operator runbook.
**Action:** designed a three-AZ VPC, built reusable Terraform modules, installed Argo CD with an app-of-apps, created IRSA roles for ESO/CA/LBC, hardened the chart, and wired image releases into pull requests.
**Result:** a single terraform apply produces the cluster and one Git commit rolls out the workload; drift is reconciled, credentials are short-lived, and the runbook covers the top failure modes.

Be ready to explain the trade-offs above, not just the tool names.

## License

MIT. See LICENSE.
