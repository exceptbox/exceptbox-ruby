# frozen_string_literal: true

# A minimal Rails app that loads Exceptbox the way a real app does (Bundler
# requires the gem after Rails, so the Railtie wires everything up).
ENV["RAILS_ENV"] = "production" # an enabled release stage

require "rails"
require "action_controller/railtie"
require "action_view/railtie"
require "active_job/railtie"
require "active_record" # only for ActiveRecord::RecordNotFound; no database
require "exceptbox"

class TestApp < Rails::Application
  config.root = __dir__
  config.eager_load = false
  config.secret_key_base = "exceptbox-test-#{'x' * 64}"
  config.hosts.clear
  config.logger = Logger.new(File::NULL)
  config.active_support.deprecation = :silence
  config.action_dispatch.show_exceptions = :all
  config.consider_all_requests_local = false
  config.active_job.queue_adapter = :inline
  config.filter_parameters += %i[password national_id]
  config.public_file_server.enabled = false
  # set by ActiveRecord's railtie in a real app (not loaded here: no database)
  config.action_dispatch.rescue_responses["ActiveRecord::RecordNotFound"] = :not_found
end

class PagesController < ActionController::Base
  def ok
    render plain: "ok"
  end

  def boom
    Exceptbox.set_user(id: 5, email: "ada@example.com")
    raise ArgumentError, "boom from a controller"
  end

  def view_error
    render inline: "<p><%= nil.upcase %></p>"
  end

  def not_found
    raise ActiveRecord::RecordNotFound, "Couldn't find Order"
  end

  def handled
    Rails.error.handle(context: { feature: "recommendations" }) { Integer("12abc") }
    render plain: "fine"
  end
end

class FailingJob < ActiveJob::Base
  def perform(order_id, token:)
    raise KeyError, "order #{order_id} has no total"
  end
end

class MissingRecordJob < ActiveJob::Base
  def perform(id)
    raise ActiveRecord::RecordNotFound, "Couldn't find User with 'id'=#{id}"
  end
end

Rails.application.initialize!

Rails.application.routes.draw do
  get "ok" => "pages#ok"
  get "boom" => "pages#boom"
  get "view_error" => "pages#view_error"
  get "not_found" => "pages#not_found"
  get "handled" => "pages#handled"
end
