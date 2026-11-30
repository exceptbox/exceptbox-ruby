# frozen_string_literal: true

require "rails/generators"

module Exceptbox
  module Generators
    # rails generate exceptbox:install YOUR_API_KEY
    class InstallGenerator < ::Rails::Generators::Base
      source_root File.expand_path("templates", __dir__)

      argument :api_key, type: :string, required: false,
                         desc: "Your project's API key (or set EXCEPTBOX_API_KEY later)"

      def create_initializer
        template "exceptbox.rb.tt", "config/initializers/exceptbox.rb"
      end

      def show_next_steps
        say "\nExceptbox installed. Next:", :green
        say "  1. #{api_key ? 'Keep the API key out of git: move it to EXCEPTBOX_API_KEY' : 'Set EXCEPTBOX_API_KEY in your environment'}"
        say "  2. Run `bin/rails exceptbox:test` to send a test error\n"
      end
    end
  end
end
