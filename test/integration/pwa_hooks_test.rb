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

# Other plugins add to the service worker and the app's long-press shortcuts through hooks
class PwaHooksTest < Redmine::IntegrationTest
  fixtures :users

  class AddsToThePwa < Redmine::Hook::Listener
    def pwa_service_worker_scripts(_context)
      ['/example/push.js?v=1', '/example/other.js']
    end

    def pwa_manifest_shortcuts(_context)
      [{ name: 'Example', url: '/example' }, { name: 'Up front', url: '/up-front', position: 2 }]
    end
  end

  def setup
    Redmine::Hook.add_listener(AddsToThePwa)
    Redmine::Hook.clear_listeners_instances
  end

  def teardown
    Redmine::Hook.class_variable_get(:@@listener_classes).delete(AddsToThePwa)
    Redmine::Hook.clear_listeners_instances
  end

  def test_service_worker_imports_scripts_from_hooks
    get '/service-worker.js'
    assert_response :success
    line = response.body.lines.find { |l| l.start_with?('importScripts(') }
    assert_includes line, '"/example/push.js?v=1", "/example/other.js"'
  end

  def test_manifest_adds_shortcuts_from_hooks
    get '/manifest.webmanifest'
    shortcut = JSON.parse(response.body)['shortcuts'].last
    assert_equal 'Example', shortcut['name']
    assert_equal '/example', shortcut['url']
    assert shortcut['icons'].present?
  end

  def test_manifest_shortcut_can_ask_for_a_position
    get '/manifest.webmanifest'
    urls = JSON.parse(response.body)['shortcuts'].pluck('url')
    # Ahead of Calendar, after My issues (other installed plugins may add theirs too)
    assert_equal '/issues/new', urls[0]
    assert urls.index('/up-front') < urls.index('/issues/calendar')
    assert urls.index('/up-front') >= 2
    assert_equal '/example', urls.last
  end

  def test_listener_removed_its_scripts_go
    teardown
    get '/service-worker.js'
    assert_not_includes response.body, '/example/'
  end

  def test_every_page_loads_the_photo_shrinker_with_the_settings
    with_settings plugin_redmine_pwa: { 'photo_max_edge' => '1600', 'photo_quality' => '75' } do
      get '/login'
    end
    assert_includes response.body, 'pwa_photo'
    assert_includes response.body, '"photo":{"maxEdge":1600,"quality":75}'
  end
end
