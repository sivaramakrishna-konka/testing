{{/*
Helpers shared by the templates. Called as:
  include "minishop.labels" (dict "name" "cart-service" "root" $)
*/}}

{{/* Labels on every object: who it is, which release, managed by Helm. */}}
{{- define "minishop.labels" -}}
{{ include "minishop.selector" . }}
app.kubernetes.io/part-of: minishop
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version }}
{{- end }}

{{/* The subset used in selectors: must never change after install (selectors are immutable). */}}
{{- define "minishop.selector" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end }}

{{/*
Resolve a component's secrets map (ENV_VAR: password-name) into ENV_VAR: real value,
taken from .Values.passwords. Fails the install with a clear message if one is empty.
Returns YAML; use with fromYaml.
*/}}
{{- define "minishop.secretValues" -}}
{{- $out := dict }}
{{- range $env, $pw := .secrets }}
{{- $_ := set $out $env (required (printf "passwords.%s is empty: pass -f values-secrets.yaml" $pw) (index $.root.Values.passwords $pw)) }}
{{- end }}
{{- toYaml $out }}
{{- end }}

{{/*
checksum/config annotation: a hash of the component's config and secret values. Change a value ->
the hash changes -> the pod template changes -> Kubernetes rolls the pods. Without it, pods keep the
old environment until restarted by hand.
*/}}
{{- define "minishop.checksum" -}}
{{- $sec := include "minishop.secretValues" (dict "secrets" .c.secrets "root" .root) }}
{{- list .c.config $sec | toJson | sha256sum }}
{{- end }}
