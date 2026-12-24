# kops cluster plan (locked 2026-11-26, not implemented yet)

**Decision:** kops only. Terraform manages the network; the kops cluster spec lives as YAML in git and is applied with the kops CLI (`kops.sh`, later GitLab CI). There's no Terraform wrapper module and no community kops provider. The reason: in production you need to see exactly what `kops update cluster` will change before you approve it.

```
Terraform (tfr)               → network: VPC, AZs, NAT, subnet tags, flow logs
kops spec YAML in git         → cluster + instance groups (declarative, reviewed in MRs)
kops.sh → later GitLab CI     → update (preview) → update --yes → rolling-update → validate
```

## Who owns what

| Owner | Resources |
|---|---|
| Terraform | VPC, subnets, IGW, NAT, route tables, flow logs, endpoints, subnet tags; external services (RDS, ECR, S3, Route53 zones, CI IAM) |
| kops | Launch templates, ASGs, API NLB, node/control-plane IAM + SGs, etcd volumes, add-ons |
| Kubernetes | App load balancers (Service/Ingress) |

Every resource has exactly one owner. Use `data` sources to read kops resources from Terraform; never manage them in Terraform.

## Subnet mapping

- **web** subnets → kops `Utility` (API load balancer, public LBs)
- **app** subnets → kops `Private` (control plane + nodes)
- **db** subnets → not used by kops

## Production settings

| Area | Setting |
|---|---|
| AZs | 3 (ap-south-1a/b/c), so etcd keeps a majority if one AZ fails |
| NAT | `per_az` |
| Topology | private; no public IPs on nodes |
| Control plane | 3 × t3.large / m6i.large, one per AZ |
| Nodes | One instance group per role: `nodes-general` (min 3, one per AZ), later `nodes-spot` |
| DNS | Route53 subdomain `k8s.konka.tech` → `prod.k8s.konka.tech` |
| CNI | Cilium (alternative: Calico). **Not decided yet** |
| API access | `kubernetesApiAccess` limited to my IP + CI runner IP |
| SSH | None; use SSM Session Manager |
| etcd | Encrypted volumes, S3 backups (etcd-manager), restore tested in dev |
| Secrets | `encryptionConfig: true` |
| Pod IAM | IRSA (`serviceAccountIssuerDiscovery` + OIDC bucket) |
| Nodes | IMDSv2 required, encrypted root volumes |
| Add-ons | Cluster Autoscaler, Node Termination Handler, metrics-server, cert-manager, AWS Load Balancer Controller |
| Audit | API server audit logging on |
| State store | Separate versioned + encrypted S3 bucket (not the TF state bucket) |

## Dev vs prod (same code, different values)

| | dev | prod |
|---|---|---|
| AZs | 2 | 3 |
| NAT | `single` (only while a cluster runs) | `per_az` |
| Control plane | 1 × t3.medium | 3 × t3.large |
| Nodes | 2 × t3.medium | 3+ × m6i.large |
| DNS | gossip `dev.k8s.local` | Route53 `prod.k8s.konka.tech` |
| API access | my IP | my IP + CI runner |
| Rough cost | ~$6/day while running (estimate) | |

## Build order

1. **Terraform changes**
   - Module: replace the EKS cluster tag with `k8s_cluster_name` + `k8s_cluster_tag_value` (`shared` for kops).
   - Turn on the ELB role tags (`elb` on web, `internal-elb` on app).
   - Provider: `ignore_tags { key_prefixes = ["kubernetes.io/cluster/"] }` so Terraform and kops don't keep undoing each other's tags.
   - Prod: add ap-south-1c (3rd AZ + CIDRs).
   - Dev: `nat_gateway_mode = "single"` while a cluster runs.
2. **Bootstrap (AWS CLI, show the commands first)**: kops state bucket `kops-state-650694420361-ap-south-1`, an OIDC bucket for IRSA; for prod, the Route53 hosted zone `k8s.konka.tech` + NS delegation from konka.tech.
3. **`kops/cluster/`**: `cluster.tmpl.yaml`, `values/dev.yaml`, `values/prod.yaml`, and `kops.sh` (reads `terraform output -json` → `kops toolbox template` → create / preview / apply / rolling-update / validate / kubeconfig / delete). Alias `kr` with Tab completion, like `tfr`.
4. **Dev first**: create, validate, a LoadBalancer Service test, a Kubernetes upgrade test, and an etcd restore test.
5. **Prod** from the same code with the prod values.

## Day-2 operations

| Task | Flow |
|---|---|
| Change spec | Edit YAML → MR → `kops replace -f` → `kops update cluster` (preview) → approve → `--yes` → `rolling-update --yes` → `validate` |
| Upgrade K8s | dev first (`kops upgrade cluster` → update → rolling-update → validate), prod a week later |
| Rotate certs | kops keypair rotation, dev first |
| DR | `etcd-manager-ctl` restore from the S3 backup (practise in dev) |
| Teardown | `kops delete cluster --yes` **first**, then `tfr kops <env> destroy` |

## Open decisions (answer before implementing)

1. CNI: Cilium (recommended) or Calico?
2. Where is `konka.tech` DNS hosted (Route53 or the registrar)? This decides how `k8s.konka.tech` is delegated.
3. When to start dev (NAT → `single`, ~$6/day while the cluster runs).
