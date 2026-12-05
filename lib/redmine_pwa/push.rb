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
  # Web Push to someone's phones and browsers.
  #
  # Plugins that shouldn't depend on this one call the :pwa_push hook (see the README), which ends up in notify.
  # Plugins that build on it (redmine_chat) may call these directly, with their own payload for their own
  # service worker script.
  module Push
    # A plain notification: title, body, the page a tap opens, and a tag (a newer one with the same tag replaces
    # it). Sent in the background.
    def self.notify(user, title:, body: nil, url: nil, tag: nil)
      return unless user.is_a?(User) && user.active? && subscribed?(user)

      payload = { type: 'pwa', title: title.to_s.truncate(120), body: body.to_s.truncate(500), url: url.presence,
                  tag: "redmine-pwa-#{tag.presence || SecureRandom.hex(4)}" }
      PwaPushJob.perform_later(user.id, payload.to_json)
    end

    # Sends a payload (a Hash or JSON string) to every device of the user's now. Returns how many got it.
    def self.send_to(user, payload)
      payload = payload.to_json unless payload.is_a?(String)
      user.pwa_push_subscriptions.to_a.count { |subscription| deliver(subscription, payload) }
    end

    def self.subscribed?(user)
      user.pwa_push_subscriptions.exists?
    end

    # Sends one push. Devices the push service says are gone (uninstalled, signed out, notifications turned off)
    # are forgotten.
    def self.deliver(subscription, payload)
      WebPush.payload_send(message: payload, endpoint: subscription.endpoint, p256dh: subscription.p256dh,
                           auth: subscription.auth, vapid: Vapid.options, ttl: 1.day.to_i, urgency: 'high',
                           open_timeout: 5, read_timeout: 10)
      subscription.update_column(:last_used_at, Time.current)
      true
    rescue WebPush::ExpiredSubscription, WebPush::InvalidSubscription, WebPush::Unauthorized
      subscription.destroy
      false
    rescue WebPush::Error, SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError => e
      Rails.logger.warn("redmine_pwa: push to #{subscription.device_name} failed: #{e.class} #{e.message}")
      false
    end
  end
end
