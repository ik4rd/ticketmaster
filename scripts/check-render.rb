require 'yaml'
require 'json'

component, env = ARGV
docs = STDIN.read.split(/^---\s*$/).map { |doc| YAML.safe_load(doc, permitted_classes: [Symbol]) }.compact
resource = lambda do |kind, name|
  docs.find { |d| d['kind'] == kind && d.dig('metadata', 'name') == name } ||
    abort("#{component} #{env}: missing #{kind}/#{name}")
end

def zone_spread?(pod)
  Array(pod.dig('spec', 'topologySpreadConstraints')).any? do |c|
    selector = c.dig('labelSelector', 'matchLabels')
    c['topologyKey'] == 'topology.kubernetes.io/zone' && c['maxSkew'] == 1 &&
      c['whenUnsatisfiable'] == 'DoNotSchedule' && selector && !selector.empty? &&
      selector.all? { |key, value| pod.dig('metadata', 'labels', key) == value }
  end
end

case component
when 'app'
  name = "ticket-service-#{env}-ticket-service"
  pod = resource.call('Deployment', name).dig('spec', 'template')
  app = pod['spec']['containers'].find { |c| c['name'] == 'ticket-service' }
  vars = app.fetch('env').to_h { |v| [v['name'], v['value']] }
  errors = []
  errors << 'empty DATABASE_URL' if vars['DATABASE_URL'].to_s.strip.empty?
  annotations = pod.dig('metadata', 'annotations')
  proxy = JSON.parse(annotations.fetch('proxy.istio.io/config'))
  errors << 'native sidecar required' unless pod.dig('metadata', 'labels', 'sidecar.istio.io/inject') == 'true' &&
                                            annotations['sidecar.istio.io/nativeSidecar'] == 'true'
  sleep_seconds = app.dig('lifecycle', 'preStop', 'sleep', 'seconds').to_i
  timeout = vars['SHUTDOWN_TIMEOUT_SECONDS'].to_i
  drain = proxy['terminationDrainDuration'].to_i
  errors << 'incomplete shutdown budget' unless sleep_seconds > 0 && timeout >= 25 && drain > 0 &&
                                                pod['spec']['terminationGracePeriodSeconds'] > sleep_seconds + timeout + drain
  if env == 'prod'
    errors << 'missing prod zone spread for app pods' unless zone_spread?(pod)
    metric = resource.call('HorizontalPodAutoscaler', name).dig('spec', 'metrics', 0)
    errors << 'HPA must exclude the proxy' unless metric['type'] == 'ContainerResource' &&
      metric.dig('containerResource', 'container') == app['name'] && metric.dig('containerResource', 'name') == 'cpu'
  end
  abort errors.join('; ') unless errors.empty?
when 'ticket-db', 'ticket-db-restore'
  spec = resource.call('Cluster', component).fetch('spec')
  if component == 'ticket-db'
    job = resource.call('ScheduledBackup', 'ticket-db-daily').fetch('spec')
    abort 'backup targets another cluster' unless job.dig('cluster', 'name') == component
    archive = spec.dig('backup', 'barmanObjectStore')
    if env == 'prod'
      abort 'missing zone anti-affinity' unless spec['instances'] == 3 &&
        spec['affinity'].values_at('topologyKey', 'podAntiAffinityType') == %w[topology.kubernetes.io/zone required]
      abort 'unsafe write quorum' unless spec.dig('postgresql', 'synchronous').values_at('number', 'dataDurability') == [1, 'required']
      abort 'recovery window too short' unless spec.dig('backup', 'retentionPolicy') == '31d'
    end
  else
    recovery = spec.dig('bootstrap', 'recovery')
    abort 'PITR must not write to the source archive' if spec['backup'] || docs.any? { |d| d['kind'] == 'ScheduledBackup' }
    abort 'missing PITR target' unless recovery.dig('recoveryTarget', 'targetTime') && recovery['source'] == 'ticket-db'
    archive = spec.fetch('externalClusters').find { |c| c['name'] == recovery['source'] }.fetch('barmanObjectStore')
  end
  abort 'unexpected archive location' unless archive['endpointURL'] == 'https://s3.ru-1.storage.selcloud.ru' &&
    archive['destinationPath'] == "s3://ticketmaster-#{env}-backups/postgres/"
when 'cnpg'
  %w[clusters scheduledbackups backups].each do |crd|
    resource.call('CustomResourceDefinition', "#{crd}.postgresql.cnpg.io")
  end
  resource.call('Deployment', 'cloudnative-pg')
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
  abort 'missing prod zone spread for gateway pods' if gateway && env == 'prod' && !zone_spread?(spec['template'])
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
