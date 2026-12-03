//
//  UserScriptInjector.swift
//  Vela
//
//  Builds the `WKUserScript` objects that run installed user scripts.
//
//  The hard part is that `GM_getValue` is synchronous in the userscript API
//  while `WKScriptMessageHandler` is asynchronous. The solution — the one every
//  iOS userscript manager arrives at — is to snapshot the whole value store into
//  the page at document start, read from that snapshot, and write changes back
//  through the message bridge. A script that sets a value and reads it back in
//  the same tick therefore sees its own write, which is the behaviour scripts
//  actually depend on.
//
//  Asynchronous grants — GM_xmlhttpRequest, GM_fetch, GM_cookie, GM_openInTab,
//  GM_download and the per-tab store — keep a resolver in
//  `window.__velaUserScriptBridge.resolvers`, keyed by script and request id.
//  The host evaluates `__velaUserScriptBridge.resolve(scriptId, requestId,
//  payload)` when the native side has an answer. The bridge is shared by every
//  script on the page; each script gets its own resolver table.
//

import Foundation
import WebKit

public enum UserScriptInjector {
    /// The message-handler name the injected bridge posts to.
    public static let messageHandlerName = "velaUserScript"

    /// The names a script may use to reach the page's real `window`, and the
    /// object the bridge hangs itself off.
    public static let bridgeGlobalName = "__velaUserScriptBridge"

    static func hasCompleteDependencies(_ script: InstalledUserScriptState) -> Bool {
        script.requireSources.count == script.requireUrls.count
            && !script.requireSources.contains("")
            && script.resources.count == script.resourceDeclarations.count
    }

    /// Builds the `WKUserScript` set for one navigation.
    ///
    /// - Parameter valuesByScriptId: the GM_ store snapshot per script id.
    /// - Parameter tabId: the tab the page belongs to, used by the per-tab
    ///   `GM_getTab` / `GM_saveTab` store.
    /// - Returns: scripts ready to attach to a `WKUserContentController`, plus a
    ///   summary of what was injected.
    public static func makeUserScripts(
        for scripts: [InstalledUserScriptState],
        url: URL,
        valuesByScriptId: [String: [String: String]],
        tabId: String = "",
        worldsByScriptId: [String: String] = [:],
        revisionsByScriptId: [String: Int] = [:],
        requiresNativeAuthorization: Bool = false
    ) -> (scripts: [WKUserScript], summary: UserScriptInjectionSummary) {
        var built: [WKUserScript] = []
        let failed: [String] = []

        for script in scripts {
            guard hasCompleteDependencies(script) else { continue }

            let values = valuesByScriptId[script.id] ?? [:]
            let source = requiresNativeAuthorization ? "" : bootstrapSource(
                for: script,
                valuesJSON: encodeValues(values),
                tabExpression: jsonString(tabId),
                worldExpression: jsonString(worldsByScriptId[script.id] ?? "org.vela.script.\(script.id)"),
                revisionExpression: String(revisionsByScriptId[script.id] ?? 0)
            ) + "();"

            let injectionTime: WKUserScriptInjectionTime =
                script.runAt == .documentStart ? .atDocumentStart : .atDocumentEnd

            // A `@noframes` script runs in the top frame only. WebKit decides
            // this per frame, so the flag is passed as a comment the bootstrap
            // checks against `window.top`.
            let ungated = script.noframes
                ? "if (window.top === window) {\n\(source)\n}"
                : source
            let wrapper = requiresNativeAuthorization ? """
            (function () {
              if (window.__velaDocument) return;
              window.__velaDocument = typeof crypto.randomUUID === 'function' ? crypto.randomUUID() : '10000000-1000-4000-8000-100000000000'.replace(/[018]/g, function(c) { return (Number(c) ^ crypto.getRandomValues(new Uint8Array(1))[0] & 15 >> Number(c) / 4).toString(16); });
              window.webkit.messageHandlers.velaUserScript.postMessage({type:'authorize', scriptId:\(jsonString(script.id)), documentToken:window.__velaDocument});
            })();
            """ : ungated

            built.append(
                WKUserScript(
                    source: wrapper,
                    injectionTime: injectionTime,
                    // Subframe execution is paused until per-frame matching and
                    // document identity can be enforced before injection.
                    forMainFrameOnly: script.noframes,
                    in: WKContentWorld.world(name: worldsByScriptId[script.id] ?? "org.vela.script.\(script.id)")
                )
            )
        }

        let summary = UserScriptInjectionSummary(
            injectedScriptCount: built.count,
            failedScriptNames: failed,
            url: url.absoluteString,
            skipReason: ""
        )
        return (built, summary)
    }

    /// The value snapshot the injected `GM_info` reports.
    private static func encodeValues(_ values: [String: String]) -> String {
        // Values are stored as JSON strings; the snapshot re-parses them so the
        // page receives real objects rather than double-encoded strings.
        var decoded: [String: Any] = [:]
        for (key, raw) in values {
            if let data = raw.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) {
                decoded[key] = object
            } else {
                decoded[key] = raw
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: decoded, options: [.fragmentsAllowed]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    static func preparedSource(for script: InstalledUserScriptState) -> String {
        bootstrapSource(for: script, valuesJSON: "velaInitialValues",
                        tabExpression: "velaTab", worldExpression: "velaWorld",
                        revisionExpression: "velaRevision")
    }

    static func authorizedSource(_ source: String, token: String, tabId: String, world: String,
                                 values: [String: String], revision: Int) -> String {
        """
        if (window.__velaDocument === \(jsonString(token)) && !window.__velaStarted) {
          window.__velaStarted = true;
          \(source)(\(encodeValues(values)), \(revision), \(jsonString(tabId)), \(jsonString(world)));
        }
        """
    }

    /// Builds the GM bridge function, optionally with a snapshot supplied by the caller.
    private static func bootstrapSource(
        for script: InstalledUserScriptState,
        valuesJSON: String,
        tabExpression: String,
        worldExpression: String,
        revisionExpression: String
    ) -> String {
        let supportedGrants = script.grants
            .filter { $0.isSupportedByVela && $0 != .none }
            .map(\.rawValue)
        let grantsJSON = jsonObject(supportedGrants)

        let resourcesJSON = jsonObject(
            script.resources.reduce(into: [String: String]()) { map, resource in
                map[resource.name] = resource.text
            }
        )
        let resourceURLsJSON = jsonObject(
            script.resources.reduce(into: [String: String]()) { map, resource in
                if let base64 = resource.contentBase64, !base64.isEmpty {
                    map[resource.name] = "data:\(resource.mimeType);base64,\(base64)"
                } else {
                    let mime = resource.mimeType.isEmpty ? "text/plain" : resource.mimeType
                    let base64 = Data(resource.text.utf8).base64EncodedString()
                    map[resource.name] = "data:\(mime);base64,\(base64)"
                }
            }
        )
        let requireURLsJSON = jsonObject(script.requireUrls)
        let requiresBlock = script.requireSources.enumerated().map { index, source in
            """
            velaExecutionPhase = '依赖 \(index + 1)';
            \(source)
            ;
            """
        }.joined(separator: "\n")

        return """
        (function (velaInitialValues, velaRevision, velaTab, velaWorld) {
          var SCRIPT_ID = \(jsonString(script.id));
          var WORLD_NAME = \(worldExpression);
          var TAB_ID = \(tabExpression);
          var SCRIPT_NAME = \(jsonString(script.displayName));
          var SCRIPT_VERSION = \(jsonString(script.version));
          var SCRIPT_NAMESPACE = \(jsonString(script.namespace));
          var SCRIPT_DESCRIPTION = \(jsonString(script.description));
          var SCRIPT_UPDATE_URL = \(jsonString(script.updateUrl));
          var SCRIPT_DOWNLOAD_URL = \(jsonString(script.downloadUrl));
          var SCRIPT_RUN_AT = \(jsonString(script.runAt.rawValue));
          var GRANTS = \(grantsJSON);
          var RESOURCES = \(resourcesJSON);
          var RESOURCE_URLS = \(resourceURLsJSON);
          var REQUIRE_URLS = \(requireURLsJSON);
          // Only a script that asked for `@grant window.onurlchange` has any
          // use for a wrapped history, and patching the page's own
          // `pushState`/`replaceState` for every userscript page is a change
          // to the page's environment nobody requested. Scripts that did not
          // ask leave the page's history untouched.
          var WATCH_URL_CHANGE = \(script.grants.contains(.windowOnUrlChange) ? "true" : "false");

          var valueStore = \(valuesJSON);
          var snapshotRevision = \(revisionExpression);
          var keyRevisions = {};
          var valueListeners = {};

          // Every script on the page shares this object. Each script has its
          // own resolver table, so an answer is delivered to the script that
          // asked even when several scripts use GM_xmlhttpRequest at once.
          window.\(bridgeGlobalName) = window.\(bridgeGlobalName) || {};
          var bridge = window.\(bridgeGlobalName);
          bridge.resolvers = bridge.resolvers || {};
          bridge.resolvers[SCRIPT_ID] = bridge.resolvers[SCRIPT_ID] || {};
          // Progress handlers live beside the resolvers, keyed the same way.
          // A streaming request reports its body while it is still arriving;
          // the resolver only fires once, at the end.
          bridge.progressHandlers = bridge.progressHandlers || {};
          bridge.progressHandlers[SCRIPT_ID] = bridge.progressHandlers[SCRIPT_ID] || {};
          bridge.menuCommands = bridge.menuCommands || {};
          if (typeof bridge.resolve !== 'function') {
            bridge.resolve = function (scriptId, requestId, payload) {
              var table = bridge.resolvers[scriptId] || {};
              var resolver = table[requestId];
              if (!resolver) { return; }
              delete table[requestId];
              var progressTable = bridge.progressHandlers[scriptId] || {};
              delete progressTable[requestId];
              try {
                resolver(payload || {});
              } catch (_error) {
              }
            };
          }
          if (typeof bridge.reportProgress !== 'function') {
            bridge.reportProgress = function (scriptId, requestId, payload) {
              var table = bridge.progressHandlers[scriptId] || {};
              var handler = table[requestId];
              if (!handler) { return; }
              try {
                handler(payload || {});
              } catch (_error) {
              }
            };
          }

          function newRequestId(prefix) {
            return WORLD_NAME + '|' + (window.__velaDocument || 'standalone') + '|' + prefix + '-' + Date.now().toString(36) + '-' +
              Math.random().toString(36).slice(2);
          }

          function expectResolution(requestId, resolver) {
            bridge.resolvers[SCRIPT_ID][requestId] = resolver;
          }

          function post(message) {
            message.documentToken = window.__velaDocument;
            Object.keys(message).forEach(function (key) {
              if (typeof message[key] === 'undefined') { delete message[key]; }
            });
            try {
              if (window.webkit && window.webkit.messageHandlers &&
                  window.webkit.messageHandlers.\(messageHandlerName)) {
                window.webkit.messageHandlers.\(messageHandlerName).postMessage(message);
                return true;
              }
            } catch (_error) {
            }
            return false;
          }

          function notifyListeners(key, oldValue, newValue, remote) {
            var listeners = valueListeners[key] || [];
            for (var i = 0; i < listeners.length; i++) {
              try {
                listeners[i](key, oldValue, newValue, !!remote);
              } catch (_error) {
              }
            }
          }

          function parseStoredValue(raw, fallback) {
            if (typeof raw === 'undefined' || raw === null) { return fallback; }
            if (typeof raw !== 'string') { return raw; }
            try {
              return JSON.parse(raw);
            } catch (_error) {
              return raw;
            }
          }

          bridge.applyValue = function (key, raw, removed, reset, revision, remote) {
            revision = Number(revision || 0);
            if (reset) {
              if (revision <= snapshotRevision) { return; }
              Object.keys(valueStore).forEach(function (name) { bridge.applyValue(name, '', true, false, revision, remote); });
              snapshotRevision = revision;
              return;
            }
            if (revision <= (Math.max(keyRevisions[key] || 0, snapshotRevision))) { return; }
            keyRevisions[key] = revision;
            var oldValue = parseStoredValue(valueStore[key], undefined);
            if (removed) { delete valueStore[key]; } else { valueStore[key] = raw; }
            var newValue = removed ? undefined : parseStoredValue(raw, undefined);
            if (JSON.stringify(oldValue) !== JSON.stringify(newValue)) { notifyListeners(key, oldValue, newValue, remote); }
          };

          function asyncReadValues(type, key) {
            return new Promise(function (resolve, reject) {
              var requestId = newRequestId('value-read');
              expectResolution(requestId, function (payload) {
                if (payload.error) { reject(new Error(payload.error)); return; }
                if (type === 'listValues') { resolve(payload.keys || []); return; }
                var values = payload.values || {};
                var names = type === 'getValue' ? [key] : Array.from(new Set(Object.keys(valueStore).concat(Object.keys(values))));
                names.forEach(function (name) {
                  bridge.applyValue(name, values[name], !Object.prototype.hasOwnProperty.call(values, name), false, payload.revision, true);
                });
                if (type !== 'getValue') { snapshotRevision = Math.max(snapshotRevision, Number(payload.revision || 0)); }
                resolve(values);
              });
              if (!post({ type: type, scriptId: SCRIPT_ID, requestId: requestId, key: key })) {
                delete bridge.resolvers[SCRIPT_ID][requestId]; reject(new Error('GM storage bridge unavailable'));
              }
            });
          }

          function asyncWriteValue(type, key, value, optimistic) {
            return new Promise(function (resolve, reject) {
              var encoded;
              try { encoded = JSON.stringify(value); } catch (error) { reject(error); return; }
              if (type === 'setValue' && typeof encoded !== 'string') { reject(new TypeError('GM value is not JSON serializable')); return; }
              var requestId = newRequestId('value');
              key = String(key);
              var oldRaw = valueStore[key];
              var oldRevision = Math.max(keyRevisions[key] || 0, snapshotRevision);
              var oldValue = parseStoredValue(oldRaw, undefined);
              if (optimistic) {
                if (type === 'deleteValue') { delete valueStore[key]; } else { valueStore[key] = encoded; }
                notifyListeners(key, oldValue, type === 'deleteValue' ? undefined : value, false);
              }
              expectResolution(requestId, function (payload) {
                if (payload.error) {
                  if (optimistic && (Math.max(keyRevisions[key] || 0, snapshotRevision)) === oldRevision && (type === 'deleteValue' ? typeof valueStore[key] === 'undefined' : valueStore[key] === encoded)) {
                    if (typeof oldRaw === 'undefined') { delete valueStore[key]; } else { valueStore[key] = oldRaw; }
                  }
                  reject(new Error(payload.error)); return;
                }
                bridge.applyValue(key, encoded, type === 'deleteValue', false, payload.revision, false);
                resolve();
              });
              if (!post({ type: type, scriptId: SCRIPT_ID, requestId: requestId, key: key, value: encoded })) {
                delete bridge.resolvers[SCRIPT_ID][requestId]; reject(new Error('GM storage bridge unavailable'));
              }
            });
          }

          function parseResponseHeaders(raw) {
            var result = {};
            var lines = String(raw || '').split(/\\r?\\n/);
            for (var i = 0; i < lines.length; i++) {
              var line = lines[i];
              if (!line) { continue; }
              var separator = line.indexOf(':');
              if (separator <= 0) { continue; }
              result[line.slice(0, separator).trim()] = line.slice(separator + 1).trim();
            }
            return result;
          }

          function bytesFromBase64(base64) {
            try {
              var binary = atob(base64 || '');
              var bytes = new Uint8Array(binary.length);
              for (var i = 0; i < binary.length; i++) {
                bytes[i] = binary.charCodeAt(i);
              }
              return bytes;
            } catch (_error) {
              return new Uint8Array(0);
            }
          }

          function responseValue(details, payload) {
            var type = details.responseType || '';
            var text = payload.responseText || '';
            var bytes = payload.responseBase64 ? bytesFromBase64(payload.responseBase64) : null;
            if (type === 'arraybuffer') {
              var buffer = bytes
                ? bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength)
                : new ArrayBuffer(0);
              return { response: buffer, responseText: '' };
            }
            if (type === 'blob') {
              return {
                response: new Blob([bytes || new Uint8Array(0)], { type: payload.mimeType || '' }),
                responseText: ''
              };
            }
            if (type === 'json') {
              try {
                return { response: JSON.parse(text), responseText: text };
              } catch (_error) {
                return { response: null, responseText: text };
              }
            }
            if (type === 'document') {
              try {
                return {
                  response: new DOMParser().parseFromString(text, payload.mimeType || 'text/html'),
                  responseText: text
                };
              } catch (_error) {
                return { response: null, responseText: text };
              }
            }
            return { response: text, responseText: text };
          }

          var api = {};

          api.GM_info = {
            script: {
              name: SCRIPT_NAME,
              namespace: SCRIPT_NAMESPACE,
              version: SCRIPT_VERSION,
              description: SCRIPT_DESCRIPTION,
              matches: \(jsonString(script.matches.joined(separator: ","))).split(',').filter(Boolean),
              grant: GRANTS,
              require: REQUIRE_URLS,
              resources: Object.keys(RESOURCES),
              updateURL: SCRIPT_UPDATE_URL,
              downloadURL: SCRIPT_DOWNLOAD_URL,
              runAt: SCRIPT_RUN_AT
            },
            scriptHandler: 'Vela',
            version: '1.0',
            platform: { browserName: 'Vela', version: '1.0' }
          };

          api.GM_getValue = function (key, defaultValue) {
            return parseStoredValue(valueStore[key], defaultValue);
          };

          api.GM_getValues = function (defaults) {
            var result = {};
            for (var key in defaults) {
              if (Object.prototype.hasOwnProperty.call(defaults, key)) {
                result[key] = api.GM_getValue(key, defaults[key]);
              }
            }
            var keys = Object.keys(valueStore);
            for (var i = 0; i < keys.length; i++) {
              result[keys[i]] = parseStoredValue(valueStore[keys[i]], undefined);
            }
            return result;
          };

          api.GM_setValue = function (key, value) {
            asyncWriteValue('setValue', key, value, true).catch(function (error) { console.error(error); });
            return value;
          };

          api.GM_setValues = function (values) {
            for (var key in values) {
              if (Object.prototype.hasOwnProperty.call(values, key)) {
                api.GM_setValue(key, values[key]);
              }
            }
          };

          api.GM_deleteValue = function (key) {
            asyncWriteValue('deleteValue', key, undefined, true).catch(function (error) { console.error(error); });
          };

          api.GM_deleteValues = function (keys) {
            for (var i = 0; i < keys.length; i++) { api.GM_deleteValue(keys[i]); }
          };

          api.GM_listValues = function () {
            return Object.keys(valueStore);
          };

          api.GM_addValueChangeListener = function (key, listener) {
            var name = String(key);
            if (!valueListeners[name]) { valueListeners[name] = []; }
            valueListeners[name].push(listener);
            return listener;
          };

          api.GM_removeValueChangeListener = function (listener) {
            for (var name in valueListeners) {
              var list = valueListeners[name];
              var index = list.indexOf(listener);
              if (index >= 0) { list.splice(index, 1); }
            }
          };

          api.GM_addStyle = function (css) {
            var style = document.createElement('style');
            style.textContent = String(css);
            style.setAttribute('data-vela-userscript', SCRIPT_ID);
            // A document-start script runs before the parser has made
            // <head>. Appending the style to <html> at that moment works,
            // but it puts it *ahead* of the page's own stylesheets in
            // document order, so every rule the page declares beats the
            // script's and a theme or layout fix silently does nothing.
            // Append into the head when there is one; otherwise keep the
            // style in the document and move it into the head as soon as
            // the parser creates it.
            function place() {
              var head = document.head || document.getElementsByTagName('head')[0];
              if (!head) { return false; }
              head.appendChild(style);
              return true;
            }
            if (place()) { return style; }
            try {
              (document.documentElement || document.head || document.body || document)
                .appendChild(style);
            } catch (_error) {
            }
            // Poll for the head the parser is about to create, so the move
            // happens at the first possible moment rather than at
            // DOMContentLoaded after the page has already painted with the
            // wrong cascade; the event is the backstop for a page that builds
            // its head from a script.
            var placed = false;
            var attempts = 0;
            function relocate() {
              if (placed) { return; }
              placed = place();
              if (placed) {
                document.removeEventListener('DOMContentLoaded', relocate);
                return;
              }
              if (++attempts < 40) { window.setTimeout(relocate, 25); }
            }
            relocate();
            document.addEventListener('DOMContentLoaded', relocate);
            return style;
          };

          api.GM_addElement = function (tag, attributes, parent) {
            // Tampermonkey has two signatures: (tag, attributes, parent) and
            // (parent, tagName, attributes). The first argument being an
            // element is how the second is recognized.
            if (tag && typeof tag === 'object' && tag.nodeType === 1) {
              return api.GM_addElement(
                String(attributes || 'div'),
                parent && typeof parent === 'object' ? parent : null,
                tag
              );
            }
            var element = document.createElement(String(tag));
            if (attributes) {
              for (var key in attributes) {
                if (!Object.prototype.hasOwnProperty.call(attributes, key)) { continue; }
                if (key === 'textContent') {
                  element.textContent = attributes[key];
                } else {
                  element.setAttribute(key, attributes[key]);
                }
              }
            }
            (parent || document.body || document.documentElement).appendChild(element);
            return element;
          };

          api.GM_getResourceText = function (name) {
            return Object.prototype.hasOwnProperty.call(RESOURCES, name) ? RESOURCES[name] : null;
          };

          api.GM_getResourceURL = function (name) {
            return Object.prototype.hasOwnProperty.call(RESOURCE_URLS, name)
              ? RESOURCE_URLS[name]
              : null;
          };

          api.GM_log = function () {
            try {
              console.log.apply(console, [SCRIPT_NAME + ':'].concat(Array.prototype.slice.call(arguments)));
            } catch (_error) {}
          };

          api.GM_setClipboard = function (data, type) {
            post({
              type: 'setClipboard',
              scriptId: SCRIPT_ID,
              text: String(data),
              mimeType: type || 'text/plain'
            });
          };

          api.GM_notification = function (text, title, options) {
            post({
              type: 'notification',
              scriptId: SCRIPT_ID,
              text: String(text),
              title: String(title || SCRIPT_NAME),
              onclick: false,
              silent: !!(options && options.silent)
            });
          };

          api.GM_registerMenuCommand = function (name, fn, accessKey) {
            var commandId = newRequestId('cmd');
            bridge.menuCommands[commandId] = fn;
            post({
              type: 'registerMenuCommand',
              scriptId: SCRIPT_ID,
              commandId: commandId,
              name: String(name),
              accessKey: String(accessKey || ''),
              scriptName: SCRIPT_NAME
            });
            return commandId;
          };

          api.GM_unregisterMenuCommand = function (commandId) {
            delete bridge.menuCommands[commandId];
            post({
              type: 'unregisterMenuCommand',
              scriptId: SCRIPT_ID,
              commandId: String(commandId)
            });
          };

          api.GM_openInTab = function (url, options) {
            var active = true;
            if (typeof options === 'boolean') {
              active = options;
            } else if (options && typeof options === 'object' && options.active === false) {
              active = false;
            }
            post({
              type: 'openInTab',
              scriptId: SCRIPT_ID,
              url: String(url || ''),
              active: !!active
            });
            return {
              close: function () {},
              closed: false,
              onclose: null
            };
          };

          api.GM_download = function (details, onload, onerror) {
            if (typeof details === 'string') { details = { url: details }; }
            details = details || {};
            var requestId = newRequestId('download');
            if(typeof details.onprogress === 'function') bridge.progressHandlers[SCRIPT_ID][requestId] = function(p){details.onprogress({loaded:p.loaded||0,total:p.total||0,lengthComputable:p.total>0});};
            expectResolution(requestId, function (payload) {
              if (payload.aborted) { if(details.onabort) details.onabort(payload); return; }
              if (payload.error) {
                try {
                  if (details.onerror) { details.onerror(payload.error); }
                  if (onerror) { onerror(payload.error); }
                } catch (_error) {}
                return;
              }
              var result = { id: payload.taskId || '', finalUrl: payload.finalUrl || details.url };
              try {
                if (details.onload) { details.onload(result); }
                if (onload) { onload(result); }
              } catch (_error) {}
            });
            post({
              type: 'download',
              scriptId: SCRIPT_ID,
              requestId: requestId,
              url: new URL(String(details.url || ''), location.href).href,
              name: String(details.name || ''), headers: details.headers || {}, anonymous: !!details.anonymous, timeout: Number(details.timeout)||0, progress: typeof details.onprogress === 'function'
            });
            return {abort:function(){post({type:'xhrAbort',scriptId:SCRIPT_ID,requestId:requestId});}};
          };

          api.GM_cookie = function (action, details, callback) {
            if (typeof action === 'object') {
              return api.GM_cookie.list(action, details);
            }
            var requestId = newRequestId('cookie');
            var verb = String(action || 'list');
            expectResolution(requestId, function (payload) {
              try {
                if (verb === 'list') {
                  if (callback) { callback(payload.cookies || [], payload.error || null); }
                } else if (callback) {
                  callback(payload.error || null);
                }
              } catch (_error) {}
            });
            post({
              type: 'cookie',
              scriptId: SCRIPT_ID,
              requestId: requestId,
              action: verb,
              details: details || {}
            });
          };
          api.GM_cookie.list = function (details, callback) {
            return api.GM_cookie('list', details, callback);
          };
          api.GM_cookie.set = function (details, callback) {
            return api.GM_cookie('set', details, callback);
          };
          api.GM_cookie.delete = function (details, callback) {
            return api.GM_cookie('delete', details, callback);
          };
          // Older Tampermonkey builds exposed these as separate globals.
          api.GM_cookieSet = function (details, callback) {
            return api.GM_cookie.set(details, callback);
          };
          api.GM_cookieDelete = function (details, callback) {
            return api.GM_cookie.delete(details, callback);
          };

          api.GM_getTab = function (callback) {
            var requestId = newRequestId('tab');
            expectResolution(requestId, function (payload) {
              var value = null;
              try { value = payload.json ? JSON.parse(payload.json) : null; } catch (_error) {}
              try { if (callback) { callback(value); } } catch (_error) {}
            });
            post({ type: 'getTab', scriptId: SCRIPT_ID, requestId: requestId, tabId: TAB_ID });
          };

          api.GM_saveTab = function (value) {
            var json = 'null';
            try { json = JSON.stringify(value); } catch (_error) {}
            post({ type: 'saveTab', scriptId: SCRIPT_ID, tabId: TAB_ID, json: json });
          };

          api.GM_getTabs = function (callback) {
            var requestId = newRequestId('tabs');
            expectResolution(requestId, function (payload) {
              var result = {};
              var tabs = payload.tabs || {};
              for (var key in tabs) {
                if (!Object.prototype.hasOwnProperty.call(tabs, key)) { continue; }
                try { result[key] = JSON.parse(tabs[key]); } catch (_error) { result[key] = null; }
              }
              try { if (callback) { callback(result); } } catch (_error) {}
            });
            post({ type: 'getTabs', scriptId: SCRIPT_ID, requestId: requestId });
          };

          api.GM_xmlhttpRequest = function (details) {
            details = details || {};
            var requestId = newRequestId('xhr');
            var headers = details.headers || {};
            var data = details.data;
            if(details.binary && typeof data === 'string') data=Uint8Array.from(data,function(c){return c.charCodeAt(0)&255;});
            if (data && typeof data === 'object' && !(data instanceof ArrayBuffer) && !ArrayBuffer.isView(data) && !(data instanceof Blob) && !(data instanceof FormData) && !(data instanceof URLSearchParams) && !(data instanceof ReadableStream)) {
              var pairs = [];
              for (var key in data) {
                if (!Object.prototype.hasOwnProperty.call(data, key)) { continue; }
                pairs.push(encodeURIComponent(key) + '=' + encodeURIComponent(data[key]));
              }
              data = pairs.join('&');
              if (!headers['Content-Type'] && !headers['content-type']) {
                headers['Content-Type'] = 'application/x-www-form-urlencoded';
              }
            }
            var wasAborted = false;
            var handle = {
              abort: function () {
                wasAborted = true;
                post({ type: 'xhrAbort', scriptId: SCRIPT_ID, requestId: requestId });
              }
            };
            // The native side sends the body in increments when the script
            // asked for progress, which is what makes a streaming service's
            // output appear while the response is still open.
            var progressDecoder = new TextDecoder(), progressText = '';
            var reportsProgress = typeof details.onprogress === 'function';
            if (reportsProgress) {
              bridge.progressHandlers[SCRIPT_ID][requestId] = function (payload) {
                var chunk = Uint8Array.from(atob(payload.responseChunkBase64 || ''), function(c) { return c.charCodeAt(0); });
                if(details.responseType !== 'stream') progressText += progressDecoder.decode(chunk, {stream:true});
                payload.responseText = progressText;
                var values = responseValue(details, payload);
                try {
                  details.onprogress({
                    chunk: chunk, loaded: payload.loaded || 0, total: payload.total || 0,
                    readyState: 3,
                    status: payload.status || 0,
                    statusText: payload.statusText || '',
                    responseHeaders: payload.responseHeaders || '',
                    responseText: values.responseText,
                    response: values.response,
                    finalUrl: payload.finalUrl || details.url
                  });
                } catch (_error) {}
              };
            }
            expectResolution(requestId, function (payload) {
              var values = responseValue(details, payload);
              var response = {
                readyState: 4,
                status: payload.status || 0,
                statusText: payload.statusText || '',
                responseHeaders: payload.responseHeaders || '',
                responseText: values.responseText,
                response: values.response,
                finalUrl: payload.finalUrl || details.url
              };
              try {
                if (payload.aborted) {
                  if (details.onabort) { details.onabort(response); }
                  return;
                }
                if (payload.timeout) {
                  if (details.ontimeout) { details.ontimeout(response); }
                  return;
                }
                if (payload.error) {
                  if (details.onerror) { details.onerror(response); }
                  return;
                }
                if (details.onreadystatechange) { details.onreadystatechange(response); }
                if (details.onload) { details.onload(response); }
              } catch (_error) {}
            });
            var sendBody = async function() {
              var binary = '';
              if (data && (typeof data !== 'string')) {
                var prepared = new Request(new URL(String(details.url || ''), location.href).href, {method:'POST', body:data});
                if (!headers['Content-Type'] && prepared.headers.get('content-type')) headers['Content-Type'] = prepared.headers.get('content-type');
                var bytes = new Uint8Array(await prepared.arrayBuffer());
                if (bytes.length > 24000000) throw new RangeError('Request body exceeds 24 MB');
                for (var offset=0; offset<bytes.length; offset+=16384) binary += String.fromCharCode.apply(null, bytes.subarray(offset,offset+16384));
                binary = btoa(binary);
              }
              if (wasAborted) { if(details.onabort) details.onabort({readyState:4}); return; }
            post({
              type: 'xhr',
              scriptId: SCRIPT_ID,
              requestId: requestId,
              method: String(details.method || 'GET').toUpperCase(),
              url: new URL(String(details.url || ''), location.href).href,
              headers: headers,
              data: typeof data === 'string' ? data : '', dataBase64: binary,
              responseType: details.responseType || '',
              timeout: Number(details.timeout) || 0,
              anonymous: !!details.anonymous,
              user: details.user || '',
              password: details.password || '',
              progress: reportsProgress
            });
            };
            sendBody().catch(function(error) { delete bridge.resolvers[SCRIPT_ID][requestId]; if(details.onerror) details.onerror({error:String(error)}); });
            return handle;
          };

          api.GM_fetch = function(input, init) {
            init = init || {};
            return new Promise(function(resolve,reject) {
              var controller, answered = false, handle;
              var stream = new ReadableStream({start:function(c){controller=c;}, cancel:function(){if(handle) handle.abort();}});
              var headers = {};
              new Headers(init.headers || (input && input.headers) || {}).forEach(function(v,k){headers[k]=v;});
              var fail = function(error) { if(!answered) reject(error); try { controller.error(error); } catch(_){} };
              var signal = init.signal;
              if(signal && signal.aborted) { fail(new DOMException('Aborted','AbortError')); return; }
              handle = api.GM_xmlhttpRequest({
                url: typeof input === 'string' || input instanceof URL ? String(input) : input.url,
                method:init.method || (input && input.method) || 'GET', headers:headers,
                data:typeof init.body !== 'undefined' ? init.body : (input instanceof Request ? input.clone().body : undefined), anonymous:init.credentials === 'omit', responseType:'stream',
                onprogress:function(response) {
                  if(!answered) {
                    answered=true;
                    var status=response.status || 200;
                    resolve(new Response([101,204,205,304].indexOf(status)>=0 ? null : stream, {status:status, headers:parseResponseHeaders(response.responseHeaders)}));
                  }
                  if(response.chunk && response.chunk.length) controller.enqueue(response.chunk);
                },
                onload:function(){try{controller.close();}catch(_){}},
                onerror:function(){fail(new TypeError('Failed to fetch'));},
                ontimeout:function(){fail(new TypeError('Network timeout'));},
                onabort:function(){fail(new DOMException('Aborted','AbortError'));}
              });
              if(signal) signal.addEventListener('abort',function(){handle.abort();},{once:true});
            });
          };

          // The promise-based `GM` namespace that Violentmonkey and current
          // Tampermonkey expose. Scripts written for either manager often use
          // these instead of the old synchronous GM_* globals.
          function promiseCall(value) {
            return new Promise(function (resolve) { resolve(value); });
          }
          api.GM = {
            info: api.GM_info,
            getValue: function (key, defaultValue) {
              return asyncReadValues('getValue', String(key)).then(function (values) { return parseStoredValue(values[key], defaultValue); });
            },
            getValues: function (defaults) {
              return asyncReadValues('getValues').then(function (values) {
                var result = {};
                var names = Array.isArray(defaults) ? defaults : (defaults && typeof defaults === 'object' ? Object.keys(defaults) : Object.keys(values));
                names.forEach(function (name) { result[name] = parseStoredValue(values[name], Array.isArray(defaults) ? undefined : defaults && defaults[name]); });
                return result;
              });
            },
            setValue: function (key, value) {
              return asyncWriteValue('setValue', key, value);
            },
            setValues: function (values) {
              return Promise.all(Object.keys(values).map(function (key) { return asyncWriteValue('setValue', key, values[key]); }));
            },
            deleteValue: function (key) {
              return asyncWriteValue('deleteValue', key);
            },
            deleteValues: function (keys) {
              return Promise.all(keys.map(function (key) { return asyncWriteValue('deleteValue', key); }));
            },
            listValues: function () {
              return asyncReadValues('listValues');
            },
            addValueChangeListener: function (key, listener) {
              return api.GM_addValueChangeListener(key, listener);
            },
            removeValueChangeListener: function (listener) {
              return api.GM_removeValueChangeListener(listener);
            },
            addStyle: function (css) {
              return promiseCall(api.GM_addStyle(css));
            },
            getResourceText: function (name) {
              return promiseCall(api.GM_getResourceText(name));
            },
            getResourceUrl: function (name) {
              return promiseCall(api.GM_getResourceURL(name));
            },
            xmlHttpRequest: function (details) {
              // The promise form still has to run the callbacks the caller
              // supplied. A script may hand `GM.xmlHttpRequest` its
              // `onload`/`onerror` handlers and ignore the returned promise —
              // the streaming `GM_fetch` polyfill Immersive Translate ships is
              // one — and replacing those handlers with the promise setters
              // left such a script waiting on a response it never hears about,
              // which presents as a translation that loads forever.
              return new Promise(function (resolve, reject) {
                var copy = {};
                for (var key in details) {
                  if (Object.prototype.hasOwnProperty.call(details, key)) {
                    copy[key] = details[key];
                  }
                }
                function runCallback(callback, value) {
                  if (typeof callback !== 'function') { return; }
                  try {
                    callback(value);
                  } catch (_error) {}
                }
                copy.onload = function (response) {
                  resolve(response);
                  runCallback(details.onload, response);
                };
                copy.onerror = function (response) {
                  reject(response);
                  runCallback(details.onerror, response);
                };
                copy.ontimeout = function (response) {
                  reject(response);
                  runCallback(details.ontimeout, response);
                };
                copy.onabort = function (response) {
                  reject(response);
                  runCallback(details.onabort, response);
                };
                api.GM_xmlhttpRequest(copy);
              });
            },
            download: function (details) {
              return new Promise(function (resolve, reject) {
                var copy = {};
                for (var key in details) {
                  if (Object.prototype.hasOwnProperty.call(details, key)) {
                    copy[key] = details[key];
                  }
                }
                copy.onload = function (result) {
                  resolve(result);
                  if (typeof details.onload === 'function') {
                    try { details.onload(result); } catch (_error) {}
                  }
                };
                copy.onerror = function (error) {
                  reject(error);
                  if (typeof details.onerror === 'function') {
                    try { details.onerror(error); } catch (_error) {}
                  }
                };
                api.GM_download(copy);
              });
            },
            openInTab: function (url, options) {
              return promiseCall(api.GM_openInTab(url, options));
            },
            notification: function (text, title, options) {
              return promiseCall(api.GM_notification(text, title, options));
            },
            setClipboard: function (data, type) {
              return promiseCall(api.GM_setClipboard(data, type));
            },
            registerMenuCommand: function (name, fn, accessKey) {
              return api.GM_registerMenuCommand(name, fn, accessKey);
            },
            unregisterMenuCommand: function (commandId) {
              return api.GM_unregisterMenuCommand(commandId);
            },
            getTab: function () {
              return new Promise(function (resolve) { api.GM_getTab(resolve); });
            },
            saveTab: function (value) {
              return promiseCall(api.GM_saveTab(value));
            },
            getTabs: function () {
              return new Promise(function (resolve) { api.GM_getTabs(resolve); });
            },
            cookie: {
              list: function (details) {
                return new Promise(function (resolve, reject) {
                  api.GM_cookie.list(details, function (cookies, error) {
                    if (error) { reject(error); } else { resolve(cookies); }
                  });
                });
              },
              set: function (details) {
                return new Promise(function (resolve, reject) {
                  api.GM_cookie.set(details, function (error) {
                    if (error) { reject(error); } else { resolve(); }
                  });
                });
              },
              delete: function (details) {
                return new Promise(function (resolve, reject) {
                  api.GM_cookie.delete(details, function (error) {
                    if (error) { reject(error); } else { resolve(); }
                  });
                });
              }
            }
          };

          // Grants Vela cannot honour are present but inert, so a script that
          // feature-detects instead of trusting @grant takes the fallback path
          // rather than throwing a ReferenceError on the first call.
          function defineUnsupported(name) {
            if (Object.prototype.hasOwnProperty.call(api, name)) { return; }
            api[name] = function () {
              api.GM_log(name + ' 在 iOS 上不可用（WebKit 不提供该能力）。');
              return null;
            };
          }
          ['GM_EX_getSearchEngines', 'GM_EX_getAppSearchEngineUrl', 'GM_EX_TTS',
           'GM_EX_ShareTextToApp', 'GM_EX_sniffMedia'].forEach(defineUnsupported);

          bridge.api = api;
          bridge.values = valueStore;

          // Isolated scripts share the DOM, but never the page global object.
          // Page globals are intentionally unavailable in the isolated runtime.
          var exposedApi = { GM: {} };
          Object.keys(api).forEach(function (name) {
            if (name === 'GM_info' || GRANTS.indexOf(name) >= 0) { exposedApi[name] = api[name]; }
          });
          Object.keys(api.GM).forEach(function (name) {
            var normalized = ('GM_' + name).toLowerCase();
            if (name === 'info' || GRANTS.some(function (grant) { return grant.toLowerCase() === normalized; })) {
              exposedApi.GM[name] = api.GM[name];
            }
          });
          bridge.api = exposedApi;

          // Each installed script has its own WKContentWorld. Bundled modules
          // also discover GM through globalThis, outside lexical `with` scope.
          // Publish only granted APIs in this isolated world, never in .page.
          Object.keys(exposedApi).forEach(function(name) {
            Object.defineProperty(globalThis, name, {
              value: exposedApi[name], configurable: true, writable: true
            });
          });

          // The GM globals are scoped with `with (api)` below instead of
          // being written to `window`. Each script's API closures carry its
          // own SCRIPT_ID, and two scripts on one page must not overwrite each
          // other's value store or menu commands. Sloppy mode is deliberate:
          // many user scripts are not strict-mode safe.

          // `window.onurlchange` is opt-in through @grant in Tampermonkey.
          // The patch is installed once per page even when several scripts
          // grant it: each copy would otherwise wrap the previous one, so a
          // single pushState would run every script's reporter.
          (function () {
            if (!WATCH_URL_CHANGE || window.__velaUrlChangePatched) { return; }
            window.__velaUrlChangePatched = true;
            var lastUrl = String(window.location.href || '');
            function report() {
              var nextUrl = String(window.location.href || '');
              if (nextUrl === lastUrl) { return; }
              lastUrl = nextUrl;
              try {
                if (typeof window.onurlchange === 'function') {
                  window.onurlchange({ url: nextUrl });
                }
              } catch (_error) {}
            }
            try {
              var pushState = window.history.pushState;
              window.history.pushState = function () {
                var result = pushState.apply(window.history, arguments);
                report();
                return result;
              };
              var replaceState = window.history.replaceState;
              window.history.replaceState = function () {
                var result = replaceState.apply(window.history, arguments);
                report();
                return result;
              };
              window.addEventListener('popstate', report);
              window.addEventListener('hashchange', report);
            } catch (_error) {}
          })();

          with (exposedApi) {
            // @require dependencies, in declaration order, before the script,
            // then the script itself. All of it waits for the run-at the
            // metadata asked for.
            //
            // WKWebView only offers document start and document end, so
            // document-idle used to execute at document end — hundreds of
            // milliseconds before the page finished. A script that builds UI
            // from the loaded document (a panel sized to the content, a
            // translation that walks the body) ran against a half-built page
            // and left it looking wrong. Idle means idle: wait for `load`.
            var runScript = function () {
              var velaExecutionPhase = '脚本';
              try {
        \(requiresBlock)
                velaExecutionPhase = '脚本';
                (function () {
        \(script.source)
                }).call(window);
              } catch (error) {
                console.error('脚本执行出错：' + (error && error.message ? error.message : String(error)));
                post({
                  type: 'executionError',
                  phase: velaExecutionPhase, stack: String(error && error.stack || ''),
                  scriptId: SCRIPT_ID,
                  message: String(error && error.message ? error.message : error)
                });
              }
            };

            if (['main-menu','tool-menu','context-menu'].indexOf(SCRIPT_RUN_AT) >= 0) {
              bridge.runMenuScript = runScript;
            } else if (SCRIPT_RUN_AT === 'document-idle' && document.readyState !== 'complete') {
              var hasRun = false;
              var runOnce = function () {
                if (hasRun) { return; }
                hasRun = true;
                runScript();
              };
              window.addEventListener('load', runOnce, { once: true });
              // A page that never finishes loading — an image that hangs, a
              // socket kept open — must not keep the script waiting forever.
              window.setTimeout(runOnce, 5000);
            } else {
              runScript();
            }
          }
        })
        """
    }

    /// Deliberately contains no native handler, GM store, Cookie, network or download API.
    static func pageWorldSource(for script: InstalledUserScriptState) -> String {
        let info = jsonObject(["script": ["name": script.displayName, "version": script.version]])
        let body = script.requireSources.joined(separator: "\n") + "\n" + script.source
        return """
        (function () {
          var unsafeWindow = window, GM_info = \(info);
          var GM_log = console.log.bind(console);
          var GM_addStyle = function(css) { var s=document.createElement('style');s.textContent=css;(document.head||document.documentElement).appendChild(s);return s; };
          var GM_addElement = function(parent,tag,attrs) { if(typeof parent==='string'){attrs=tag;tag=parent;parent=document.body||document.documentElement;}var el=document.createElement(tag);Object.keys(attrs||{}).forEach(function(k){if(k==='textContent')el.textContent=attrs[k];else el.setAttribute(k,attrs[k]);});parent.appendChild(el);return el; };
          var GM = {info:GM_info,log:GM_log,addStyle:GM_addStyle,addElement:GM_addElement};
          var run = function() { try { \(body) } catch(error) { console.error(error); } };
          if (\(jsonString(script.runAt.rawValue)) === 'document-idle' && document.readyState !== 'complete') {
            var started = false;
            var runOnce = function() {
              if (started) return;
              started = true;
              window.removeEventListener('load', runOnce);
              run();
            };
            window.addEventListener('load',runOnce,{once:true});
            window.setTimeout(runOnce,5000);
          } else run();
        })();
        """
    }

    /// JSON-encodes a Swift string for embedding in the bootstrap.
    private static func jsonString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let array = String(data: data, encoding: .utf8),
              array.count >= 2 else {
            return "\"\""
        }
        // `["x"]` → `"x"`
        return String(array.dropFirst().dropLast())
    }

    /// JSON-encodes any JSON-serializable value.
    private static func jsonObject(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value),
              let json = String(data: data, encoding: .utf8) else {
            return "null"
        }
        return json
    }
}
