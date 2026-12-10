require 'yaml'

component, env = ARGV
docs = STDIN.read.split(/^---\s*$/).map { |doc| YAML.safe_load(doc, permitted_classes: [Symbol]) }.compact
resource = lambda do |kind, name|
  docs.find { |d| d['kind'] == kind && d.dig('metadata', 'name') == name } ||
    abort("#{component} #{env}: missing #{kind}/#{name}")
end

case component
when 'app'
  pod = resource.call('Deployment', "ticket-service-#{env}-ticket-service").dig('spec', 'template')
  app = pod['spec']['containers'].find { |c| c['name'] == 'ticket-service' }
  db = app.fetch('env').find { |v| v['name'] == 'DATABASE_URL' }
  errors = []
  errors << 'empty DATABASE_URL' if !db || db['value'].to_s.strip.empty?
  if env == 'prod'
    spread = Array(pod.dig('spec', 'topologySpreadConstraints')).any? do |c|
      c['topologyKey'] == 'topology.kubernetes.io/zone' && c['maxSkew'] == 1 &&
        c['whenUnsatisfiable'] == 'DoNotSchedule' &&
        c.dig('labelSelector', 'matchLabels') == pod.dig('metadata', 'labels').slice('app.kubernetes.io/name', 'app.kubernetes.io/instance')
    end
    errors << 'missing prod zone spread for app pods' unless spread
  end
  abort errors.join('; ') unless errors.empty?
when 'base'
  %w[gateways virtualservices destinationrules].each do |crd|
    resource.call('CustomResourceDefinition', "#{crd}.networking.istio.io")
  end
when 'istiod', 'gateway'
  gateway = component == 'gateway'
  name = gateway ? 'istio-ingressgateway' : 'istiod'
  spec = resource.call('Deployment', name).fetch('spec')
  count = gateway && env == 'prod' ? 3 : 1
  abort "#{name}: expected #{count} replicas" unless spec['replicas'] == count
  abort "#{name}: unexpected HPA" if docs.any? { |d| d['kind'] == 'HorizontalPodAutoscaler' }
  container = spec.dig('template', 'spec', 'containers').find { |c| c['name'] == (gateway ? 'istio-proxy' : 'discovery') }
  abort "#{name}: expected 500m/512Mi requests" unless container && container.dig('resources', 'requests').values_at('cpu', 'memory') == %w[500m 512Mi]
when 'monitoring'
  %w[prometheuses servicemonitors podmonitors prometheusrules alertmanagers].each do |crd|
    resource.call('CustomResourceDefinition', "#{crd}.monitoring.coreos.com")
  end
  resource.call('Deployment', 'kube-prometheus-stack-operator')
  resource.call('Prometheus', 'kube-prometheus-stack-prometheus')
else
  abort "unknown component: #{component}"
end
