apiVersion: networking.istio.io/v1
kind: Gateway
metadata:
  name: ticket-service-gateway
spec:
  selector:
    istio: ingressgateway
  servers:
    - port:
        number: 443
        name: https
        protocol: HTTPS
      tls:
        mode: SIMPLE
        credentialName: {{ .Values.gateway.credentialName | quote }}
      hosts:
        - {{ .Values.gateway.host | quote }}
---
apiVersion: networking.istio.io/v1
kind: VirtualService
metadata:
  name: ticket-service
spec:
  hosts:
    - {{ .Values.gateway.host | quote }}
  gateways:
    - ticket-service-gateway
  http:
    {{- range .Values.routes }}
    - name: {{ .name }}
      match:
        - method:
            exact: {{ .method }}
          uri:
            {{- toYaml .uri | nindent 12 }}
      timeout: {{ .timeout }}
      retries:
        attempts: 0
      route:
        - destination:
            host: {{ include "ticket-service.fullname" $ }}
            port:
              number: {{ $.Values.service.port }}
    {{- end }}
---
apiVersion: networking.istio.io/v1
kind: DestinationRule
metadata:
  name: ticket-service
spec:
  host: {{ include "ticket-service.fullname" . }}
  trafficPolicy:
    loadBalancer:
      simple: LEAST_REQUEST
    connectionPool:
      tcp:
        maxConnections: 100
    outlierDetection:
      consecutive5xxErrors: 5
      interval: 10s
      baseEjectionTime: 30s
      maxEjectionPercent: 50
---
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata:
  name: default
spec:
  mtls:
    mode: STRICT
---
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata:
  name: ticket-service-metrics
spec:
  selector:
    matchLabels:
      app.kubernetes.io/name: {{ include "ticket-service.name" . }}
      app.kubernetes.io/instance: {{ .Release.Name }}
  portLevelMtls:
    {{ .Values.metrics.port | quote }}:
      mode: DISABLE
