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
  #
  # Every push is logged with how long it waited in the job queue and how long each push service took to take
  # it, so a slow notification can be traced to the server or to the phone.
  module Push
    # A plain notification: title, body, the page a tap opens, and a tag (a newer one with the same tag replaces
    # it). Sent in the background.
    # ttl:    seconds after which a notification that hasn't reached the device is dropped instead of shown late
    #         (e.g. "your timer stops in 15 minutes"); nil keeps it a day.
    # timing: the notification says how long it took to arrive (the test notification)
    def self.notify(user, title:, body: nil, url: nil, tag: nil, ttl: nil, timing: false)
      return unless user.is_a?(User) && user.active? && subscribed?(user)

      now = (Time.now.to_f * 1000).round
      payload = { type: 'pwa', title: title.to_s.truncate(120), body: body.to_s.truncate(500), url: url.presence,
                  tag: "redmine-pwa-#{tag.presence || SecureRandom.hex(4)}", sent_at: now }
      payload[:expires_at] = now + (ttl.to_i * 1000) if ttl
      payload[:timing] = true if timing
      PwaPushJob.perform_later(user.id, payload.to_json, ttl&.to_i)
    end

    # Sends a payload (a Hash or JSON string) to every device of the user's now. Returns how many got it.
    # due_at: when the push was meant to go (the job's enqueue or scheduled time), for the log.
    def self.send_to(user, payload, ttl: nil, due_at: nil)
      payload = payload.to_json unless payload.is_a?(String)
      results = user.pwa_push_subscriptions.to_a.map { |subscription| deliver(subscription, payload, ttl: ttl) }
      log(user, payload, due_at, results)
      results.count { |r| r[:ok] }
    end

    def self.subscribed?(user)
      user.pwa_push_subscriptions.exists?
    end

    # Sends one push. Devices the push service says are gone (uninstalled, signed out, notifications turned off)
    # are forgotten. Returns { ok:, device:, ms:, note: }.
    def self.deliver(subscription, payload, ttl: nil)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = { ok: false, device: subscription.device_name }
      WebPush.payload_send(message: payload, endpoint: subscription.endpoint, p256dh: subscription.p256dh,
                           auth: subscription.auth, vapid: Vapid.options, ttl: (ttl || 1.day).to_i,
                           urgency: 'high', open_timeout: 5, read_timeout: 10)
      subscription.update_column(:last_used_at, Time.current)
      result[:ok] = true
      result
    rescue WebPush::ExpiredSubscription, WebPush::InvalidSubscription, WebPush::Unauthorized
      subscription.destroy
      result.merge!(note: 'gone, removed')
    rescue WebPush::Error, SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError => e
      result.merge!(note: "failed: #{e.class} #{e.message.to_s.truncate(120)}")
    ensure
      result[:ms] = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round if result
    end

    # One line per push, e.g.
    #   [redmine_pwa] push redmine-chat-7 to user #2, 0.2s after it was due: Chrome on Android 184 ms
    def self.log(user, payload, due_at, results)
      tag = (JSON.parse(payload)['tag'] rescue nil) || 'untagged'
      waited = due_at ? format(', %.1fs after it was due', Time.current - due_at.to_time) : ''
      devices = results.map { |r| "#{r[:device]} #{r[:ok] ? "#{r[:ms]} ms" : "#{r[:note]} (#{r[:ms]} ms)"}" }
      line = "[redmine_pwa] push #{tag} to user ##{user.id}#{waited}: #{devices.presence&.join(', ') || 'no devices'}"
      results.all? { |r| r[:ok] } ? Rails.logger.info(line) : Rails.logger.warn(line)
    end
    private_class_method :log
  end
end
