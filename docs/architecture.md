# Architecture and decisions

## Goals

1. One command provisions a working EKS platform in a fresh AWS account.
2. Workload delivery is GitOps-only; CI never needs cluster credentials.
3. AWS access uses short-lived identity, not static keys.
4. A new engineer can diagnose the top failure modes from the runbook.

## Non-goals

Multi-account governance, multi-region active-active, service mesh, and a full internal developer portal are out of scope. The companion projects in this portfolio cover observability, supply-chain security and chaos engineering.

## Network

```text
VPC 10.40.0.0/16
├── public-a/b/c   10.40.0.0/24, 10.40.1.0/24, 10.40.2.0/24
├── private-a/b/c  10.40.10.0/24, 10.40.11.0/24, 10.40.12.0/24
├── NAT gateway(s) in public subnets
├── S3 + DynamoDB gateway endpoints (free)
└── optional interface endpoints: ECR, STS, Logs, Secrets Manager, SSM, KMS
```

Nodes have no public IPs. The EKS API is public but restricted by endpoint_public_access_cidrs; the private endpoint is also enabled for in-VPC automation. The AWS Load Balancer Controller creates an internet-facing NLB for ingress.

## Identity

| Workload | IAM mechanism | Permission scope |
|---|---|---|
| External Secrets Operator | IRSA | Read Secrets Manager/SSM and decrypt with KMS |
| Cluster Autoscaler | IRSA | Describe and resize the managed node group's ASG |
| AWS Load Balancer Controller | IRSA | Official upstream LBC policy, vendored at terraform/modules/eks/iam/lbc-policy.json |
| EBS CSI driver | IRSA | AWS managed AmazonEBSCSIDriverPolicy |
| Nodes | Instance role | Worker, CNI, ECR read, SSM core |

Trust policies are scoped to a namespace and service-account name. The OIDC provider thumbprint is discovered with the tls provider, not hard-coded.

## GitOps layering

```text
platform-root (Application, gitops/apps)
├── platform-addons (ApplicationSet)
│   ├── ingress-nginx
│   ├── aws-load-balancer-controller
│   ├── external-secrets
│   ├── cluster-autoscaler
│   ├── metrics-server
│   └── kube-prometheus-stack
├── platform-manifests (StorageClass, ClusterSecretStore)
└── hello-sre (Application)
```

Argo CD itself is installed by Helm during bootstrap, not self-managed. Self-managing Argo CD is a valid next step, but it makes the first bootstrap circular and harder to recover.

## Why generated IRSA values are committed

Terraform creates the IAM role ARNs. Argo CD reads them from Git. A small renderer maps terraform output -json into Helm values. In a public portfolio repository, commit only placeholder values or keep the generated files out of Git and render them in the bootstrap job. In a private production repository, committing the rendered ARNs is acceptable because ARNs are not secrets.

## Threat model

| Threat | Control |
|---|---|
| Leaked AWS keys | No static keys; IRSA and GitHub OIDC only |
| Compromised pod reads cloud secrets | ESO namespace only; app gets a Kubernetes Secret, not AWS credentials |
| Container breakout | Non-root, read-only rootfs, no capabilities, seccomp RuntimeDefault |
| Lateral movement | NetworkPolicy ingress/egress restrictions; private nodes |
| Supply-chain tampering | Pinned base image, SBOM/provenance in release workflow, digest-friendly values |
| State tampering | Encrypted S3 state, versioning, DynamoDB lock, bucket policy denying HTTP |
| Public API brute force | CIDR allow-list; add SSO/MFA and private endpoint for production |

### Known gaps

- The demo Grafana secret is created imperatively by the bootstrap script. A production version should source it from External Secrets.
- The NLB is public; production workloads should use an internal NLB and private API endpoint.
- No WAF, rate limiting, or DDoS Shield Advanced. Add AWS WAF at the NLB/ingress if exposed to the internet.
- No automated backup of cluster resources. Add Velero and test restores.

## Failure-domain reasoning

Three AZs, topology spread, a PDB, and maxUnavailable: 0 keep a single-AZ event from taking the service down. The managed node group's ASG spans private subnets in all three AZs. A zonal NAT failure affects egress in one AZ; production uses one NAT per AZ to avoid a shared egress failure.

## Upgrade path

1. Change cluster_version in tfvars, apply, and let the managed node group roll.
2. Upgrade add-ons explicitly when the EKS default lags.
3. Upgrade Argo CD and charts through pull requests; watch Applications health.
4. Keep the previous two Helm revisions and use argocd app rollback for fast recovery.
