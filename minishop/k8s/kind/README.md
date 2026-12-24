# kind cluster for MiniShop

kind = **K**ubernetes **in** **D**ocker: every Kubernetes node is a Docker container.
It runs on the dev server (`docker.konka.tech`), next to the docker compose MiniShop.
No AWS cost beyond the dev server itself; create and delete take about a minute.

```
dev server (EC2, Docker)
├── docker compose MiniShop          host port 80   (unchanged)
└── kind cluster "minishop"
    ├── minishop-control-plane       API server 127.0.0.1:6443, etcd, scheduler
    │                                host 8080 -> 80, 8443 -> 443 (for an ingress later),
    │                                3000 -> Grafana, 5601 -> Kibana, 16686 -> Jaeger (NodePorts 30300/30561/31686)
    ├── minishop-worker              app pods
    └── minishop-worker2             app pods
```

## Use it

```bash
dev                         # ssh to the dev server
cd ~/minishop/k8s/kind
./kind.sh install           # once: kind v0.33.0 + kubectl v1.37.4 into /usr/local/bin (checksums verified)
./kind.sh create            # ~1 min: creates the cluster, waits for 3 Ready nodes, shows status
./kind.sh status            # nodes, system pods, node containers, their CPU/memory
./kind.sh delete            # type "minishop" to confirm
```

`./kind.sh` alone shows a menu. After `create`, `kubectl` on the server points at the cluster
(context `kind-minishop`): `kubectl get nodes`.

## Files

| File | What |
|---|---|
| `cluster.yaml` | the cluster: name, 1 control-plane + 2 workers, port mappings, API on localhost |
| `kind.sh` | install / create / status / delete; load / deploy / apps / undeploy |
| `../manifests/` | plain Kubernetes YAML for MiniShop (namespace, config, data stores, services) |

Port mappings and node count are fixed when the cluster is created: edit `cluster.yaml`, then
delete and create again.

## Good to know

- **Each node is a container**: `docker ps` shows `minishop-control-plane`, `minishop-worker`,
  `minishop-worker2`. `docker exec -it minishop-worker bash` gets you "onto" a node
  (`crictl ps` inside lists the pods' containers).
- **API on localhost only** (`127.0.0.1:6443`): kubectl works on the server, nothing is exposed to the
  internet even though the security group allows all traffic. From the laptop, use a tunnel:
  `ssh -L 6443:127.0.0.1:6443 ec2-user@docker.konka.tech` and copy the kubeconfig
  (`kind get kubeconfig --name minishop`).
- **Images**: pods can't see images built by docker compose. Load them into the nodes first:
  `kind load docker-image minishop-gateway:latest --name minishop`.
- **Resources**: an empty cluster uses ~750 MB RAM. The server has 16 GB; compose MiniShop uses ~3 GB.
- **Deleting the dev server** (`ec2-lab.sh delete`) deletes the cluster too. kind and kubectl are
  installed again with `./kind.sh install` on a new server.

## Deploy MiniShop into the cluster

```bash
./kind.sh load              # docker compose build + kind load docker-image (7 images) into every node
./kind.sh deploy            # kubectl apply -f ../manifests -R (namespace first), waits until ready
./kind.sh kdeploy           # the same, built with kustomize from ../kustomize/overlays/kind
./kind.sh hdeploy           # the same, installed as Helm release "minishop" from ../helm
./kind.sh apps              # pods, services, volumes in namespace minishop
./kind.sh undeploy          # deletes namespace minishop (pods AND database volumes); type "minishop"
```

Then open `http://docker.konka.tech:8080` (compose MiniShop stays on port 80).

```
k8s/manifests/                one folder per component, plain YAML
├── frontend/      namespace  deployment  service
├── gateway/       namespace  config  secrets  deployment  service
├── user/          namespace  config  secrets  deployment  service
├── product/       namespace  config           deployment  service
├── cart/          namespace  config           deployment  service
├── order/         namespace  config  secrets  deployment  service
├── payment/       namespace                   deployment  service
├── notification/  namespace  config  secrets  deployment            (reads a queue: no Service)
├── mongo/         namespace                   statefulset service
├── mysql/         namespace  config  secrets  statefulset service
├── postgres/      namespace  config  secrets  statefulset service
├── redis/         namespace                   statefulset service
└── rabbitmq/      namespace  config  secrets  statefulset service
```

- `config.yaml` = ConfigMap `<folder>-config`, `secrets.yaml` = Secret `<folder>-secrets`; the
  workload loads both as environment variables (`envFrom`). A folder without one doesn't need it.
- `secrets.yaml` holds the **real passwords** (copied from `../../.env`, mode 600): never commit them.
  A shared password is in two folders (e.g. `mysql/` and `user/`); each file's comment says which.
  After changing one: `kubectl apply -f ../manifests/user/secrets.yaml`, then
  `kubectl -n minishop rollout restart deployment user-service` (env is read only at pod start).
- Each `namespace.yaml` is the same namespace `minishop`, so any folder can be applied alone.
  **Careful:** `kubectl delete -f ../manifests/cart/` deletes that namespace too, i.e. all of MiniShop.
  One service only: `kubectl delete -f ../manifests/cart/deployment.yaml -f ../manifests/cart/service.yaml`.

By hand (what `deploy` does, in one go):

```bash
kubectl apply -f ../manifests/frontend/namespace.yaml    # namespace first
kubectl apply -f ../manifests -R                         # -R = every sub-folder
kubectl apply -f ../manifests/cart/                      # or one service
```

### Step by step, bottom-up

The same deploy one layer at a time, so you can watch each layer come up. Run on the dev server
after `./kind.sh load`.

```bash
kubectl config use-context kind-minishop
cd ~/minishop/k8s/manifests
```

**1. Namespace.** Everything lives in it; all 13 `namespace.yaml` files are identical, one is enough.

```bash
kubectl apply -f frontend/namespace.yaml
```

**2. Data stores.** Each folder: config, secrets, service, StatefulSet. Wait for each to be ready.

```bash
for s in mysql postgres mongo redis rabbitmq; do
  kubectl apply -f $s/
  kubectl -n minishop rollout status statefulset/$s --timeout=300s
done
```

**3. Backend services.** Each needs its data store from step 2.

| Service | Needs |
|---|---|
| user | mysql |
| product | mongo |
| cart | redis |
| order | postgres + rabbitmq |
| payment | nothing |
| notification | rabbitmq (a worker: no Service) |

```bash
for s in user product cart order payment notification; do kubectl apply -f $s/; done
kubectl -n minishop get pods -w     # Java ones (user, order) take 1-2 min; Ctrl+C when all are 1/1 Running
```

**4. Gateway.** Routes to all the backends.

```bash
kubectl apply -f gateway/
kubectl -n minishop rollout status deployment/gateway --timeout=300s
```

**5. Frontend.** Calls the gateway; pinned to the control-plane node, hostPort 80 = server port 8080.

```bash
kubectl apply -f frontend/
kubectl -n minishop rollout status deployment/frontend
```

**6. Check.**

```bash
kubectl -n minishop get pods,svc,pvc -o wide
curl -s localhost:8080 | head -5    # or open http://docker.konka.tech:8080
k9s -n minishop                     # same, as a terminal UI
```

**Why this order?** Only step 1 is a hard rule: a ConfigMap can't be created in a namespace that
doesn't exist yet. Everything else Kubernetes retries: a backend started before its database
crashes and restarts (`CrashLoopBackOff`) until the database is up, so applying all at once
still works in the end. Bottom-up just makes each layer easier to watch and debug.

## Kustomize version (`../kustomize/`)

The same MiniShop, organised the kustomize way. Use **one of** `deploy` (plain YAML), `kdeploy` (kustomize) or `hdeploy` (Helm): all create the
same Deployments, Services and StatefulSets. `./kind.sh undeploy` before switching.

```
k8s/kustomize/
├── base/                      platform-neutral: every component
│   ├── kustomization.yaml     namespace: minishop for all, label part-of=minishop, lists the folders
│   ├── namespace.yaml         the namespace, once
│   ├── cart/                  kustomization.yaml  deployment.yaml  service.yaml  config.env
│   ├── user/                  ... + secrets.env
│   └── ...                    (same 13 folders as ../manifests)
└── overlays/
    └── kind/                  base + kind-only changes
        ├── kustomization.yaml
        └── frontend-hostport.yaml   patch: hostPort 80 on the control-plane node
```

What changes compared with `../manifests`:

| plain YAML (`manifests/`) | kustomize (`kustomize/`) |
|---|---|
| `namespace: minishop` in every file, `namespace.yaml` in every folder | set once in `base/kustomization.yaml` |
| `config.yaml` (ConfigMap) | `config.env` + `configMapGenerator` -> `cart-config-<hash>` |
| `secrets.yaml` (Secret) | `secrets.env` + `secretGenerator` -> `user-secrets-<hash>` (mode 600, never commit) |
| kind settings written into `frontend/deployment.yaml` | base stays generic; `overlays/kind` patches them in |
| config change: apply + `rollout restart` by hand | new hash = new name = the pods using it restart by themselves |

```bash
cd ~/minishop/k8s/kustomize
kubectl kustomize overlays/kind | less        # see the final YAML, nothing applied
kubectl kustomize base/cart                   # one component
kubectl diff -k overlays/kind                 # what would change in the cluster
kubectl apply -k overlays/kind                # = ./kind.sh kdeploy
```

The two trees are separate copies: a change to a Deployment must be made in both
(`manifests/cart/deployment.yaml` and `kustomize/base/cart/deployment.yaml`). Kustomize refuses to
read files outside its own folder, so `kustomize/` can't simply point at `manifests/`.
Old hashed ConfigMaps/Secrets stay in the cluster after a change (harmless; `undeploy` removes all).

## Helm version (`../helm/`)

```
k8s/helm/
├── minishop/                  the chart
│   ├── Chart.yaml             name, chart version
│   ├── values.yaml            every component described as data (ports, config, which passwords, ...)
│   └── templates/
│       ├── _helpers.tpl       labels, password lookup, config checksum
│       ├── config.yaml        one ConfigMap per component with "config:"
│       ├── secrets.yaml       one Secret per component with "secrets:"
│       ├── deployments.yaml   one Deployment (+ Service) per entry under "services:"
│       ├── statefulsets.yaml  one StatefulSet + headless Service + volume per "datastores:" entry
│       └── NOTES.txt          printed after install
├── values-kind.yaml           kind-only: frontend hostPort 80 on the control-plane node
└── values-secrets.yaml        the 5 passwords, each ONCE (mode 600, never commit)
```

Rendered output is identical to `../manifests` (all 41 objects compared), but:

- The YAML is written once per kind of object, not 13 times: a probe or label change is one edit.
- Each password is in one place (`values-secrets.yaml`); values.yaml only says which service uses which.
- Changing a config or password value restarts exactly the pods that use it (`checksum/config` annotation).
- Overrides without editing files: `--set image.tag=1.0` (every image), `--set services.payment.enabled=false`.
- Helm keeps history: `helm history`, and `helm rollback minishop 1` goes back to an earlier release.

```bash
cd ~/minishop/k8s/helm
helm template minishop ./minishop -f values-kind.yaml -f values-secrets.yaml | less   # render, nothing applied
helm lint ./minishop -f values-kind.yaml -f values-secrets.yaml
helm upgrade --install minishop ./minishop -n minishop --create-namespace \
  -f values-kind.yaml -f values-secrets.yaml                                         # = ./kind.sh hdeploy
helm -n minishop list                  # releases
helm -n minishop history minishop      # revisions
helm -n minishop rollback minishop 1   # back to revision 1
helm -n minishop uninstall minishop    # removes the release (database volumes stay: PVCs are not Helm's)
```

Forgetting `-f values-secrets.yaml` fails before anything is applied:
`passwords.mysql is empty: pass -f values-secrets.yaml`.
