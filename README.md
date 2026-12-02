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
| Automated HTTPS certificate provisioning | `cert-manager` (with Gateway API support) + `haven-ca` ClusterIssuer (self-signed root CA); optional Let's Encrypt issuer. `traefik` is the default IngressClass and the GatewayClass |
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
   storage disabled. k3s installs the Gateway API CRDs (standard channel,
   v1.6.3 with the pinned k3s image).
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

For your own apps, any Ingress, or Gateway listener, with host
`<name>.localhost` works the same way.

### The same URLs from inside the cluster

Inside a pod, `*.localhost` normally means the pod itself. For names under
the domains in `localAccess.clusterDomains` (default `potj.localhost`) a
CoreDNS rewrite answers with the `traefik-cluster` Service instead, which
listens on the host ports as well:

| Service port | Traefik entrypoint |
| --- | --- |
| 80, 8080 | `web` |
| 443, 8443 | `websecure` |

So `https://app.potj.localhost:8443` works from pods exactly as from the
host, which matters for URLs that must be identical for the browser and the
backend, such as an OIDC issuer.

```yaml
localAccess:
  clusterDomains:
    - potj.localhost
    - example.localhost
```

The rewrite lives in the k3s `coredns-custom` ConfigMap in `kube-system`,
which this chart owns (`localAccess.coreDNSCustom`); put other CoreDNS
customisations in this chart rather than in a second ConfigMap with that
name.

curl resolves every `*.localhost` name to loopback itself (RFC 6761) and
never asks DNS, so from a pod use
`curl --connect-to ::traefik-cluster.haven.svc.cluster.local:` for these
names. Go, Python and most other runtimes use DNS and need nothing special.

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

HTTPS for a Gateway (Gateway API). Use GatewayClass `traefik` and Traefik's
entrypoint ports for the listeners: **8000** for HTTP and **8443** for
HTTPS (not 80/443). Routes from any namespace may attach, as far as the
Gateway's `allowedRoutes` permits. With the annotation, cert-manager creates
a Certificate for each HTTPS listener, named after its `certificateRefs`
Secret and covering its `hostname`:

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: app
  annotations:
    cert-manager.io/cluster-issuer: haven-ca
spec:
  gatewayClassName: traefik
  listeners:
    - name: http
      protocol: HTTP
      port: 8000
      hostname: app.potj.localhost
    - name: https
      protocol: HTTPS
      port: 8443
      hostname: app.potj.localhost
      tls:
        mode: Terminate
        certificateRefs:
          - name: app-tls
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: app
spec:
  parentRefs:
    - name: app
  hostnames: [app.potj.localhost]
  rules:
    - backendRefs:
        - name: app
          port: 80
```

From the host this is `https://app.potj.localhost:8443` (k3d maps 8443 to
Traefik), from pods the same URL (see above).

Trusting `haven-ca`: the root certificate is in Secret `haven-ca-root`, key
`ca.crt`, in namespace `haven`. It is generated per cluster, so export it
again after recreating the cluster:

```bash
kubectl -n haven get secret haven-ca-root -o jsonpath='{.data.ca\.crt}' | base64 -d > haven-ca.crt
curl --cacert haven-ca.crt https://app.potj.localhost:8443/
```

Pods need a copy in their own namespace (Secrets cannot be mounted across
namespaces); mount it and point `SSL_CERT_FILE` at it.

Shared volume: a PVC with `accessModes: [ReadWriteMany]` (StorageClass `seaweedfs` is the default).

## Apple container cluster

The chart also works on an Apple `container cluster` (macOS 26 only), with
fewer passing checks: one control-plane node, no AppArmor/SELinux in the
Apple kernel, and the checker does not recognise the platform for CNCF.

```bash
container cluster create --name potj --workers 3
kubectl apply --server-side -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/standard-install.yaml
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
- Gateway API CRDs are not part of this chart: k3s installs and upgrades
  them (its `gateway-api-crd` HelmChart in `kube-system`), so their version
  follows the k3s image in [k3d/cluster.yaml](k3d/cluster.yaml). Helm never
  upgrades or deletes CRDs from a chart's `crds/` directory, and other
  components may already own them, so the cluster provides them. Clusters
  without them need the standard-channel CRDs installed before this chart.
- SeaweedFS keeps its data in hostPaths under `/var/lib/seaweedfs` on the nodes it runs on.
