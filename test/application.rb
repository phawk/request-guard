# frozen_string_literal: true

ENV["RAILS_ENV"] = "test"
ENV["DATABASE_URL"] = "sqlite3::memory:"
require "rack-request-guard"
require "rails"
require "active_record/railtie"
require "action_controller/railtie"
require "active_storage/engine"

class TestApp < Rails::Application
  config.root = __dir__
  config.load_defaults 8.0
  config.eager_load = false
  config.secret_key_base = "test" * 32
  config.logger = Logger.new(IO::NULL)
  config.action_controller.allow_forgery_protection = false
  config.action_dispatch.show_exceptions = :rescuable
  config.active_storage.routes_prefix = "/media"
  config.active_storage.service = :local
  config.active_storage.service_configurations = { local: { service: "Disk", root: Rails.root.join("../tmp/storage") } }
  config.public_file_server.enabled = ENV["STATIC"] == "on"
  unless ENV["UNMOUNTED"]
    config.middleware.insert_before ActionDispatch::Executor, RequestGuard,
      block_active_storage: ENV["SERVER_TEST"] ? :writes : false
  end
end

class EchoController < ActionController::Base
  def login
    session[:signed_in] = true
    redirect_to session.delete(:return_to)
  end

  def show
    render plain: params[:file] ? params[:file].read : request.raw_post
  end
end

TestApp.initialize!
TestApp.routes.append do
  post "/login", to: "echo#login"
  match "/echo", to: "echo#show", via: :all
  get "*path", to: "echo#show", constraints: ->(request) {
    request.env["test.routed"] = true
    false
  }
end
TestApp.reload_routes!
TestApp.routes.default_url_options[:host] = "example.org"

require ActiveStorage::Engine.root.join("db/migrate/20170806125915_create_active_storage_tables").to_s
ActiveRecord::Migration.verbose = false
CreateActiveStorageTables.migrate(:up)
