require 'yaml'

component, env = ARGV
docs = STDIN.read.split(/^---\s*$/).map { |doc| YAML.safe_load(doc, permitted_classes: [Symbol]) }.compact
resource = lambda do |kind, name|
  docs.find { |d| d['kind'] == kind && d.dig('metadata', 'name') == name } ||
    abort("#{component} #{env}: missing #{kind}/#{name}")
end

case component
when 'app'
  fullname = "ticket-service-#{env}-ticket-service"
  pod = resource.call('Deployment', fullname).dig('spec', 'template')
  app = pod['spec']['containers'].find { |c| c['name'] == 'ticket-service' }
  db = app.fetch('env').find { |v| v['name'] == 'DATABASE_URL' }
  errors = []
  errors << 'empty DATABASE_URL' if !db || db['value'].to_s.strip.empty?
  service = resource.call('Service', fullname)
  metrics = service.dig('spec', 'ports').find { |p| p['name'] == 'metrics' }
  target = app.fetch('ports').find { |p| p['name'] == metrics&.fetch('targetPort') }
  unless metrics && metrics['port'] == 9090 && target && target['containerPort'] == 9090
    errors << 'Service metrics port does not lead to 9090'
  end
  errors << 'Service selector misses pod' unless service.dig('spec', 'selector') <= pod.dig('metadata', 'labels')
  if env == 'prod'
    spread = Array(pod.dig('spec', 'topologySpreadConstraints')).any? do |c|
      c['topologyKey'] == 'topology.kubernetes.io/zone' && c['maxSkew'] == 1 &&
        c['whenUnsatisfiable'] == 'DoNotSchedule' &&
        c.dig('labelSelector', 'matchLabels') == pod.dig('metadata', 'labels').slice('app.kubernetes.io/name', 'app.kubernetes.io/instance')
    end
    errors << 'missing prod zone spread for app pods' unless spread
  end
  gateway = resource.call('Gateway', 'ticket-service-gateway')
  errors << 'invalid gateway selector' unless gateway.dig('spec', 'selector') == { 'istio' => 'ingressgateway' }
  server = gateway.dig('spec', 'servers').first
  unless server.dig('port', 'number') == 443 && server.dig('port', 'protocol') == 'HTTPS' &&
         server.dig('tls', 'mode') == 'SIMPLE' && !server.dig('tls', 'credentialName').to_s.empty?
    errors << 'gateway does not terminate HTTPS'
  end
  virtual_service = resource.call('VirtualService', 'ticket-service').fetch('spec')
  unless virtual_service['gateways'] == [gateway.dig('metadata', 'name')] && virtual_service['hosts'] == server['hosts']
    errors << 'VirtualService does not match Gateway'
  end
  routes = {
    'listEvents' => '700ms',
    'getEvent' => '700ms',
    'getSeats' => '800ms',
    'createOrder' => '2000ms',
    'listOrders' => '700ms',
    'downloadTicket' => '700ms',
    'saveEvent' => '2000ms',
    'publishEvent' => '2000ms',
    'paymentCallback' => '2000ms'
  }
  http = virtual_service.fetch('http')
  errors << 'unexpected VirtualService routes' unless http.map { |r| r['name'] }.sort == routes.keys.sort
  api = YAML.safe_load(File.read('api/ticket-service.openapi.yaml'))
  api.fetch('paths').each do |path, operations|
    uri = path.gsub(/\{[^}]+\}/, '7adf402c-a356-4c7b-80f3-56a132d78ef8')
    operations.each do |method, operation|
      next unless operation.is_a?(Hash) && operation['operationId']
      matches = http.select do |route|
        route.fetch('match').any? do |match|
          pattern = match.fetch('uri')
          match.dig('method', 'exact') == method.upcase &&
            (pattern['exact'] == uri || (pattern['regex'] && Regexp.new(pattern['regex']).match?(uri)))
        end
      end
      errors << "wrong route for #{method} #{path}" unless matches.map { |r| r['name'] } == [operation['operationId']]
    end
  end
  routes.each do |name, timeout|
    route = http.find { |r| r['name'] == name }
    destination = route&.dig('route', 0, 'destination')
    unless destination && destination['host'] == fullname && destination.dig('port', 'number') == 8080 &&
           route['timeout'] == timeout && route.dig('retries', 'attempts') == 0
      errors << "invalid route #{name}"
    end
  end
  rule = resource.call('DestinationRule', 'ticket-service').fetch('spec')
  errors << 'DestinationRule does not target Service' unless rule['host'] == fullname
  policy = rule.fetch('trafficPolicy')
  errors << 'invalid load balancer' unless policy.dig('loadBalancer', 'simple') == 'LEAST_REQUEST'
  errors << 'invalid connection pool' unless policy.dig('connectionPool', 'tcp', 'maxConnections') == 100
  errors << 'invalid outlier detection' unless policy.dig('outlierDetection', 'consecutive5xxErrors') == 5
  auth = resource.call('PeerAuthentication', 'default')
  errors << 'mtls is not STRICT' unless auth.dig('spec', 'mtls', 'mode') == 'STRICT'
  errors << 'namespace policy must not have exceptions' if auth.dig('spec', 'portLevelMtls') || auth.dig('spec', 'selector')
  exception = docs.find { |d| d['kind'] == 'PeerAuthentication' && d.dig('spec', 'selector', 'matchLabels') == service.dig('spec', 'selector') }
  port_mtls = exception&.dig('spec', 'portLevelMtls') || {}
  unless port_mtls.transform_keys(&:to_s) == { '9090' => { 'mode' => 'DISABLE' } }
    errors << 'expected workload exception for metrics only'
  end
  project = YAML.safe_load(File.read("deploy/argocd/project-tickets-#{env}.yaml"))
  allowed = project.dig('spec', 'namespaceResourceWhitelist').map { |r| r['kind'] }
  errors << 'AppProject permissions do not match chart' unless allowed.sort == docs.map { |d| d['kind'] }.uniq.sort
  abort errors.join(', ') unless errors.empty?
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
  if gateway
    labels = spec.dig('template', 'metadata', 'labels')
    monitor = YAML.safe_load(File.read('monitoring/scrape/podmonitor-gateway-proxy.yaml')).fetch('spec')
    telemetry = YAML.safe_load(File.read('deploy/istio/telemetry.yaml'), aliases: true).fetch('spec')
    abort 'gateway: wrong Istio selector' unless labels['istio'] == 'ingressgateway'
    [monitor, telemetry].each do |config|
      abort 'gateway: selector misses pods' unless config.dig('selector', 'matchLabels') <= labels
    end
    port = monitor.dig('podMetricsEndpoints', 0, 'port')
    abort 'gateway: no proxy metrics port' unless container.fetch('ports').any? { |p| p['name'] == port && p['containerPort'] == 15090 }
    abort 'gateway: no HTTPS port' unless resource.call('Service', name).dig('spec', 'ports').any? { |p| p['port'] == 443 }
  end
when 'monitoring'
  %w[prometheuses servicemonitors podmonitors prometheusrules alertmanagers].each do |crd|
    resource.call('CustomResourceDefinition', "#{crd}.monitoring.coreos.com")
  end
  resource.call('Deployment', 'kube-prometheus-stack-operator')
  prometheus = resource.call('Prometheus', 'kube-prometheus-stack-prometheus')
  %w[serviceMonitorSelector podMonitorSelector ruleSelector].each do |selector|
    abort "monitoring: unexpected #{selector}" unless prometheus.dig('spec', selector, 'matchLabels') == { 'release' => 'kube-prometheus-stack' }
  end
  expected_retention = env == 'prod' ? '35d' : '2d'
  abort "monitoring: expected retention #{expected_retention}" unless prometheus.dig('spec', 'retention') == expected_retention
else
  abort "unknown component: #{component}"
end
