{{- if .Values.serviceAccount.create }}
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ include "ticket-service.serviceAccountName" . }}
  labels:
    app.kubernetes.io/name: {{ include "ticket-service.name" . }}
    app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}
