#The MIT License (MIT)
#
#Copyright (c) 2026 rick barrette
#
#Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
#
#The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
#
#THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

module RedminePwa
  class Hooks < Redmine::Hook::ViewListener
    # Every page: the manifest (makes Redmine installable), phone app tags, and the script that registers the
    # service worker and adds the back button and "Install app" link
    def view_layouts_base_html_head(context = {})
      config = {
        serviceWorker: pwa_service_worker_path,
        loggedIn: User.current.logged?,
        photo: { maxEdge: RedminePwa.photo_max_edge, quality: RedminePwa.photo_quality },
        push: push_config(context[:controller]),
        labels: {
          back: l(:button_pwa_back),
          install: l(:label_pwa_install),
          iosTitle: l(:label_pwa_ios_title),
          iosSteps: l(:text_pwa_ios_steps),
          ok: l(:button_pwa_ok)
        }
      }
      safe_join([
        # Replaces Redmine's viewport tag (the last one wins): viewport-fit=cover makes iPads/iPhones report the
        # status bar's height in env(safe-area-inset-top), which pwa.css uses to keep the header out from under it
        tag.meta(name: 'viewport', content: 'width=device-width, initial-scale=1, viewport-fit=cover'),
        tag.link(rel: 'manifest', href: pwa_manifest_path),
        tag.meta(name: 'theme-color', content: RedminePwa::THEME_COLOR),
        tag.meta(name: 'mobile-web-app-capable', content: 'yes'),
        tag.meta(name: 'apple-mobile-web-app-capable', content: 'yes'),
        tag.meta(name: 'apple-mobile-web-app-title', content: RedminePwa.short_name),
        tag.meta(name: 'apple-mobile-web-app-status-bar-style', content: 'default'),
        tag.link(rel: 'apple-touch-icon', href: RedminePwa::Icon.url(self, 'apple-180')),
        javascript_tag("window.RedminePwa = #{config.to_json};"),
        stylesheet_link_tag('pwa', plugin: :redmine_pwa),
        javascript_include_tag('pwa', 'pwa_photo', 'pwa_push', plugin: :redmine_pwa)
      ])
    end

    # Other plugins send a push notification through this hook, so they don't depend on this plugin:
    #   Redmine::Hook.call_hook(:pwa_push, user:, title:, body:, url:, tag:, ttl:)
    # Nothing happens for someone with no device turned on, or when this plugin isn't installed.
    def pwa_push(context = {})
      RedminePwa::Push.notify(context[:user], title: context[:title], body: context[:body], url: context[:url],
                                              tag: context[:tag], ttl: context[:ttl])
      nil
    end

    # My account: the devices that get notifications, and turning them on for this one
    render_on :view_my_account_preferences, partial: 'redmine_pwa/my_account_push'

    private

    # What pwa_push.js needs to turn notifications on (signed in only)
    def push_config(controller)
      return nil unless User.current.logged?

      {
        key: RedminePwa::Vapid.public_key,
        subscriptions: pwa_push_subscriptions_path,
        impersonating: controller&.session&.[](:true_user_id).present?
      }
    end

    public

    # The issue page: Take photo and Add files, for people who can add files to the issue
    render_on :view_issues_show_description_bottom, partial: 'redmine_pwa/issue_photos'
  end
end
