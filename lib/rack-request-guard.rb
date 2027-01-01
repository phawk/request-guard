# frozen_string_literal: true

require "active_support"
require "active_support/notifications"
require "cgi/util"

class RequestGuard
  RULES = %i[nul_byte invalid_path_encoding exposed_files php wordpress parent_segment].freeze
  STORAGE_KEY = "request_guard.active_storage"

  def initialize(app, mode: :block, rules: {}, except: {}, block_active_storage: false,
                 authenticate_active_storage: nil, &response)
    raise ArgumentError, "invalid mode" unless %i[block report].include?(mode)
    unless rules.is_a?(Hash) && (rules.keys - RULES).empty? && (rules.values - %i[block report off]).empty?
      raise ArgumentError, "invalid rules"
    end
    unless [false, :all, :writes].include?(block_active_storage) || block_active_storage.is_a?(Proc)
      raise ArgumentError, "invalid block_active_storage policy"
    end
    unless authenticate_active_storage.nil? || authenticate_active_storage.is_a?(Proc)
      raise ArgumentError, "expected authenticate_active_storage to be a Proc"
    end

    @app = app
    @response = response
    if block_active_storage || authenticate_active_storage
      @storage = [block_active_storage, mode, authenticate_active_storage].freeze
    end
    @exceptions = compile_exceptions(except)
    @rules = RULES.to_h { |rule| [rule, rules.fetch(rule, :block)] }
    @rules.delete_if { |_, action| action == :off }
    @rules.transform_values! { :report } if mode == :report
  end

  def call(env)
    path = env.fetch("PATH_INFO", "").b
    path = CGI.unescapeURIComponent(path, Encoding::BINARY) if path.include?("%")
    valid = path.force_encoding(Encoding::UTF_8).valid_encoding?
    path.force_encoding(Encoding::BINARY).downcase!

    @rules.each do |rule, action|
      next unless match?(rule, path, valid, env)
      next if exempt?(rule, path)

      RequestGuard.notify(rule, action, env["REQUEST_METHOD"])
      next if action == :report

      response = @response&.call(env, rule) ||
        [404, { "content-type" => "text/plain; charset=utf-8", "cache-control" => "no-store" }, ["Not found"]]
      return response unless env["REQUEST_METHOD"] == "HEAD"

      status, headers, body = response
      body.close if body.respond_to?(:close)
      return [status, headers, []]
    end

    env[STORAGE_KEY] = @storage if @storage
    @app.call(env)
  end

  def self.notify(rule, action, method)
    ActiveSupport::Notifications.instrument("match.request_guard", rule: rule, action: action, method: method)
  end

  private

  def match?(rule, path, valid, env)
    case rule
    when :nul_byte
      query = env["QUERY_STRING"]
      path.include?("\0") || (query && (query.include?("\0") || query.include?("%00")))
    when :invalid_path_encoding then !valid
    when :exposed_files then %r{\A/(?:\.git(?:/|\z)|\.env(?:\.[^/]*)?\z)}.match?(path)
    when :php then path.end_with?(".php")
    when :wordpress then %r{\A/wp-(?:admin|content|includes)(?:/|\z)}.match?(path)
    when :parent_segment then %r{(?:\A|/)\.\.(?:/|\z)}.match?(path)
    end
  end

  def compile_exceptions(except)
    unless except.is_a?(Hash) && (except.keys - RULES).empty?
      raise ArgumentError, "invalid exception rules"
    end
    except.transform_values do |paths|
      unless paths.is_a?(Hash) && (paths.keys - %i[exact subtree]).empty?
        raise ArgumentError, "expected exact or subtree"
      end
      paths.transform_values do |list|
        unless list.is_a?(Array) && list.all? { |path| path.is_a?(String) && path.start_with?("/") }
          raise ArgumentError, "expected an array of absolute paths"
        end
        list.map { |path| path.b.downcase }
      end
    end
  end

  def exempt?(rule, path)
    paths = @exceptions[rule]
    return false unless paths
    return true if paths[:exact]&.include?(path)

    paths[:subtree]&.any? do |root|
      root == "/" || path == root || path.start_with?("#{root.delete_suffix('/')}/")
    end
  end
end

ActiveSupport.on_load(:before_initialize) do |app|
  app.config.to_prepare do
    next unless defined?(ActiveStorage::Engine)

    require_relative "request_guard/storage_guard"
    ActiveStorage::BaseController.include(RequestGuard::StorageGuard)
  end
end
