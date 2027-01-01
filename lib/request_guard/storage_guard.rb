# frozen_string_literal: true

class RequestGuard
  module StorageGuard
    extend ActiveSupport::Concern

    included do
      prepend_before_action :check_request_guard_policy
      after_action { no_store if @request_guard_private }
    end

    private

    # Keep Rails' validators so Rack 2 doesn't buffer the stream to compute an ETag.
    def http_cache_forever(**)
      return super unless @request_guard_private

      super(public: false) do
        no_store
        yield
      end
    end

    def check_request_guard_policy
      policy, mode, authenticate = request.env[STORAGE_KEY]
      return unless policy || authenticate

      operation = case "#{controller_path}##{action_name}"
      when "active_storage/direct_uploads#create", "active_storage/disk#update"
        :write
      when "active_storage/disk#show", "active_storage/blobs/proxy#show",
           "active_storage/blobs/redirect#show", "active_storage/representations/proxy#show",
           "active_storage/representations/redirect#show"
        :read
      else
        return
      end

      if authenticate && mode == :block
        @request_guard_private = true
        no_store
        instance_exec(&authenticate)
        if performed?
          RequestGuard.notify(:active_storage, mode, request.request_method)
          return
        end
      end
      return unless policy

      deny = case policy
      when :all then true
      when :writes then operation == :write
      else policy.call(request, operation)
      end
      return unless deny

      RequestGuard.notify(:active_storage, mode, request.request_method)
      return if mode == :report

      response.headers["Cache-Control"] = "no-store"
      render plain: "Not found", status: :not_found
    end
  end
end
