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
  # The server's Web Push identity (VAPID). Made once and kept in files/redmine_pwa/vapid.json: changing it would
  # stop every phone's notifications until each one turns them on again (pwa_push.js does that by itself on the
  # next visit, since permission is already given).
  module Vapid
    def self.file
      File.join(RedminePwa.storage_dir, 'vapid.json')
    end

    def self.keys
      @keys = nil if @keys_file != file
      @keys_file = file
      @keys ||= File.exist?(file) ? JSON.parse(File.read(file)) : create
    end

    def self.public_key
      keys['public_key']
    end

    def self.options
      { subject: "mailto:#{Setting.mail_from.to_s[/[^<\s]+@[^>\s]+/] || 'admin@example.com'}",
        public_key: keys['public_key'], private_key: keys['private_key'] }
    end

    def self.create
      key = WebPush.generate_key
      write('public_key' => key.public_key, 'private_key' => key.private_key) || JSON.parse(File.read(file))
    end

    # Takes over keys another plugin made earlier (e.g. redmine_chat, which sent push before this plugin did), so
    # devices already subscribed with them keep getting notifications. Only when this plugin has no keys yet.
    # Returns true when the keys were taken.
    def self.adopt(public_key:, private_key:)
      return false if public_key.blank? || private_key.blank?

      @keys = nil
      !!write('public_key' => public_key, 'private_key' => private_key)
    end

    # Writes the key file unless one exists (several processes may start at once). nil when it existed.
    def self.write(data)
      FileUtils.mkdir_p(RedminePwa.storage_dir)
      File.open(file, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(data.to_json) }
      data
    rescue Errno::EEXIST
      nil
    end
    private_class_method :write
  end
end
