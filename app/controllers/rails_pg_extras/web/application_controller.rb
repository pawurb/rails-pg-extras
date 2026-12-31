require "rails-pg-extras"
require "rails_pg_extras/version"

module RailsPgExtras::Web
  class ApplicationController < ActionController::Base
    around_action :with_selected_database
    before_action :load_available_databases
    def self.get_user
      Rails.application.try(:credentials).try(:pg_extras).try(:user) || ENV["RAILS_PG_EXTRAS_USER"]
    end

    def self.get_password
      Rails.application.try(:credentials).try(:pg_extras).try(:password) || ENV["RAILS_PG_EXTRAS_PASSWORD"]
    end

    before_action :validate_credentials!
    layout "rails_pg_extras/web/application"

    REQUIRED_EXTENSIONS = {
      pg_stat_statements: %i[calls outliers pg_stat_statements_reset],
      pg_buffercache: %i[buffercache_stats buffercache_usage],
      sslinfo: %i[ssl_used],
    }

    ACTIONS = %i[kill_all pg_stat_statements_reset add_extensions]

    if get_user.present? && get_password.present?
      http_basic_authenticate_with name: get_user, password: get_password
    end

    # Runs after the authentication, so that only authorized users can find out which databases exist
    before_action :validate_db_key!

    def validate_credentials!
      if (self.class.get_user.blank? || self.class.get_password.blank?) && RailsPgExtras.configuration.public_dashboard != true
        raise "Missing credentials for rails-pg-extras dashboard! If you want to enable public dashboard please set RAILS_PG_EXTRAS_PUBLIC_DASHBOARD=true"
      end
    end

    private

    def validate_db_key!
      db_key = params[:db_key].presence
      return if db_key.nil?

      # Same lookup as in establish_connection, it also finds replicas and other hidden databases
      unless ActiveRecord::Base.configurations.find_db_config(db_key)
        raise ActionController::BadRequest, "Unknown database in db_key"
      end
    end

    def with_selected_database
      Thread.current[:rails_pg_extras_db_key] = params[:db_key].presence
      yield
    ensure
      Thread.current[:rails_pg_extras_db_key] = nil
    end

    def load_available_databases
      @available_databases = fetch_available_database_names
      @current_db_key = params[:db_key].presence || default_db_key
    end

    def fetch_available_database_names

      ActiveRecord::Base.configurations
            .configs_for(env_name: Rails.env)
            .filter_map { |conf| (conf.respond_to?(:name) && conf.name) || (conf.respond_to?(:spec_name) && conf.spec_name) }
            .uniq
            .sort

    rescue
      []
    end

    def default_db_key
      # Prefer primary if available, else first available
      @available_databases.include?("primary") ? "primary" : @available_databases.first
    end
  end
end
