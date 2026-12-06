// Push notifications on this device, for every plugin (redmine_chat's messages, stopwatch's timer warnings, ...).
//
// RedminePwa.push:
//   status()    Promise of "on", "off", "blocked", "ios" (iPhone: needs installing to the home screen first) or
//               "unsupported"
//   enable()    asks for permission and turns notifications on; call it from a tap (browsers only ask then)
//   onChange(f) f(status) after this device was turned on or checked
//
// Signed in with notifications already allowed: the device is checked on every page, so it notifies whoever is
// signed in now (shared phones) and is subscribed again if the server's keys changed. Signed out: the device stops
// getting notifications, so a shared phone doesn't keep notifying for whoever used it last.
(function () {
  'use strict';

  var config = window.RedminePwa || {};
  var push = config.push;
  var standalone = window.matchMedia('(display-mode: standalone)').matches || window.navigator.standalone === true;
  var ios = /iPad|iPhone|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  var listeners = [];
  // The endpoint this browser last registered, so the server can drop its row when the push service hands out a
  // new one (otherwise My account keeps listing the old one until a push to it fails)
  var STORED = 'redminePwaPushEndpoint';

  function stored(value) {
    try {
      if (value === undefined) return localStorage.getItem(STORED);
      if (value === null) localStorage.removeItem(STORED); else localStorage.setItem(STORED, value);
    } catch (e) { return null; }
  }

  function supported() {
    return 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window;
  }

  // pwa.js registers the service worker; wait for it (but not forever, e.g. on plain http)
  function registration() {
    if (!('serviceWorker' in navigator)) return Promise.resolve(null);
    return Promise.race([
      navigator.serviceWorker.ready,
      new Promise(function (resolve) { setTimeout(function () { resolve(null); }, 10000); })
    ]).catch(function () { return null; });
  }

  function keyBytes() {
    var base64 = push.key.replace(/-/g, '+').replace(/_/g, '/');
    base64 += '='.repeat((4 - base64.length % 4) % 4);
    var raw = atob(base64);
    var bytes = new Uint8Array(raw.length);
    for (var i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    return bytes;
  }

  function sameKey(buffer) {
    var a = new Uint8Array(buffer), b = keyBytes();
    if (a.length !== b.length) return false;
    for (var i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
    return true;
  }

  function csrfToken() {
    var meta = document.querySelector('meta[name="csrf-token"]');
    return meta ? meta.getAttribute('content') : '';
  }

  function status() {
    if (!push) return Promise.resolve('unsupported');
    if (!supported()) return Promise.resolve(ios && !standalone ? 'ios' : 'unsupported');
    if (Notification.permission === 'denied') return Promise.resolve('blocked');
    return registration().then(function (reg) {
      if (!reg) return 'unsupported';
      return reg.pushManager.getSubscription().then(function (sub) {
        return sub && Notification.permission === 'granted' ? 'on' : 'off';
      });
    }).catch(function () { return 'unsupported'; });
  }

  // Subscribes this device (again with the current key if the server's keys changed) and tells the server it
  // belongs to whoever is signed in
  function subscribe(reg) {
    var options = { userVisibleOnly: true, applicationServerKey: keyBytes() };
    return reg.pushManager.getSubscription().then(function (existing) {
      if (!existing) return reg.pushManager.subscribe(options);
      var key = existing.options && existing.options.applicationServerKey;
      if (key && !sameKey(key)) {
        return existing.unsubscribe().then(function () { return reg.pushManager.subscribe(options); });
      }
      return existing;
    }).then(function (sub) {
      if (push.impersonating) return sub;
      var previous = stored();
      return fetch(push.subscriptions, {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': csrfToken() },
        body: JSON.stringify({ subscription: sub.toJSON(), replaces: previous && previous !== sub.endpoint ? previous : null })
      }).then(function (r) {
        if (r.ok) stored(sub.endpoint);
        return sub;
      });
    });
  }

  function changed() {
    return status().then(function (s) {
      listeners.forEach(function (f) { try { f(s); } catch (e) {} });
      return s;
    });
  }

  function enable() {
    if (!push || !supported()) return status();
    return Notification.requestPermission().then(function (permission) {
      if (permission !== 'granted') return changed();
      return registration().then(function (reg) { return reg && subscribe(reg); }).then(changed);
    }).catch(function () { return changed(); });
  }

  function check() {
    if (!supported() || Notification.permission !== 'granted') return changed();
    return registration().then(function (reg) { return reg && subscribe(reg); }).then(changed, changed);
  }

  function signedOut() {
    if (!supported()) return;
    navigator.serviceWorker.getRegistrations().then(function (registrations) {
      registrations.forEach(function (reg) {
        reg.pushManager.getSubscription().then(function (sub) { if (sub) sub.unsubscribe(); }).catch(function () {});
      });
    }).catch(function () {});
    stored(null);
  }

  function sha256(text) {
    if (!window.crypto || !crypto.subtle) return Promise.resolve(null);
    return crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)).then(function (buffer) {
      return Array.prototype.map.call(new Uint8Array(buffer), function (b) { return ('0' + b.toString(16)).slice(-2); }).join('');
    });
  }

  // Labels the listed device that is this browser (several can share a name, e.g. Safari and a Dock app)
  function markThisDevice(container) {
    if (!supported()) return;
    registration().then(function (reg) {
      return reg && reg.pushManager.getSubscription();
    }).then(function (sub) {
      return sub ? sha256(sub.endpoint) : null;
    }).then(function (digest) {
      container.querySelectorAll('.pwa-push-device').forEach(function (row) {
        var label = row.querySelector('.pwa-push-this');
        if (label) label.hidden = !digest || row.getAttribute('data-digest') !== digest;
      });
    }).catch(function () {});
  }

  // My account's "Notifications on" row (redmine_pwa/_my_account_push.html.erb)
  function control(container) {
    var labels = JSON.parse(container.getAttribute('data-labels') || '{}');
    var button = container.querySelector('.pwa-push-enable');
    var note = container.querySelector('.pwa-push-state');
    function render(s) {
      if (button) button.hidden = s !== 'off';
      if (note) note.textContent = labels[s] || '';
      markThisDevice(container);
    }
    if (button) button.addEventListener('click', function (e) { e.preventDefault(); enable(); });
    // Send a test notification: shows how long one takes to reach each device
    var test = container.querySelector('.pwa-push-test');
    var result = container.querySelector('.pwa-push-test-result');
    if (test) test.addEventListener('click', function (e) {
      e.preventDefault();
      test.disabled = true;
      fetch(test.getAttribute('data-url'), {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'Accept': 'application/json', 'X-CSRF-Token': csrfToken() }
      }).then(function (r) { return r.json(); }).then(function (data) {
        if (result) result.textContent = data.message || (data.errors || []).join(' ');
      }).catch(function () {
        if (result) result.textContent = labels.testFailed || '';
      }).finally(function () { test.disabled = false; });
    });
    listeners.push(render);
    status().then(render);
  }

  window.RedminePwa = window.RedminePwa || {};
  window.RedminePwa.push = {
    status: status,
    enable: enable,
    onChange: function (f) { listeners.push(f); }
  };

  document.addEventListener('DOMContentLoaded', function () {
    if (!config.loggedIn) { signedOut(); return; }
    if (!push) return;
    document.querySelectorAll('.pwa-push-control').forEach(control);
    check();
    // An installed app that comes back from the background often isn't reloaded: check again then too (the push
    // service may have replaced the subscription), at most once an hour
    var checked = Date.now();
    document.addEventListener('visibilitychange', function () {
      if (document.visibilityState !== 'visible' || Date.now() - checked < 3600000) return;
      checked = Date.now();
      check();
    });
  });
})();
