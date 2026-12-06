#The MIT License (MIT)
#
#Copyright (c) 2026 rick barrette
#
#Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
#
#The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
#
#THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

# Phones and browsers that get push notifications (pwa_push.js turns them on and keeps them pointing at whoever is
# signed in; My account lists them)
class PwaPushSubscriptionsController < ApplicationController
  before_action :require_login

  # This device turned notifications on (or is checking in): it now notifies whoever is signed in. Skipped while
  # an admin is signed in as someone else (redmine_impersonate), so their own device keeps notifying them.
  def create
    return head :no_content if session[:true_user_id].present?

    sub = params.require(:subscription)
    subscription = PwaPushSubscription.register(User.current, endpoint: sub[:endpoint].to_s,
                                                              p256dh: sub.dig(:keys, :p256dh).to_s,
                                                              auth: sub.dig(:keys, :auth).to_s,
                                                              user_agent: request.user_agent,
                                                              replaces: params[:replaces].presence&.to_s)
    return render_errors(subscription.errors.full_messages) unless subscription.persisted?

    render json: { id: subscription.id }, status: :created
  end

  # This device turned notifications off
  def destroy
    User.current.pwa_push_subscriptions.where(endpoint_digest: PwaPushSubscription.digest(params[:endpoint])).delete_all
    head :no_content
  end

  # My account's "Send a test notification": to all of this person's devices, saying how long it took to arrive
  def test
    count = User.current.pwa_push_subscriptions.count
    return render_errors([l(:text_pwa_push_test_no_devices)]) if count.zero?

    RedminePwa::Push.notify(User.current, title: l(:label_pwa_push_test_title),
                                          body: l(:text_pwa_push_test_body, time: User.current.convert_time_to_user_timezone(Time.now).strftime('%H:%M:%S')),
                                          url: my_account_path, tag: "test-#{SecureRandom.hex(3)}", timing: true)
    render json: { message: l(:text_pwa_push_test_sent, count: count) }
  end

  # From My account's list
  def remove
    User.current.pwa_push_subscriptions.where(id: params[:id]).delete_all
    respond_to do |format|
      format.html { redirect_to my_account_path }
      format.json { head :no_content }
    end
  end

  private

  def render_errors(messages)
    render json: { errors: Array(messages) }, status: :unprocessable_content
  end
end
