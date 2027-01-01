Gem::Specification.new do |spec|
  spec.name = "rack-request-guard"
  spec.version = "0.1.0"
  spec.authors = ["Request Guard contributors"]
  spec.summary = "Reject malformed URLs and common scanner probes before Rails routing"
  spec.homepage = "https://github.com/phawk/request-guard"
  spec.license = "MIT"
  spec.metadata["source_code_uri"] = "#{spec.homepage}/tree/v#{spec.version}"
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/v#{spec.version}/CHANGELOG.md"
  spec.files = Dir["lib/**/*.rb", "README.md", "CHANGELOG.md", "LICENSE"]
  spec.required_ruby_version = ">= 3.2"
  spec.add_dependency "cgi", ">= 0.3.5", "< 1"
  spec.add_dependency "rack", ">= 2.2", "< 4"
  spec.add_dependency "activesupport", ">= 8.0", "< 9"
end
