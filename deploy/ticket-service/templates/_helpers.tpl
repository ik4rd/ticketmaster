{{- define "ticket-service.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "ticket-service.fullname" -}}
{{- printf "%s-%s" .Release.Name (include "ticket-service.name" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "ticket-service.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}{{ default (include "ticket-service.fullname" .) .Values.serviceAccount.name }}{{ else }}{{ default "default" .Values.serviceAccount.name }}{{ end }}
{{- end }}
