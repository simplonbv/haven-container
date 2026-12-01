#!/bin/sh
# Forward localhost:8080/8443 on the Mac to Traefik's NodePorts (30080/30443)
# in an Apple container cluster, so http://<name>.localhost:8080 works.
#
# Usage: scripts/local-ingress.sh [start|stop|status]
#   env: HTTP_PORT (8080), HTTPS_PORT (8443), NAME (<context>-ingress)
#
# Ports below 1024 need root with Apple container, hence 8080/8443.
set -eu

CONTEXT=$(kubectl config current-context)
NAME=${NAME:-${CONTEXT}-ingress}
HTTP_PORT=${HTTP_PORT:-8080}
HTTPS_PORT=${HTTPS_PORT:-8443}
IMAGE=docker.io/alpine/socat:1.8.0.3

stop() {
  container stop "$NAME" >/dev/null 2>&1 || true
  container rm "$NAME" >/dev/null 2>&1 || true
}

case "${1:-start}" in
  start)
    NODE_IP=$(kubectl get nodes -l node-role.kubernetes.io/control-plane \
      -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
    [ -n "$NODE_IP" ] || { echo "could not determine control-plane node IP" >&2; exit 1; }
    stop
    container run -d --name "$NAME" \
      -p "127.0.0.1:${HTTP_PORT}:80" -p "127.0.0.1:${HTTPS_PORT}:443" \
      --entrypoint sh "$IMAGE" -c \
      "socat TCP-LISTEN:80,fork,reuseaddr TCP:${NODE_IP}:30080 & exec socat TCP-LISTEN:443,fork,reuseaddr TCP:${NODE_IP}:30443" \
      >/dev/null
    echo "Forwarding http://*.localhost:${HTTP_PORT} and https://*.localhost:${HTTPS_PORT} -> ${NODE_IP} (Traefik)"
    ;;
  stop)
    stop
    ;;
  status)
    container ls -a | awk -v n="$NAME" 'NR==1 || $1==n'
    ;;
  *)
    echo "usage: $0 [start|stop|status]" >&2; exit 2
    ;;
esac
