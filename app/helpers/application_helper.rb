require 'lingua_franca/form_helper'

module ApplicationHelper
  include PageHelper
  include RegistrationHelper
  include FormHelper
  include I18nHelper
  include WidgetsHelper
  include GeocoderHelper
  include TableHelper
  include AdminHelper

  TURNSTILE_SITE_KEY = ENV['TURNSTILE_SITE_KEY']

  def is_production?
    Rails.env == 'production' || Rails.env == 'preview'
  end

  def is_test?
    Rails.env == 'test'
  end

  def generate_confirmation(user, url, expiry = nil)
    ApplicationController::generate_confirmation(user, url, expiry)
  end
  
  # Cloudflare Turnstile widget. api.js (loaded once in the layout) auto-renders
  # every .cf-turnstile div on the page and injects a hidden
  # cf-turnstile-response input into the enclosing form — the server reads it
  # in ApplicationController#verify_turnstile?.
  def turnstile_widget(action)
    raw %Q{<div class="cf-turnstile" data-sitekey="#{TURNSTILE_SITE_KEY}" data-action="#{action}" data-theme="auto"></div>}
  end

end
