# frozen_string_literal: true

class RequestGuard
  module StorageGuard
    extend ActiveSupport::Concern

    included do
      prepend_before_action :check_request_guard_policy
    end

    private

    def check_request_guard_policy
      policy, mode = request.env[STORAGE_KEY]
      return unless policy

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
