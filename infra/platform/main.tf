resource "helm_release" "istio_base" {
  name             = "istio-base"
  repository       = "https://istio-release.storage.googleapis.com/charts"
  chart            = "base"
  version          = "1.24.2"
  namespace        = "istio-system"
  create_namespace = true
  wait             = true
}

resource "helm_release" "istiod" {
  name       = "istiod"
  repository = "https://istio-release.storage.googleapis.com/charts"
  chart      = "istiod"
  version    = "1.24.2"
  namespace  = "istio-system"
  depends_on = [helm_release.istio_base]
  values     = [file("${path.module}/istiod-values.yaml")]
}

resource "helm_release" "istio_gateway" {
  name             = "istio-ingressgateway"
  repository       = "https://istio-release.storage.googleapis.com/charts"
  chart            = "gateway"
  version          = "1.24.2"
  namespace        = "istio-ingress"
  create_namespace = true
  depends_on       = [helm_release.istiod]
  values = [
    file("${path.module}/gateway-values.yaml"),
    file("${path.module}/gateway-values-${var.environment}.yaml"),
  ]
}

resource "helm_release" "monitoring" {
  name             = "kube-prometheus-stack"
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "kube-prometheus-stack"
  version          = "67.8.0"
  namespace        = "monitoring"
  create_namespace = true
  values           = [file(var.monitoring_values_file)]
  depends_on       = [helm_release.istio_base]
}

resource "helm_release" "cnpg" {
  name             = "cloudnative-pg"
  repository       = "https://cloudnative-pg.github.io/charts"
  chart            = "cloudnative-pg"
  version          = "0.25.0"
  namespace        = "cnpg-system"
  create_namespace = true
  values           = [file("${path.module}/cnpg-values.yaml")]
}
