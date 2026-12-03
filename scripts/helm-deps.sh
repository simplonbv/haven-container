#!/bin/sh
# Add the Helm repositories used by Chart.yaml and download the locked
# dependency versions into charts/.
set -eu

cd "$(dirname "$0")/.."

helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/ --force-update
helm repo add jetstack https://charts.jetstack.io --force-update
helm repo add grafana https://grafana.github.io/helm-charts --force-update
helm repo add fluent https://fluent.github.io/helm-charts --force-update
helm repo add seaweedfs https://seaweedfs.github.io/seaweedfs/helm --force-update
helm repo add seaweedfs-csi-driver https://seaweedfs.github.io/seaweedfs-csi-driver/helm --force-update
helm repo add traefik https://traefik.github.io/charts --force-update
helm repo add headlamp https://kubernetes-sigs.github.io/headlamp/ --force-update

helm dependency build .
