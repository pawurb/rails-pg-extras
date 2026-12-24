# frozen_string_literal: true

require "spec_helper"
require "action_controller/railtie"
require "rack/test"

class WebSpecApp < Rails::Application
  config.root = __dir__
  config.eager_load = false
  config.logger = Logger.new(nil)
  config.secret_key_base = "secret"
  config.hosts.clear
  config.action_dispatch.show_exceptions = Rails::VERSION::STRING >= "7.1" ? :all : true
  config.consider_all_requests_local = false
end

WebSpecApp.initialize!
WebSpecApp.routes.draw { mount RailsPgExtras::Web::Engine, at: "/pg_extras" }

describe RailsPgExtras::Web do
  include Rack::Test::Methods

  let(:app) { WebSpecApp }

  around do |example|
    configurations = ActiveRecord::Base.configurations
    url = { "adapter" => "postgresql", "url" => ENV.fetch("DATABASE_URL") }
    ActiveRecord::Base.configurations = {
      Rails.env => {
        "primary" => url,
        "web" => url,
        "animals-db" => url,
        "animals_db" => url,
        "primary_replica" => url.merge("replica" => true),
      },
    }
    RailsPgExtras.configuration.public_dashboard = true
    example.run
  ensure
    RailsPgExtras.configuration.public_dashboard = false
    ActiveRecord::Base.configurations = configurations
  end

  def status_for(db_key)
    get "/pg_extras", db_key: db_key
    last_response.status
  end

  it "connects to the configured databases" do
    expect(status_for(nil)).to eq(200)
    expect(status_for("primary")).to eq(200)
    expect(status_for("web")).to eq(200)
    expect(status_for("animals-db")).to eq(200)
    expect(status_for("primary_replica")).to eq(200)
  end

  it "keeps the connections of databases with similar names apart" do
    first, second = ["animals-db", "animals_db"].map do |db_key|
      Thread.current[:rails_pg_extras_db_key] = db_key
      RailsPgExtras.connection.tap { |connection| connection.execute("SELECT 1") }
    end

    expect(second.active?).to eq(true)
    expect(first.active?).to eq(true)
  ensure
    Thread.current[:rails_pg_extras_db_key] = nil
  end

  it "rejects unknown databases and keeps working" do
    constants = RailsPgExtras.constants

    expect(status_for("thread")).to eq(400)
    expect(status_for("active_record")).to eq(400)
    expect(status_for(["primary"])).to eq(400)
    expect(RailsPgExtras.constants).to match_array(constants)

    expect(status_for(nil)).to eq(200)
    expect { RailsPgExtras.connection }.not_to raise_error
  end

  it "does not tell visitors without a password which databases exist" do
    RailsPgExtras.configuration.public_dashboard = false

    expect(status_for("primary")).to eq(500)
    expect(status_for("thread")).to eq(500)
  end
end
