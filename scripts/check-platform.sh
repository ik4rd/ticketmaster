#!/usr/bin/env bash
set -eu -o pipefail
chart=deploy/ticket-service
platform=infra/platform
kube=1.30.0
crds=https://raw.githubusercontent.com/datreeio/CRDs-catalog/main
istio_version=1.24.2
prom_repo=https://prometheus-community.github.io/helm-charts
prom_version=67.8.0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HELM_REPOSITORY_CONFIG="$tmp/helm-repositories.yaml"
export HELM_REPOSITORY_CACHE="$tmp/helm-repository"

schemas() {
  kubeconform -strict -summary -kubernetes-version "$kube" -schema-location default \
    -schema-location "$tmp/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
    -schema-location "$crds/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" "$@"
}

validate() {
  local root=infra/$1 dest=$tmp/$1
  mkdir "$dest"
  cp -R "$root"/*.tf "$root"/envs "$dest/"
  if [[ -f $root/.terraform.lock.hcl ]]
  then
    cp "$root/.terraform.lock.hcl" "$dest/"
  fi
  if [[ $root == "$platform" ]]
  then
    cp "$root"/*.yaml "$dest/"
  fi
  tofu -chdir="$dest" init -backend=false -input=false
  tofu -chdir="$dest" validate
}

render() {
  local component=$1 env=$2 release=$3 namespace=$4 path=$5
  local output="$tmp/$component-$env.yaml"
  shift 5
  printf 'Checking %s (%s)\n' "$release" "$env"
  helm lint "$path" --kube-version "$kube" "$@"
  helm template "$release" "$path" --namespace "$namespace" --kube-version "$kube" --include-crds "$@" > "$output"
  schemas "$output"
  ruby scripts/check-render.rb "$component" "$env" < "$output"
}

platform_render() {
  local os=linux arch=amd64 env asset charts
  if [[ $(uname -s) == Darwin ]]
  then
    os=osx
  fi
  if [[ $(uname -m) == arm64 || $(uname -m) == aarch64 ]]
  then
    arch=arm64
  fi
  asset="istio-$istio_version-$os-$arch.tar.gz"
  charts="$tmp/istio-$istio_version/manifests/charts"
  curl -fsSL "https://github.com/istio/istio/releases/download/$istio_version/$asset" | tar -xz -C "$tmp" "istio-$istio_version/manifests/charts"
  helm pull kube-prometheus-stack --repo "$prom_repo" --version "$prom_version" --destination "$tmp"
  mkdir "$tmp/apiextensions.k8s.io"
  curl -fsSL "https://raw.githubusercontent.com/kubernetes/kubernetes/v$kube/api/openapi-spec/v3/apis__apiextensions.k8s.io__v1_openapi.json" |
    ruby -rjson -e '
      schemas = JSON.parse(STDIN.read).fetch("components").fetch("schemas")
      schemas.each_value { |s| s["additionalProperties"] = false if s.key?("properties") && !s.key?("additionalProperties") }
      root = schemas.fetch("io.k8s.apiextensions-apiserver.pkg.apis.apiextensions.v1.CustomResourceDefinition")
      puts JSON.generate(root.merge("components" => {"schemas" => schemas}))
    ' > "$tmp/apiextensions.k8s.io/customresourcedefinition_v1.json"
  render base shared istio-base istio-system "$charts/base"
  render istiod shared istiod istio-system "$charts/istio-control/istio-discovery" -f "$platform/istiod-values.yaml"
  set -- -f "$platform/gateway-values.yaml"
  if [[ $(helm version --template '{{.Version}}') == v4.* ]]
  then
    set -- "$@" --skip-schema-validation
  fi
  for env in dev prod
  do
    render gateway "$env" istio-ingressgateway istio-ingress "$charts/gateway" "$@" -f "$platform/gateway-values-$env.yaml"
    render monitoring "$env" kube-prometheus-stack monitoring "$tmp/kube-prometheus-stack-$prom_version.tgz" -f "$platform/monitoring-values-$env.yaml"
  done
}

status=0
run() {
  printf '\nChecking %s\n' "$*"
  set +e
  (set -e
   "$@")
  local rc=$?
  set -e
  if (( rc != 0 ))
  then
    printf 'FAILED: %s\n' "$*" >&2
    status=1
  fi
}

check_platform() {
  local env
  for env in dev prod
  do
    run render app "$env" "ticket-service-$env" tickets "$chart" -f "$chart/values-$env.yaml"
  done
  run validate platform
  run platform_render
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]
then
  check_platform
  run validate terraform
  exit "$status"
fi
