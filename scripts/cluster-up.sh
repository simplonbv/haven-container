#!/bin/sh
# Create a local k3d cluster and install the haven-container chart.
#
# Usage: scripts/cluster-up.sh
#
# Requirements: docker (Linux, or Colima/Docker Desktop/OrbStack on macOS),
# k3d, kubectl and helm. On macOS: brew install colima docker k3d helm kubectl
set -eu

cd "$(dirname "$0")/.."

# All k3d nodes share one kernel; the default of 128 inotify instances is
# too low for 6 nodes (Fluent Bit fails with "Too many open files").
# Only ever raise the limits.
raise_sysctl() {
  key=$1 want=$2
  case "$(uname -s)" in
    Darwin)
      if command -v colima >/dev/null 2>&1 && colima status >/dev/null 2>&1; then
        have=$(colima ssh -- sysctl -n "$key")
        [ "$have" -ge "$want" ] || colima ssh -- sudo sysctl -qw "$key=$want"
      else
        echo "warning: not using Colima; make sure $key >= $want in the Docker VM" >&2
      fi
      ;;
    Linux)
      have=$(sysctl -n "$key")
      [ "$have" -ge "$want" ] || sudo sysctl -qw "$key=$want"
      ;;
  esac
}
raise_sysctl fs.inotify.max_user_instances 1024
raise_sysctl fs.inotify.max_user_watches 524288

CLUSTER=$(awk '/^metadata:/{m=1} m && /name:/{print $2; exit}' k3d/cluster.yaml)
if k3d cluster get "$CLUSTER" >/dev/null 2>&1; then
  echo "k3d cluster '$CLUSTER' already exists"
else
  k3d cluster create --config k3d/cluster.yaml
fi
kubectl config use-context "k3d-$CLUSTER"
kubectl wait --for=condition=Ready nodes --all --timeout=5m

# k3s installs the Gateway API CRDs (its gateway-api-crd component) shortly
# after start; the chart's GatewayClass and cert-manager need them.
echo "Waiting for the Gateway API CRDs"
for crd in gatewayclasses gateways httproutes referencegrants; do
  i=0
  until kubectl get crd "$crd.gateway.networking.k8s.io" >/dev/null 2>&1; do
    i=$((i + 1))
    [ "$i" -le 150 ] || { echo "Gateway API CRDs did not appear" >&2; exit 1; }
    sleep 2
  done
  kubectl wait --for=condition=Established "crd/$crd.gateway.networking.k8s.io" --timeout=2m
done

./scripts/helm-deps.sh
helm upgrade --install haven . \
  --namespace haven --create-namespace \
  --wait --timeout 20m

echo
echo "Ready. Try: curl http://loki.localhost:8080/ready"
echo "Traefik dashboard: http://traefik.localhost:8080/dashboard/"
