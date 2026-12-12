# Redmine PWA

Install Redmine on your phone like an app, add photos and files to issues from the phone, and share them to Redmine from other apps.

## Features

* **Install on your phone.** Android: **Install app** in the menu (or Chrome's own install prompt). iPhone: **Install app** shows how (Share › Add to Home Screen). Redmine then opens full screen from its own icon.
* **Back button** in the header when opened as an installed app, since installed apps have no browser buttons.
* **Status bar matches the header**, including with redmine_dark_mode.
* **Shortcuts** when you long-press the icon: New issue, My issues, Calendar, Log time.
* **Take photo / Add files on every issue** (for people who can add notes or edit the issue). Pick several, remove any, add an optional note, then add them all in one history entry. Works on iPhone and Android.
* **Photos are shrunk on the phone before they upload**: by default the longest side is at most 2048 px, saved as JPEG at 82% (a 12 MP photo of 4–6 MB becomes about 0.4 MB). Shrinking also drops the photo's location data. Other files upload as they are. Redmine's attachment size limit is checked before uploading.
* **Share to Redmine from other apps** (Android only; iPhones don't let web apps join the share menu, so use Take photo / Add files there). Photos, files, links and text shared to Redmine open **Add to an issue**: pick from issues assigned to you or ones you've recently updated, or search by issue number, subject or (with redmine_qbo) customer name.
* **Your own app icon**: upload a square PNG or JPEG (512×512 or larger) in the plugin's settings, and pick the background colour that fills around it where Android crops icons to a circle and behind see-through parts on iPhone. The settings page previews both. **Use the default icon** goes back to the plugin's own.
* **Push notifications** for every plugin (chat messages, timer warnings, ...). Turn them on per device under **Notifications** in **My account**, which also lists your devices to remove one. **Send a test notification** there sends one to all your devices that says how many seconds it took to arrive. iPhone: Redmine installed on the home screen, iOS 16.4+. A device notifies whoever last signed in on it; signing out stops it.
* **Offline page** when Redmine can't be reached.

Redmine's pages are never cached on the phone, so nothing one person saw is kept for the next (shared phones, redmine_impersonate). Things shared but not yet added to an issue are cleared on sign out.

## Requirements

* Redmine 7.0+
* The `web-push` gem (`bundle install`; building it needs OpenSSL headers, e.g. `libssl-dev` in a Docker image)
* HTTPS (browsers only install apps and run service workers over HTTPS)

## Installation

1. Clone into `plugins/redmine_pwa`.
2. `bundle install`, then `bundle exec rake redmine:plugins:migrate RAILS_ENV=production`, and restart Redmine.
3. Optional: Administration › Plugins › Redmine PWA plugin › Configure, to upload an app icon and set the name under it and the photo size and quality. Uploaded icons need ImageMagick on the server (Redmine's Docker image has it; Redmine uses it for thumbnails).

To stay signed in on the phone, turn on **Administration › Settings › Authentication › Autologin** so people can tick "Stay logged in".

## How it works

* `/manifest.webmanifest` and `/service-worker.js` are served at the site root (so the worker covers every page) and are public, even when Redmine requires login. Neither holds anything about the user.
* A share from another app is a POST to `/pwa/share`. The service worker catches it, keeps the files in the browser's cache, and opens `/pwa/share`, which hands them to the uploader.
* An uploaded icon is kept as `files/redmine_pwa/icon.png` (Redmine's attachments folder, so it survives upgrades). Each size (192 and 512 px, Android's maskable 512 px, iPhone's 180 px) is made from it the first time it's asked for, and served from `/pwa/icons/<size>.png?v=<version>`.
* **Push** uses Web Push with the server's own VAPID keys, made the first time they're needed and kept in `files/redmine_pwa/vapid.json`. **Back it up** with your other files: without it every device has to turn notifications on again (they do so by themselves on their next visit, as permission is already given). The push service in the middle (Google, Apple or Mozilla) only sees encrypted data. Devices register at `/pwa/push/subscriptions`; when the push service replaces a subscription, the service worker re-registers it at once by proving the old one's secret (no session needed). Signed-in pages check the device on every load, and an installed app that comes back from the background at most once an hour.
* **Every push is logged**, e.g. `[redmine_pwa] push redmine-chat-7 to user #2, 0.2s after it was due: Chrome on Android 184 ms`: how long it waited in the job queue, and how long each push service took to take it. A notification that's slow although these are small was held up between the push service and the phone (on Android, often battery saving for Chrome).
* Pushes go with high urgency. A `ttl` (seconds) makes the push service drop one it can't deliver in time, and the service worker drops one that arrives after it (`expires_at`), so a time-sensitive notice is never shown late.
* Files upload one at a time to `/issues/:id/pwa/uploads` (progress shows, and no request gets too big), then `/issues/:id/pwa/attach` adds them to the issue with the note. Redmine's own `/uploads.json` only accepts API keys, not the signed-in session.

## Hooks for other plugins

Other plugins add to the app through these, so their code stays in their own plugin. A listener returns one item or a list.

| Hook | Called from | Return |
|---|---|---|
| `:pwa_service_worker_scripts` | `/service-worker.js` | Script paths (same site) for the service worker to `importScripts`, e.g. a `push` handler. Add `?v=<version>` so phones pick up changes. |
| `:pwa_manifest_shortcuts` | `/manifest.webmanifest` | `{ name:, url: }` shortcuts added after the plugin's own, or `{ name:, url:, position: }` to put one in a place (0 is first). Android shows only the first three. The manifest is public and cached for an hour, so these are the same for everyone. |

A plugin that shouldn't depend on this one sends a push notification by calling a hook, which this plugin answers (nothing happens without it, or for someone with no device turned on):

```ruby
Redmine::Hook.call_hook(:pwa_push, user: user, title: 'Timer stops soon', body: '…', url: '/issues/1', tag: 'stopwatch-heads-up', ttl: 600)
```

A newer notification with the same `tag` replaces the older one; tapping it opens `url`; `ttl` (optional, seconds) drops it if it can't arrive in time. A plugin that builds on this one can call `RedminePwa::Push.notify(user, title:, body:, url:, tag:)` itself, or `RedminePwa::Push.send_to(user, payload, ttl:, due_at:)` with its own payload for its own service worker script (redmine_chat does). `RedminePwa::Push.subscribed?(user)` says whether anyone would get it. In the page, `RedminePwa.push` has `status()`, `enable()` (from a tap) and `onChange(fn)`.

The context holds `controller:` for building URLs.

Every page also gets `RedminePwa.shrinkPhoto(file)` (a Promise of the shrunk File, using the photo settings above) and `RedminePwa.shrink(file, maxEdge, quality)`.

## Staff guide

The Phone app pages in `doc/` are shown in the wiki's staff guide when [redmine_qbo](https://github.com/rickbarrette/redmine_qbo) (2026.12.1 or later) is installed: they register through its `:qbo_docs` hook, with the settings figures they mention through `:qbo_doc_values`. `doc/extends/chat/` adds a pointer to redmine_chat's Notifications page. Without redmine_qbo, nothing changes.

## Tests

```
bundle exec rake redmine:plugins:test NAME=redmine_pwa
```
