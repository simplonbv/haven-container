# haven-container

Helm chart and [k3d](https://k3d.io) cluster definition for a lightweight
local Kubernetes environment that passes the
[Haven Compliancy Checker](https://haven.commonground.nl/techniek/compliancy-checker)
as far as a single machine allows. Works on Linux and macOS.

| Haven check | Provided by |
| --- | --- |
| At least 3 master nodes | k3d: 3 k3s servers with embedded etcd |
| At least 3 worker nodes | k3d: 3 k3s agents |
| Node security (AppArmor/SELinux) | Host kernel: AppArmor on Ubuntu/Debian and in Colima's VM, SELinux on Fedora |
| CNCF Kubernetes Conformance | k3s is a CNCF certified distribution; the checker recognises it |
| Metrics-server is running | `metrics-server` |
| Log aggregation is running | `loki` (single binary, on a `seaweedfs` volume) + `fluent-bit` DaemonSet |
| Automated HTTPS certificate provisioning | `cert-manager` + `haven-ca` ClusterIssuer (self-signed root CA); optional Let's Encrypt issuer. `traefik` is the default IngressClass |
| ReadWriteMany persistent volumes support | `seaweedfs` + `seaweedfs-csi-driver`, StorageClass `seaweedfs` (default) |

The one check that does not pass is **multiple availability zones**: every
node runs on the same machine.

## Requirements

- Docker. On Linux use the native engine. On macOS use
  [Colima](https://github.com/abiosoft/colima) (recommended, its Ubuntu VM has
  AppArmor enabled), Docker Desktop or OrbStack.
- `k3d`, `kubectl`, `helm`, and the `haven` checker.

macOS:

```bash
brew install colima docker k3d helm kubectl
colima start --cpu 4 --memory 8
```

Haven checker (macOS and Linux):

```bash
brew tap commonground/haven https://gitlab.com/commonground/haven/homebrew-haven.git
brew trust commonground/haven
brew install commonground/haven/haven
```

## Create the cluster

```bash
./scripts/cluster-up.sh
```

This:

1. raises the inotify limits of the Docker host kernel if needed (all nodes
   share one kernel; the default is too low for Fluent Bit on 6 nodes). On
   Linux this uses `sudo`; on macOS it runs inside the Colima VM.
2. creates the k3d cluster from [k3d/cluster.yaml](k3d/cluster.yaml): 3
   servers, 3 agents, with k3s' own Traefik, metrics-server and local-path
   storage disabled.
3. installs the chart into the `haven` namespace.

Remove the cluster with `k3d cluster delete haven`.

## Verify

```bash
haven check
```

## Local access via `*.localhost`

k3d maps Traefik to `127.0.0.1:8080` (HTTP) and `127.0.0.1:8443` (HTTPS).
Ports below 1024 would need root on macOS.

| URL | Service |
| --- | --- |
| <http://loki.localhost:8080> | Loki API, e.g. `/ready`, `/loki/api/v1/labels` |
| <http://traefik.localhost:8080/dashboard/> | Traefik dashboard |
| <http://headlamp.localhost:8080> | [Headlamp](https://headlamp.dev) Kubernetes web UI; log in with the token from `kubectl -n haven create token headlamp` |

To expose more internal services, add entries to `localAccess.services` in `values.yaml`:

```yaml
localAccess:
  services:
    - name: loki          # -> http://loki.localhost:8080
      service: loki
      port: 3100
    - name: grafana       # -> http://grafana.localhost:8080
      service: grafana
      namespace: monitoring   # optional, defaults to the release namespace
      port: 80
```

For your own apps, any Ingress with host `<name>.localhost` works the same way.

Log queries use labels like `{kubernetes_namespace_name="default"}`.

## Using it

HTTPS for an Ingress:

```yaml
metadata:
  annotations:
    cert-manager.io/cluster-issuer: haven-ca
spec:
  tls:
    - hosts: [app.example.test]
      secretName: app-tls
```

Shared volume: a PVC with `accessModes: [ReadWriteMany]` (StorageClass `seaweedfs` is the default).

## Apple container cluster

The chart also works on an Apple `container cluster` (macOS 26 only), with
fewer passing checks: one control-plane node, no AppArmor/SELinux in the
Apple kernel, and the checker does not recognise the platform for CNCF.

```bash
container cluster create --name potj --workers 3
./scripts/helm-deps.sh
helm upgrade --install haven . -n haven --create-namespace --wait --timeout 15m \
  -f values-container-cluster.yaml
./scripts/local-ingress.sh start
```

## CI

- **Lint**: `helm lint --strict`, `helm template` and markdownlint-cli2.
- **Haven check**: creates the k3d cluster on `ubuntu-latest`, deploys the
  chart, runs `haven check` and fails when any check does not pass unless it
  is listed in [ci/allowed-failures.txt](ci/allowed-failures.txt) (currently
  only `multiaz`). Checks added by new Haven releases must pass too, so they
  fail CI immediately. Runs on pull requests, pushes to `main`, and weekly.

## Notes

- Install into the `haven` namespace, or set `seaweedfs-csi-driver.seaweedfsFiler`
  to `seaweedfs-filer.<namespace>.svc:8888`. `--wait` matters: the ClusterIssuers
  are post-install hooks and need the cert-manager webhook to be ready.
- Loki stores logs on a 10Gi `seaweedfs` PersistentVolume (7-day retention); see `loki.singleBinary.persistence`. Changing persistence settings on an existing install requires `kubectl -n haven delete sts loki` before `helm upgrade`, because StatefulSet volume templates are immutable.
- SeaweedFS keeps its data in hostPaths under `/var/lib/seaweedfs` on the nodes it runs on.
