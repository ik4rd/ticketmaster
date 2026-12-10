set -eu -o pipefail
chart=deploy/ticket-service
platform=infra/platform
kube=1.30.0
istio_repo=https://istio-release.storage.googleapis.com/charts
prom_repo=https://prometheus-community.github.io/helm-charts
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

app() {
  local env=$1
  helm lint "$chart" -f "$chart/values-$env.yaml"
  helm template "ticket-service-$env" "$chart" --kube-version "$kube" -f "$chart/values-$env.yaml" > "$tmp/app.yaml"
  kubeconform -strict -summary -kubernetes-version "$kube" "$tmp/app.yaml"
  ruby scripts/check-render.rb app "$env" < "$tmp/app.yaml"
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
  helm pull "$chart_name" --repo "$repo" --version "$version" --destination "$tmp"
  local env args
  for env in "$@"; do
    args=()
    case $component in
      istiod) args=(-f "$platform/istiod-values.yaml") ;;
      gateway) args=(-f "$platform/gateway-values.yaml" -f "$platform/gateway-values-$env.yaml") ;;
      monitoring) args=(-f "$platform/monitoring-values-$env.yaml") ;;
    esac
    helm template "$release" "$tmp/$chart_name-$version.tgz" --namespace "$namespace" \
      --kube-version "$kube" --include-crds ${args[@]+"${args[@]}"} | ruby scripts/check-render.rb "$component" "$env"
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
run validate terraform
run validate platform
run render base istio-base istio-system "$istio_repo" 1.24.2 base shared
run render istiod istiod istio-system "$istio_repo" 1.24.2 istiod shared
run render gateway istio-ingressgateway istio-ingress "$istio_repo" 1.24.2 gateway dev prod
run render monitoring kube-prometheus-stack monitoring "$prom_repo" 67.8.0 kube-prometheus-stack dev prod
exit "$status"
