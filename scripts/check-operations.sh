#!/usr/bin/env bash
source scripts/check-platform.sh

for cmd in helm kubeconform kubectl tofu ruby promtool curl tar
do
  if ! command -v "$cmd" >/dev/null
  then
    printf 'missing %s\n' "$cmd" >&2
    exit 1
  fi
done

monitoring() {
  kubectl kustomize monitoring > "$tmp/monitoring.yaml"
  schemas "$tmp/monitoring.yaml"
  mkdir "$tmp/rules"
  ruby scripts/check-rules.rb "$tmp/rules" < "$tmp/monitoring.yaml"
  promtool check rules "$tmp"/rules/*.yaml
  cp scripts/test-rules.yaml "$tmp/rules/"
  promtool test rules "$tmp/rules/test-rules.yaml"
}

run schemas deploy/argocd deploy/istio
run monitoring
check_platform
exit "$status"
