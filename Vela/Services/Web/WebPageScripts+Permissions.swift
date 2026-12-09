//
//  WebPageScripts+Permissions.swift
//  Vela
//
//  The page-side half of the site-permission gate.
//
//  Camera, microphone and motion/orientation reach Vela through `WKUIDelegate`.
//  Location, clipboard reads and notifications do not: WebKit exposes no
//  per-site hook for them, so the only place a browser can ask is the page's
//  own API. This bridge wraps those APIs at document start, posts a question
//  to the host (carrying page URL and title), and defers to the platform
//  implementation or native notification delivery only after authorization.
//

import Foundation

extension WebPageScripts {
    public static let permissionBridge = """
    (function () {
      if (window.__velaPermissionBridgeInstalled === true) { return; }
      window.__velaPermissionBridgeInstalled = true;

    \(WebPageScripts.markNativeHelper)

      var pending = {};
      var sequence = 0;

      function handlerAvailable() {
        return !!(window.webkit && window.webkit.messageHandlers &&
                  window.webkit.messageHandlers.velaPermissionAsk);
      }

      function currentContext() {
        var href = '';
        var title = '';
        try { href = String(window.location && window.location.href || ''); } catch (_e) {}
        try { title = String(document && document.title || ''); } catch (_e) {}
        return { url: href, title: title };
      }

      function post(kind, extra, callback) {
        if (typeof extra === 'function') {
          callback = extra;
          extra = null;
        }
        if (!handlerAvailable()) { callback(true); return; }
        var id = 'perm-' + (++sequence) + '-' + Date.now();
        pending[id] = callback;
        var ctx = currentContext();
        var message = {
          id: id,
          kind: String(kind || ''),
          url: ctx.url,
          pageTitle: ctx.title
        };
        if (extra && typeof extra === 'object') {
          for (var key in extra) {
            if (Object.prototype.hasOwnProperty.call(extra, key)) {
              message[key] = extra[key];
            }
          }
        }
        try {
          window.webkit.messageHandlers.velaPermissionAsk.postMessage(message);
        } catch (error) {
          delete pending[id];
          callback(false);
        }
      }

      window.__velaPermissionResolve = function (id, allowed) {
        var callback = pending[id];
        if (!callback) { return; }
        delete pending[id];
        try { callback(!!allowed); } catch (error) {}
      };

      function deniedError(message) {
        try { return new DOMException(message || 'Permission denied', 'NotAllowedError'); }
        catch (error) {
          var fallback = new Error(message || 'Permission denied');
          fallback.name = 'NotAllowedError';
          return fallback;
        }
      }

      function positionError() {
        return { code: 1, message: 'Permission denied', PERMISSION_DENIED: 1,
                 POSITION_UNAVAILABLE: 2, TIMEOUT: 3 };
      }

      // Location.
      try {
        var geolocation = navigator.geolocation;
        if (geolocation) {
          var geoOwner = geolocation;
          try {
            var geoProto = Object.getPrototypeOf(geolocation);
            if (geoProto && geoProto !== Object.prototype) { geoOwner = geoProto; }
          } catch (error) {}
          var nativeGet = geoOwner.getCurrentPosition;
          var nativeWatch = geoOwner.watchPosition;
          var nativeClearWatch = geoOwner.clearWatch;
          var watches = {};
          var watchSequence = 0;

          if (typeof nativeGet === 'function') {
            velaInstall(geoOwner, 'getCurrentPosition', velaNative(function (success, failure, options) {
              post('location', function (allowed) {
                if (allowed) {
                  try { nativeGet.call(geolocation, success, failure, options); } catch (error) {}
                  return;
                }
                if (typeof failure === 'function') {
                  try { failure(positionError()); } catch (error) {}
                }
              });
            }, 'getCurrentPosition'));
          }

          if (typeof nativeWatch === 'function') {
            velaInstall(geoOwner, 'watchPosition', velaNative(function (success, failure, options) {
              var id = ++watchSequence;
              watches[id] = { alive: true, native: 0 };
              post('location', function (allowed) {
                var entry = watches[id];
                if (!entry || !entry.alive) { return; }
                if (!allowed) {
                  if (typeof failure === 'function') {
                    try { failure(positionError()); } catch (error) {}
                  }
                  return;
                }
                try {
                  entry.native = nativeWatch.call(geolocation, success, failure, options);
                } catch (error) {}
              });
              return id;
            }, 'watchPosition'));
          }

          if (typeof nativeClearWatch === 'function') {
            velaInstall(geoOwner, 'clearWatch', velaNative(function (id) {
              var entry = watches[id];
              if (!entry) { return; }
              entry.alive = false;
              if (entry.native) {
                try { nativeClearWatch.call(geolocation, entry.native); } catch (error) {}
              }
              delete watches[id];
            }, 'clearWatch'));
          }
        }
      } catch (error) {}

      // Clipboard reads.
      try {
        var clipboard = navigator.clipboard;
        if (clipboard) {
          var clipOwner = clipboard;
          try {
            var clipProto = Object.getPrototypeOf(clipboard);
            if (clipProto && clipProto !== Object.prototype) { clipOwner = clipProto; }
          } catch (error) {}
          var nativeReadText = clipOwner.readText;
          var nativeRead = clipOwner.read;
          if (typeof nativeReadText === 'function') {
            velaInstall(clipOwner, 'readText', velaNative(function () {
              var self = this;
              var args = arguments;
              return new Promise(function (resolve, reject) {
                post('clipboard', function (allowed) {
                  if (!allowed) { reject(deniedError()); return; }
                  try { resolve(nativeReadText.apply(self, args)); } catch (error) { reject(error); }
                });
              });
            }, 'readText'));
          }
          if (typeof nativeRead === 'function') {
            velaInstall(clipOwner, 'read', velaNative(function () {
              var self = this;
              var args = arguments;
              return new Promise(function (resolve, reject) {
                post('clipboard', function (allowed) {
                  if (!allowed) { reject(deniedError()); return; }
                  try { resolve(nativeRead.apply(self, args)); } catch (error) { reject(error); }
                });
              });
            }, 'read'));
          }
        }
      } catch (error) {}

      // Notifications: bridges both requestPermission and `new Notification(...)`
      // into iOS local notifications via UNUserNotificationCenter.
      try {
        var currentPermission = 'default';
        var NativeNotification = window.Notification;

        function VelaNotification(title, options) {
          this.title = String(title || '');
          this.body = options && options.body ? String(options.body) : '';
          this.tag = options && options.tag ? String(options.tag) : '';
          this.onclick = null;
          this.onerror = null;
          var self = this;
          post('notification', {
            action: 'deliver',
            title: this.title,
            body: this.body
          }, function (allowed) {
            if (!allowed && typeof self.onerror === 'function') {
              try { self.onerror(new Event('error')); } catch (_e) {}
            }
          });
        }

        VelaNotification.prototype.close = function () {};
        VelaNotification.prototype.addEventListener = function () {};
        VelaNotification.prototype.removeEventListener = function () {};

        var requestPerm = velaNative(function (callback) {
          return new Promise(function (resolve) {
            post('notification', { action: 'request' }, function (allowed) {
              var answer = allowed ? 'granted' : 'denied';
              currentPermission = answer;
              if (typeof callback === 'function') {
                try { callback(answer); } catch (error) {}
              }
              resolve(answer);
            });
          });
        }, 'requestPermission');

        if (NativeNotification) {
          try { currentPermission = NativeNotification.permission || 'default'; } catch (_e) {}
          velaInstall(NativeNotification, 'requestPermission', requestPerm);
          var WrappedNotification = velaNative(function (title, options) {
            return new VelaNotification(title, options);
          }, 'Notification');
          WrappedNotification.prototype = VelaNotification.prototype;
          WrappedNotification.requestPermission = requestPerm;
          try {
            Object.defineProperty(WrappedNotification, 'permission', {
              get: function () { return currentPermission; },
              configurable: true
            });
          } catch (_e) {}
          try {
            Object.defineProperty(window, 'Notification', {
              value: WrappedNotification,
              configurable: true,
              writable: true
            });
          } catch (_e) {}
        } else {
          VelaNotification.requestPermission = requestPerm;
          try {
            Object.defineProperty(VelaNotification, 'permission', {
              get: function () { return currentPermission; },
              configurable: true
            });
            Object.defineProperty(window, 'Notification', {
              value: VelaNotification,
              configurable: true,
              writable: true
            });
          } catch (_e) {}
        }
      } catch (error) {}
    })();
    """
}
