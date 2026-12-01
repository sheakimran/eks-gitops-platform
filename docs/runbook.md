# Operations runbook

All commands assume the kubeconfig context for the target cluster.

## First response checklist

```bash
kubectl config current-context
kubectl get nodes -o wide
kubectl -n argocd get applications
kubectl -n hello-sre get pods -o wide
kubectl -n hello-sre get events --sort-by=.lastTimestamp | tail -20
```

## Argo CD Application is OutOfSync

1. kubectl -n argocd describe application <name> and read the condition/message.
2. Compare the live object: kubectl -n <ns> get <kind> <name> -o yaml.
3. If drift is intentional, commit it to Git; do not patch the live object.
4. If the app is stuck, argocd app sync <name> --prune (or the UI) and inspect the sync result.
5. If a Helm value is missing, run ./scripts/render-gitops.sh, commit, and sync.

## Pods are CrashLoopBackOff

```bash
kubectl -n hello-sre describe pod <pod>
kubectl -n hello-sre logs <pod> --previous
kubectl -n hello-sre get events --sort-by=.lastTimestamp | tail -20
```

Common causes: image pull failure (check GHCR visibility and tag), missing ConfigMap/Secret, or the read-only root filesystem breaking a write path. The demo app writes nothing to disk.

## Nodes are NotReady

```bash
kubectl get nodes
kubectl -n kube-system get pods -o wide
aws eks describe-nodegroup --cluster-name eks-gitops-dev --nodegroup-name general
aws eks describe-addon --cluster-name eks-gitops-dev --addon-name vpc-cni
```

If the VPC CNI add-on is degraded, check its IAM role and the aws-node logs. If the node has no egress, check the NAT gateway and private route table. If the node is out of disk, the managed group will replace it; check for a workload writing to the node filesystem.

## HPA shows unknown

```bash
kubectl top pods -n hello-sre
kubectl -n kube-system logs deploy/metrics-server --tail=50
kubectl get apiservice v1beta1.metrics.k8s.io -o yaml
```

The chart installs metrics-server with --kubelet-insecure-tls. If the APIService is unavailable, restart the metrics-server deployment and recheck after 60 seconds.

## Cluster Autoscaler does not scale

```bash
kubectl -n kube-system logs deploy/cluster-autoscaler --tail=100
aws autoscaling describe-auto-scaling-groups \
  --query "AutoScalingGroups[?contains(Tags[?Key=='k8s.io/cluster-autoscaler/eks-gitops-dev'].Value, 'owned')].AutoScalingGroupName"
```

Check the node group max size, the ASG tags, and the IRSA trust policy. A pending pod with an unsatisfiable node selector will not trigger scale-out.

## NLB is not created / ingress has no address

```bash
kubectl -n kube-system logs deploy/aws-load-balancer-controller --tail=100
kubectl -n ingress-nginx describe svc ingress-nginx-controller
aws elbv2 describe-load-balancers --region us-east-1
```

Check the LBC service account annotation, the IRSA role, and the subnet tags (kubernetes.io/role/elb and kubernetes.io/cluster/eks-gitops-dev). The controller needs the public subnets tagged for internet-facing load balancers.

## ExternalSecret is not syncing

```bash
kubectl -n external-secrets logs deploy/external-secrets --tail=100
kubectl -n hello-sre describe externalsecret hello-sre-demo
aws secretsmanager describe-secret --secret-id hello-sre/demo
```

Verify the ClusterSecretStore region, the secret name/property, and the IRSA trust policy. The service account must be external-secrets/external-secrets.

## Rollback

Preferred: revert the Git commit; Argo CD reconciles back.

Emergency (record the reason in the incident):

```bash
kubectl -n hello-sre rollout undo deploy/hello-sre-hello-sre
kubectl -n hello-sre rollout status deploy/hello-sre-hello-sre
```

Argo CD will detect the drift and may re-apply the Git version. Disable auto-sync only for the duration of the emergency, and restore it afterwards.

## Cluster upgrade

1. Read the EKS upgrade guide for the target minor version.
2. Change cluster_version, run terraform plan, and apply during a change window.
3. Watch node group replacement and kubectl get pods -A for evicted workloads.
4. Upgrade add-ons and Argo CD charts separately.
5. Run ./scripts/smoke-test.sh and check SLO dashboards for 30 minutes.

## Incident note template

```text
Start/end (UTC):
Impact:
Detection:
Customer-visible symptom:
Timeline:
Root cause:
What went well:
What was hard:
Action items (owner, due date):
```
