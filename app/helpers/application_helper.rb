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
  #
  # data-error-callback names the handler in main.js. Without it Turnstile
  # throws an uncaught exception on every widget failure (the 300*/600* codes
  # that were filling the daily error digest), and the visitor is left staring
  # at a dead widget with no way forward — verify_turnstile? fails closed, so
  # they cannot submit. The handler returns true to mark the error handled,
  # shows data-error-message, and offers data-retry-label to re-run the
  # challenge via turnstile.reset().
  def turnstile_widget(action)
    raw %Q{<div class="cf-turnstile" data-sitekey="#{TURNSTILE_SITE_KEY}" data-action="#{action}" data-theme="auto" data-error-callback="onTurnstileError" data-error-message="#{ERB::Util.html_escape(_'forms.turnstile.error')}" data-retry-label="#{ERB::Util.html_escape(_'forms.turnstile.retry')}"></div>}
  end

end
