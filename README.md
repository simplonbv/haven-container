# haven-container

Helm chart that adds the platform services an Apple `container cluster`
(kind-based) Kubernetes cluster needs to pass the
[Haven Compliancy Checker](https://haven.commonground.nl/techniek/compliancy-checker).

| Haven check | Provided by |
| --- | --- |
| Metrics-server is running | `metrics-server` (with `--kubelet-insecure-tls`, kubelets use self-signed certs) |
| Log aggregation is running | `loki` (single binary, filesystem) + `fluent-bit` DaemonSet shipping all container logs to Loki |
| Automated HTTPS certificate provisioning | `cert-manager` + `haven-ca` ClusterIssuer (self-signed root CA); optional Let's Encrypt issuer. `traefik` is the default IngressClass |
| ReadWriteMany persistent volumes support | `seaweedfs` + `seaweedfs-csi-driver`, StorageClass `seaweedfs` (default). Uses FUSE, because the container cluster kernel has no NFS client |

## Cluster requirements (not fixable by a chart)

Some checks depend on the cluster itself:

- **≥ 3 worker nodes**: create the cluster with `--workers 3`.
- **≥ 3 master nodes**: `container cluster` creates a single control-plane node; there is no option for an HA control plane.
- **Multiple availability zones**: all nodes run on one Mac, so there is only one real zone.
- **Node security (SELinux/AppArmor/LKRG…)**: the Apple container kernel boots with `lsm=lockdown,capability,landlock,yama`. AppArmor is not compiled in, and SELinux is compiled in but not activated. This needs a custom kernel (`container system kernel set`).

With this chart and 3 workers, every other check passes. The checks above stay `NO`.

## Install

```bash
container cluster create --name potj --workers 3
helm dependency build ./haven-container
helm upgrade --install haven ./haven-container -n haven --create-namespace --wait --timeout 15m
```

Install into the `haven` namespace, or set `seaweedfs-csi-driver.seaweedfsFiler`
to `seaweedfs-filer.<namespace>.svc:8888`. `--wait` matters: the ClusterIssuers
are post-install hooks and need the cert-manager webhook to be ready.

## Verify

```bash
haven check
```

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

## Local access via `*.localhost`

Traefik is exposed on fixed NodePorts 30080 (HTTP) and 30443 (HTTPS). To reach
it from the Mac at `localhost`, start a small forwarder container:

```bash
./haven-container/scripts/local-ingress.sh start   # also: stop, status
```

It forwards `127.0.0.1:8080` and `127.0.0.1:8443` to the control-plane node.
Ports 80/443 aren't used because Apple `container` needs root for ports below 1024.
Re-run `start` after recreating the cluster, because the node IP changes.

| URL | Service |
| --- | --- |
| <http://loki.localhost:8080> | Loki API, e.g. `/ready`, `/loki/api/v1/labels` |
| <http://traefik.localhost:8080/dashboard/> | Traefik dashboard |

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

## Notes

- Loki stores logs on a 10Gi `seaweedfs` PersistentVolume (7-day retention); see `loki.singleBinary.persistence`. Changing persistence settings on an existing install requires `kubectl -n haven delete sts loki` before `helm upgrade`, because StatefulSet volume templates are immutable.
- SeaweedFS keeps its data in hostPaths under `/var/lib/seaweedfs` on the nodes it runs on.
