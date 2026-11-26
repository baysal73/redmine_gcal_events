# frozen_string_literal: true

module RedmineGcalEvents
  module Patches
    # Hides the core calendar in the menu when it is switched off in the plugin settings.
    module MenuItemPatch
      def allowed?(user, project)
        return false if name == :calendar && RedmineGcalEvents::Config.core_calendar_disabled?
        super
      end
    end

    # Redirects calls to the core calendar to the events page.
    module CalendarsControllerPatch
      def self.prepended(base)
        base.before_action :gcal_redirect_core_calendar, prepend: true
      end

      private

      def gcal_redirect_core_calendar
        return unless RedmineGcalEvents::Config.core_calendar_disabled?
        redirect_to redmine_gcal_events_path(project_id: params[:project_id].presence)
      end
    end

    # Handles the service account key when the plugin settings are saved (stored encrypted,
    # the existing key is kept when the field stays empty).
    module SettingsControllerPatch
      def plugin
        if request.post? && params[:id] == 'redmine_gcal_events' && params[:settings].respond_to?(:delete)
          s = params[:settings]
          new_json = s.delete(:gcal_credentials_new).to_s.strip
          clear = s.delete(:gcal_credentials_clear).to_s == '1'
          existing = RedmineGcalEvents::Config[:gcal_credentials_enc].to_s
          if clear
            s[:gcal_credentials_enc] = ''
          elsif new_json.present?
            begin
              data = JSON.parse(new_json)
              unless data.is_a?(Hash) && data['client_email'].present? && data['private_key'].present? && data['token_uri'].present?
                raise ArgumentError, 'client_email, private_key oder token_uri fehlt'
              end
              s[:gcal_credentials_enc] = RedmineGcalEvents::Crypto.encrypt(data)
            rescue JSON::ParserError, ArgumentError => e
              flash[:error] = "#{l(:label_gcal_gcal_invalid_key)}: #{e.message}"
              redirect_to plugin_settings_path(Redmine::Plugin.find(:redmine_gcal_events))
              return
            end
          else
            s[:gcal_credentials_enc] = existing
          end
        end
        super
      end
    end

    # Extra "Events" tab on contacts/companies (only when the CRM plugin is installed).
    module ContactsHelperPatch
      def contact_tabs(contact)
        tabs = super
        if RedmineGcalEvents::Access.can_view?(User.current) && contact.visible? && tabs.none? { |t| t[:name] == 'redmine_gcal_events' }
          n = RedmineGcalEvent.where(contact_id: contact.id).count
          tabs << { name: 'redmine_gcal_events', partial: 'contacts/redmine_gcal_events_tab',
                    label: l(:label_redmine_gcal_events) + (n.positive? ? " (#{n})" : '') }
        end
        tabs
      end
    end

    module_function

    def apply!
      mi = Redmine::MenuManager::MenuItem
      mi.prepend(MenuItemPatch) unless mi < MenuItemPatch
      cc = CalendarsController
      cc.prepend(CalendarsControllerPatch) unless cc < CalendarsControllerPatch
      sc = SettingsController
      sc.prepend(SettingsControllerPatch) unless sc < SettingsControllerPatch
      if Redmine::Plugin.installed?(:redmine_contacts) && defined?(ContactsHelper) && !(ContactsHelper < ContactsHelperPatch)
        ContactsHelper.prepend(ContactsHelperPatch)
      end
    end
  end
end
