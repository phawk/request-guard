source "https://rubygems.org"
gemspec

gem "rails", "~> 8.0.0"
# Rails 8.0 passes quirks_mode to JSON.generate.
gem "json", "< 3"
gem "rack", ENV.fetch("RACK_VERSION", "~> 3.0")
gem "sqlite3", "~> 2.1"
gem "minitest", "~> 5.0"
gem "puma"
gem "falcon"
