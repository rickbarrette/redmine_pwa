#The MIT License (MIT)
#
#Copyright (c) 2026 rick barrette
#
#Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
#
#The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
#
#THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

require File.expand_path('../test_helper', __dir__)

# Push notifications: devices, the server key, the :pwa_push hook other plugins call, and delivery
class PwaPushTest < Redmine::IntegrationTest
  include ActiveJob::TestHelper
  fixtures :users, :email_addresses, :user_preferences, :roles, :members, :member_roles, :projects

  SUBSCRIPTION = { endpoint: 'https://push.example/device', keys: { p256dh: 'k', auth: 'a' } }.freeze

  def setup
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @dir = Dir.mktmpdir
    Attachment.stubs(:storage_path).returns(@dir)
    PwaPushSubscription.delete_all
  end

  def teardown
    ActiveJob::Base.queue_adapter = @old_adapter
    FileUtils.rm_rf(@dir)
  end

  def device(user, name = 'a')
    PwaPushSubscription.register(user, endpoint: "https://push.example/#{name}", p256dh: 'key', auth: 'auth')
  end

  def test_devices_register_and_move_to_whoever_signs_in
    log_user('jsmith', 'jsmith')
    post '/pwa/push/subscriptions', params: { subscription: SUBSCRIPTION }, as: :json
    assert_response :created
    reset!
    log_user('dlopper', 'foo')
    post '/pwa/push/subscriptions', params: { subscription: SUBSCRIPTION }, as: :json
    assert_equal [3], PwaPushSubscription.pluck(:user_id)
    delete '/pwa/push/subscriptions', params: { endpoint: SUBSCRIPTION[:endpoint] }, as: :json
    assert_equal 0, PwaPushSubscription.count
  end

  def test_registering_needs_a_login
    post '/pwa/push/subscriptions', params: { subscription: SUBSCRIPTION }, as: :json
    assert_includes [401, 403], response.status
    assert_equal 0, PwaPushSubscription.count
  end

  def test_only_https_push_services
    log_user('jsmith', 'jsmith')
    post '/pwa/push/subscriptions', params: { subscription: SUBSCRIPTION.merge(endpoint: 'http://evil.example/x') }, as: :json
    assert_response 422
  end

  def test_my_account_lists_devices_and_removes_one
    mine = device(User.find(2), 'mine')
    theirs = device(User.find(3), 'theirs')
    mine.update_column(:user_agent, 'Mozilla/5.0 (Linux; Android 14) Chrome/120')
    log_user('jsmith', 'jsmith')
    get '/my/account'
    assert_select 'fieldset.pwa-push-control', text: /Chrome on Android/
    assert_select 'fieldset.pwa-push-control button.pwa-push-enable'
    delete "/pwa/push/subscriptions/#{theirs.id}"
    assert PwaPushSubscription.exists?(theirs.id), "someone else's device stays"
    delete "/pwa/push/subscriptions/#{mine.id}"
    assert_redirected_to '/my/account'
    assert_not PwaPushSubscription.exists?(mine.id)
  end

  def test_pages_give_the_key_to_signed_in_people_only
    get '/login'
    assert_includes response.body, '"push":null'
    log_user('jsmith', 'jsmith')
    get '/projects'
    assert_includes response.body, %("key":"#{RedminePwa::Vapid.public_key}")
    assert_includes response.body, 'pwa_push'
  end

  def test_the_key_is_made_once_and_kept
    key = RedminePwa::Vapid.public_key
    assert File.exist?(RedminePwa::Vapid.file)
    assert_equal key, RedminePwa::Vapid.public_key
    assert_not RedminePwa::Vapid.adopt(public_key: 'other', private_key: 'other'), 'an existing key is never replaced'
    assert_equal key, RedminePwa::Vapid.public_key
  end

  def test_service_worker_shows_notifications_and_renews_subscriptions
    get '/service-worker.js'
    assert_includes response.body, 'showNotification'
    assert_includes response.body, 'pushsubscriptionchange'
    assert_includes response.body, '"/pwa/push/subscriptions/renew"'
  end

  def test_service_worker_moves_a_device_to_its_new_subscription_without_a_login
    old = device(User.find(3), 'old')
    post '/pwa/push/subscriptions/renew', as: :json,
         params: { old_subscription: { endpoint: old.endpoint, keys: { auth: 'auth' } },
                   subscription: { endpoint: 'https://push.example/new', keys: { p256dh: 'k2', auth: 'a2' } } }
    assert_response :no_content
    assert_equal 'https://push.example/new', old.reload.endpoint
  end

  def test_renewal_needs_the_old_auth_secret
    old = device(User.find(3), 'old')
    post '/pwa/push/subscriptions/renew', as: :json,
         params: { old_subscription: { endpoint: old.endpoint, keys: { auth: 'guess' } },
                   subscription: { endpoint: 'https://push.example/new', keys: { p256dh: 'k2', auth: 'a2' } } }
    assert_response :not_found
    assert_equal 'https://push.example/old', old.reload.endpoint
  end

  def test_the_hook_queues_a_notification_for_people_with_a_device
    user = User.find(2)
    Redmine::Hook.call_hook(:pwa_push, user: user, title: 'Timer', body: 'Still running', url: '/issues/1', tag: 'x')
    assert_no_enqueued_jobs only: PwaPushJob
    device(user)
    Redmine::Hook.call_hook(:pwa_push, user: user, title: 'Timer', body: 'Still running', url: '/issues/1', tag: 'x',
                                       ttl: 600)
    assert_enqueued_jobs 1, only: PwaPushJob
    _user_id, json, ttl = enqueued_jobs.last['arguments']
    payload = JSON.parse(json)
    assert_equal({ 'type' => 'pwa', 'title' => 'Timer', 'body' => 'Still running', 'url' => '/issues/1',
                   'tag' => 'redmine-pwa-x' }, payload.slice('type', 'title', 'body', 'url', 'tag'))
    assert_in_delta Time.now.to_f * 1000, payload['sent_at'], 5000
    assert_equal payload['sent_at'] + 600_000, payload['expires_at'], 'dropped by the phone if it arrives too late'
    assert_equal 600, ttl
  end

  def test_the_push_service_is_told_how_long_to_keep_it
    user = User.find(2)
    device(user)
    WebPush.expects(:payload_send).with { |args| args[:ttl] == 600 && args[:urgency] == 'high' }.returns(true)
    RedminePwa::Push.send_to(user, { type: 'pwa' }, ttl: 600)
    WebPush.expects(:payload_send).with { |args| args[:ttl] == 1.day.to_i }.returns(true)
    RedminePwa::Push.send_to(user, { type: 'pwa' })
  end

  def test_each_push_is_logged_with_its_delay_and_each_device
    user = User.find(2)
    device(user).update_column(:user_agent, 'Mozilla/5.0 (Linux; Android 14) Chrome/120')
    WebPush.stubs(:payload_send).returns(true)
    lines = []
    Rails.logger.stubs(:info).with { |line| lines << line if line.to_s.start_with?('[redmine_pwa]'); true }
    RedminePwa::Push.send_to(user, { type: 'pwa', tag: 'redmine-pwa-t' }, due_at: 3.seconds.ago)
    assert_match(/\A\[redmine_pwa\] push redmine-pwa-t to user #2, 3\.\ds after it was due: Chrome on Android \d+ ms\z/, lines.last)
  end

  def test_a_gone_device_is_logged_with_its_time_too
    user = User.find(2)
    device(user)
    WebPush.stubs(:payload_send).raises(WebPush::ExpiredSubscription.new(stub(body: '', inspect: 'gone'), 'push.example'))
    lines = []
    Rails.logger.stubs(:warn).with { |line| lines << line if line.to_s.start_with?('[redmine_pwa]'); true }
    RedminePwa::Push.send_to(user, { type: 'pwa', tag: 'redmine-pwa-t' })
    assert_match(/: push\.example gone, removed \(\d+ ms\)\z/, lines.last)
  end

  def test_a_browser_with_a_new_subscription_drops_its_old_row
    old = device(User.find(2), 'old')
    someone_elses = device(User.find(3), 'theirs')
    log_user('jsmith', 'jsmith')
    post '/pwa/push/subscriptions', params: { subscription: SUBSCRIPTION, replaces: old.endpoint }, as: :json
    assert_response :created
    assert_not PwaPushSubscription.exists?(old.id)
    post '/pwa/push/subscriptions', params: { subscription: SUBSCRIPTION, replaces: someone_elses.endpoint }, as: :json
    assert PwaPushSubscription.exists?(someone_elses.id), "only your own rows go"
    post '/pwa/push/subscriptions', params: { subscription: SUBSCRIPTION, replaces: SUBSCRIPTION[:endpoint] }, as: :json
    assert_equal 1, User.find(2).pwa_push_subscriptions.count, 'the same endpoint stays'
  end

  def test_checking_in_updates_seen_at_most_hourly
    subscription = device(User.find(2))
    subscription.update_column(:updated_at, 30.minutes.ago)
    assert_no_changes(-> { subscription.reload.updated_at }) { device(User.find(2)) }
    subscription.update_column(:updated_at, 2.hours.ago)
    device(User.find(2))
    assert_operator subscription.reload.updated_at, :>, 1.minute.ago
  end

  def test_my_account_tells_devices_with_the_same_name_apart
    subscription = device(User.find(2))
    subscription.update_columns(last_used_at: 3.hours.ago)
    log_user('jsmith', 'jsmith')
    get '/my/account'
    assert_select ".pwa-push-device[data-digest='#{subscription.endpoint_digest}']" do
      assert_select '.pwa-push-this[hidden]'
      assert_select 'small', text: /#{subscription.short_id}, added .*, seen .* ago, last notified about 3 hours ago/
    end
  end

  def test_a_test_notification_goes_to_your_devices_and_says_how_long_it_took
    log_user('jsmith', 'jsmith')
    post '/pwa/push/test', as: :json
    assert_response 422
    assert_no_enqueued_jobs only: PwaPushJob
    device(User.find(2))
    get '/my/account'
    assert_select 'button.pwa-push-test[data-url="/pwa/push/test"]'
    post '/pwa/push/test', as: :json
    assert_response :success
    assert_match(/Sent to 1 device/, response.parsed_body['message'])
    payload = JSON.parse(enqueued_jobs.last['arguments'][1])
    assert_equal 'Test notification', payload['title']
    assert payload['timing']
  end

  def test_service_worker_drops_late_ones_and_can_say_how_long_one_took
    get '/service-worker.js'
    assert_includes response.body, 'data.expires_at && now > data.expires_at'
    assert_includes response.body, 'seconds after it was sent'
  end

  def test_delivery_goes_to_each_device_and_forgets_gone_ones
    user = User.find(2)
    ok = device(user, 'ok')
    gone = device(user, 'gone')
    sent = []
    WebPush.stubs(:payload_send).with do |args|
      sent << args[:endpoint]
      raise WebPush::ExpiredSubscription.new(stub(body: '', inspect: 'gone'), 'push.example') if args[:endpoint] == gone.endpoint

      true
    end
    assert_equal 1, RedminePwa::Push.send_to(user, { type: 'pwa', title: 'Hi' })
    assert_equal 2, sent.size
    assert PwaPushSubscription.exists?(ok.id)
    assert_not PwaPushSubscription.exists?(gone.id)
    assert ok.reload.last_used_at
  end
end
