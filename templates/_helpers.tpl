{{- define "haven-container.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{- end -}}

{{/* cert-manager resources are created after cert-manager (and its webhook) is up. */}}
{{- define "haven-container.issuerHook" -}}
helm.sh/hook: post-install,post-upgrade
helm.sh/hook-delete-policy: before-hook-creation
{{- end -}}

{{/* ClusterIP Service in front of Traefik used for localAccess.clusterDomains. */}}
{{- define "haven-container.traefikClusterService" -}}
traefik-cluster
{{- end -}}
