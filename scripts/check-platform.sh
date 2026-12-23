#!/usr/bin/env bash
set -eu -o pipefail
chart=deploy/ticket-service
platform=infra/platform
kube=1.30.0
istio_repo=https://istio-release.storage.googleapis.com/charts
prom_repo=https://prometheus-community.github.io/helm-charts
cnpg_repo=https://cloudnative-pg.github.io/charts
crds=https://raw.githubusercontent.com/datreeio/CRDs-catalog/main
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HELM_REPOSITORY_CONFIG="$tmp/repositories.yaml"

app() {
  local env=$1
  helm lint "$chart" -f "$chart/values-$env.yaml"
  helm template "ticket-service-$env" "$chart" --kube-version "$kube" -f "$chart/values-$env.yaml" > "$tmp/app.yaml"
  kubeconform -strict -summary -kubernetes-version "$kube" "$tmp/app.yaml"
  ruby scripts/check-render.rb app "$env" < "$tmp/app.yaml"
}

postgres() {
  local env=$1 release=$2
  shift 2
  helm lint deploy/postgres -f "deploy/postgres/values-$env.yaml" "$@"
  helm template "$release" deploy/postgres --kube-version "$kube" -f "deploy/postgres/values-$env.yaml" "$@" > "$tmp/db.yaml"
  kubeconform -strict -summary -kubernetes-version "$kube" -schema-location default \
    -schema-location "$crds/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" "$tmp/db.yaml"
  ruby scripts/check-render.rb "$release" "$env" < "$tmp/db.yaml"
}

validate() {
  local root=infra/$1 dest=$tmp/$1
  mkdir "$dest"
  cp -R "$root"/*.tf "$root"/envs "$dest/"
  if [[ -f $root/.terraform.lock.hcl ]]; then cp "$root/.terraform.lock.hcl" "$dest/"; fi
  if [[ $root == "$platform" ]]; then cp "$root"/*.yaml "$dest/"; fi
  tofu -chdir="$dest" init -backend=false -input=false
  tofu -chdir="$dest" validate
}

render() {
  local component=$1 release=$2 namespace=$3 repo=$4 version=$5 chart_name=$6
  shift 6
  local env args source="$tmp/$chart_name-$version.tgz" charts="$tmp/istio-$version/manifests/charts"
  if [[ $repo == "$istio_repo" ]] && [[ -d $charts ]]; then
    source="$charts/$chart_name"
  elif ! helm pull "$chart_name" --repo "$repo" --version "$version" --destination "$tmp" 2> "$tmp/pull.log"; then
    if [[ $repo != "$istio_repo" ]]; then
      printf '%s\n' "$(<"$tmp/pull.log")" >&2
      return 1
    fi
    # The official chart index can be unavailable even when the matching release is accessible.
    local archive="istio-$version-linux-amd64.tar.gz" url="https://github.com/istio/istio/releases/download/$version"
    printf 'Using the official Istio %s release archive instead of the chart index\n' "$version"
    curl -fsSL "$url/$archive" -o "$tmp/$archive"
    local checksum
    checksum=$(curl -fsSL "$url/$archive.sha256")
    printf '%s  %s\n' "${checksum%% *}" "$tmp/$archive" | shasum -a 256 -c -
    tar -xzf "$tmp/$archive" -C "$tmp" "istio-$version/manifests/charts"
    source="$charts/$chart_name"
  fi
  if [[ $component == istiod && -d $charts ]]; then source="$charts/istio-control/istio-discovery"; fi
  for env in "$@"; do
    args=()
    case $component in
      istiod) args=(-f "$platform/istiod-values.yaml") ;;
      gateway)
        args=(-f "$platform/gateway-values.yaml" -f "$platform/gateway-values-$env.yaml")
        # Helm 4 rejects the internal defaults of gateway 1.24.2. Check the actual Kubernetes objects below.
        if [[ $(helm version --short) == v4.* ]]; then args+=(--skip-schema-validation); fi ;;
      monitoring) args=(-f "$platform/monitoring-values-$env.yaml") ;;
      cnpg) args=(-f "$platform/cnpg-values.yaml") ;;
    esac
    helm template "$release" "$source" --namespace "$namespace" \
      --kube-version "$kube" --include-crds ${args[@]+"${args[@]}"} > "$tmp/render.yaml"
    if [[ $component == gateway ]]; then kubeconform -strict -summary -kubernetes-version "$kube" "$tmp/render.yaml"; fi
    ruby scripts/check-render.rb "$component" "$env" < "$tmp/render.yaml"
    printf 'Verified %s (%s)\n' "$release" "$env"
  done
}

status=0
run() {
  printf '\nChecking %s\n' "$*"
  set +e
  (set -e; "$@")
  local rc=$?
  set -e
  if (( rc != 0 )); then printf 'FAILED: %s\n' "$*" >&2; status=1; fi
}
run app dev
run app prod
run postgres dev ticket-db
run postgres prod ticket-db
run postgres prod ticket-db-restore --set-string restoreTime=2026-11-30T01:02:03Z --set instances=1,storageClass=dr-ssd
run validate terraform
run validate platform
run render base istio-base istio-system "$istio_repo" 1.24.2 base shared
run render istiod istiod istio-system "$istio_repo" 1.24.2 istiod shared
run render gateway istio-ingressgateway istio-ingress "$istio_repo" 1.24.2 gateway dev prod
run render monitoring kube-prometheus-stack monitoring "$prom_repo" 67.8.0 kube-prometheus-stack dev prod
run render cnpg cloudnative-pg cnpg-system "$cnpg_repo" 0.25.0 cloudnative-pg shared
exit "$status"
