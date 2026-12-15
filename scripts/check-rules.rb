require 'yaml'

dir = ARGV.fetch(0)
docs = YAML.load_stream(STDIN.read).compact.select { |doc| doc['kind'] == 'PrometheusRule' }
abort('no PrometheusRule resources') if docs.empty?
docs.each_with_index do |doc, index|
  File.write(File.join(dir, "rules-#{index}.yaml"), YAML.dump(doc.fetch('spec')))
end
