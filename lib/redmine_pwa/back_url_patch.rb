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
  # Pages the service worker opens (tapping a notification) arrive with the worker's own URL as their Referer, and
  # browsers send it whatever Referrer-Policy the worker has. Without a back_url parameter, Redmine uses the Referer as
  # the place to return to, so signing in from such a page (password or OAuth) landed on /service-worker.js.
  module BackUrlPatch
    def back_url
      url = super
      return url unless params[:back_url].nil? && url.present?

      path = begin
        URI.parse(url).path
      rescue URI::InvalidURIError
        nil
      end
      path == pwa_service_worker_path ? nil : url
    end
  end
end
