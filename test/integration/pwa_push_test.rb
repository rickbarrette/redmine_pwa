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
    Redmine::Hook.call_hook(:pwa_push, user: user, title: 'Timer', body: 'Still running', url: '/issues/1', tag: 'x')
    assert_enqueued_jobs 1, only: PwaPushJob
    payload = JSON.parse(enqueued_jobs.last['arguments'].last)
    assert_equal({ 'type' => 'pwa', 'title' => 'Timer', 'body' => 'Still running', 'url' => '/issues/1',
                   'tag' => 'redmine-pwa-x' }, payload)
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
