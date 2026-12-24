import Foundation

// The debug-only screen `npm run keyboard:check` drives (ADEV-984).
//
// Five web bugs only showed with an on-screen keyboard and a finger, which no desktop browser or
// Playwright device emulation has. So a UI-test run handed `-keyboardCheckURL <path>` shows the
// WEB app instead of the native one: a WKWebView — Safari's engine, the real software keyboard —
// signed in with the run's minted session cookie, and `WebKeyboardCheckUITests` taps its inputs.
//
// None of this is compiled into a shipping build: everything below is `#if DEBUG`, and the screen
// appears only under the UI-test flag with a cookie this run was handed, on the server in use.
#if DEBUG
enum WebKeyboardCheck {
    /// Must match `WebKeyboardCheckUITests.urlArgument`.
    static let urlArgument = "-keyboardCheckURL"

    /// The accessibility identifier of the line naming the page on screen, so a test can tell
    /// "the same list still shows" without reading the web's copy.
    static let urlIdentifier = "keyboardCheck.url"

    struct Configuration: Equatable {
        let url: URL
        let cookieName: String
        let cookieValue: String
        let cookieDomain: String
        let cookieIsSecure: Bool
        /// Text the page script finds and reports where it really is (`-keyboardCheckWatch`).
        var watch: String? = nil
        /// The page fills the screen with the status lines behind it (`-keyboardCheckFullBleed`),
        /// so `npm run parity:check` captures the web at the native app's size (ADEV-1018).
        var fullBleed: Bool = false
        /// The web's own theme, `ocean`, `light` or `dark` (`-keyboardCheckTheme`), so the parity
        /// check shows the web in the theme the native side runs in (ADEV-1018).
        var theme: String? = nil

        /// The parity check's page reaches under the status bar and home indicator, so those
        /// strips show the page's background as in Safari, not white (ADEV-1018).
        var drawsUnderSafeAreas: Bool { fullBleed }

        var httpCookie: HTTPCookie? { cookie(domain: cookieDomain) }

        /// The same session on the host's `www.` twin (or the bare host, from `www.`), so a
        /// redirect between the two stays signed in.
        var twinHttpCookie: HTTPCookie? {
            let twin = cookieDomain.hasPrefix("www.") ? String(cookieDomain.dropFirst(4)) : "www." + cookieDomain
            // An IP address or a one-label host such as localhost has no twin.
            guard cookieDomain.contains("."), Double(cookieDomain.replacingOccurrences(of: ".", with: "")) == nil
            else { return nil }
            return cookie(domain: twin)
        }

        private func cookie(domain: String) -> HTTPCookie? {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: cookieName,
                .value: cookieValue,
                .domain: domain,
                .path: "/",
            ]
            if cookieIsSecure { properties[.secure] = "TRUE" }
            return HTTPCookie(properties: properties)
        }

        /// The main frame stays on the server in use; `about:blank` is WebKit's own first page.
        /// The bare host and its `www.` twin are one site: production redirects between them, and
        /// refusing that redirect left every page blank (ADEV-984, WebKitErrorDomain 102).
        func allowsNavigation(to target: URL?) -> Bool {
            guard let target else { return false }
            if target.absoluteString == "about:blank" { return true }
            return WebKeyboardCheck.sameSite(target, url)
        }
    }

    /// The check's configuration, or nil when this launch is not a keyboard check.
    static func configuration(arguments: [String], cookie: String?, serverBaseURL: String) -> Configuration? {
        guard UITestSession.isUITesting(arguments: arguments),
              let raw = argumentValue(of:urlArgument, in: arguments)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let server = URL(string: serverBaseURL),
              let scheme = server.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = server.host?.lowercased(), !host.isEmpty,
              let (name, value) = sessionPair(cookie)
        else { return nil }

        let url: URL
        if raw.hasPrefix("//") {
            return nil  // protocol-relative: another host
        } else if raw.hasPrefix("/") {
            var base = serverBaseURL
            while base.hasSuffix("/") { base.removeLast() }
            guard let joined = URL(string: base + raw) else { return nil }
            url = joined
        } else {
            guard let absolute = URL(string: raw), sameOrigin(absolute, server) else { return nil }
            url = absolute
        }
        var watch: String?
        if let text = argumentValue(of:watchArgument, in: arguments)?.trimmingCharacters(in: .whitespacesAndNewlines) {
            watch = text.isEmpty ? nil : text
        }
        let theme = argumentValue(of:themeArgument, in: arguments).flatMap { themes.contains($0) ? $0 : nil }
        return Configuration(url: url, cookieName: name, cookieValue: value,
                             cookieDomain: host, cookieIsSecure: scheme == "https", watch: watch,
                             fullBleed: arguments.contains(fullBleedArgument), theme: theme)
    }

    /// The value after `flag`, as `-flag value` or `-flag=value`. The Mac capture passes the
    /// second: macOS can take a bare value for a file to open and launch with no window
    /// (`MacUITestArgs`).
    private static func argumentValue(of flag: String, in arguments: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            if argument.hasPrefix(flag + "=") { return String(argument.dropFirst(flag.count + 1)) }
            if argument == flag { return index + 1 < arguments.count ? arguments[index + 1] : nil }
        }
        return nil
    }

    /// Must match `WebParityCaptureUITests.fullBleedArgument` (ADEV-1018).
    static let fullBleedArgument = "-keyboardCheckFullBleed"

    /// Must match `WebParityCaptureUITests.themeArgument` (ADEV-1018).
    static let themeArgument = "-keyboardCheckTheme"

    /// The themes the web keeps under `astrid-theme`; nothing else reaches the page.
    static let themes: Set<String> = ["ocean", "light", "dark"]

    /// Stores `theme` where the web reads it on mount, before the page's own scripts run.
    static func themeScript(_ theme: String?) -> String? {
        guard let theme, themes.contains(theme) else { return nil }
        return "try { localStorage.setItem(\"astrid-theme\", \(jsonLiteral(theme))) } catch (e) {}"
    }

    /// The accessibility identifier of the line with the page's own JavaScript errors.
    static let errorsIdentifier = "keyboardCheck.errors"

    /// Posts what the page throws, rejects or logs as an error, from before its own scripts run.
    /// A crashed page only says it couldn't load (web ADEV-1187, where the first fix was a guess);
    /// React logs the error it caught with `console.error`.
    static let errorScript = """
    (function () {
      function text(v) {
        if (v && v.message) return (v.name || 'Error') + ': ' + v.message + (v.stack ? ' @ ' + v.stack : '');
        if (typeof v === 'string') return v;
        try { return JSON.stringify(v) || String(v); } catch (e) { return String(v); }
      }
      function post(kind, values) {
        var line = kind + ': ' + Array.prototype.map.call(values, text).join(' ');
        window.webkit.messageHandlers.\(viewportHandler).postMessage({ pageError: line.slice(0, 1500) });
      }
      window.addEventListener('error', function (e) { if (e.error || e.message) post('error', [e.error || e.message]); });
      window.addEventListener('unhandledrejection', function (e) { post('rejection', [e.reason]); });
      var log = console.error;
      console.error = function () { post('console.error', arguments); return log.apply(console, arguments); };
    })();
    """

    /// The error in one page message, or nil when the message is a viewport report.
    static func pageError(_ body: Any) -> String? { (body as? [String: Any])?["pageError"] as? String }

    /// The last few errors, newest last: a crash is reported after whatever the page logged earlier.
    static func appending(_ error: String, to errors: [String]) -> [String] { Array((errors + [error]).suffix(4)) }

    /// The accessibility identifier of the line saying whether the focused field is inside the
    /// page's visual viewport, the part the keyboard leaves showing.
    static let viewportIdentifier = "keyboardCheck.viewport"

    /// The accessibility identifier of the line saying where the watched text really is.
    static let watchIdentifier = "keyboardCheck.watch"

    /// The room the status lines take above the page, whatever they say (ADEV-1122).
    static let statusLinesHeight: CGFloat = 96

    /// Must match `WebKeyboardCheckUITests.watchArgument`.
    static let watchArgument = "-keyboardCheckWatch"

    /// The message handler `viewportScript` posts to.
    static let viewportHandler = "keyboardCheck"

    /// Reports the focused element's rect against `window.visualViewport`, and where the watched
    /// text is. WebKit's accessibility frames do not follow the page when the keyboard or a
    /// board's snap scroller moves it (ADEV-984: a field shown above the keys read as under them,
    /// and the Doing column on screen read as 270 pt to the right), so the test reads this.
    /// `top`/`bottom` are layout-viewport CSS pixels against `viewTop`; `left`/`right` and the
    /// watched rect are relative to the visual viewport, which is the web view's own top left.
    static func viewportScript(watch: String?) -> String {
        """
    (function () {
      var WATCH = \(jsonLiteral(watch));
      var last = '';
      // The visual viewport's corner in client-rect coordinates. Not `offsetTop`: once the keyboard
      // has scrolled the page, WebKit gives that scroll as `scrollY` AND `offsetTop`, and client
      // rects already leave `scrollY` out (ADEV-1122: every iPhone field read as hidden).
      function corner(vv) { return { x: vv.pageLeft - window.scrollX, y: vv.pageTop - window.scrollY }; }
      // The part of an element its scrolling ancestors leave showing: an iPad board's pane clips
      // the Doing card, and the card's full rect ran on under the messages panel beside it.
      function unclipped(el) {
        var r = el.getBoundingClientRect(), L = r.left, R = r.right, T = r.top, B = r.bottom;
        for (var p = el.parentElement; p; p = p.parentElement) {
          var s = getComputedStyle(p), c = null;
          if (s.overflowX !== 'visible') { c = p.getBoundingClientRect(); L = Math.max(L, c.left); R = Math.min(R, c.right); }
          if (s.overflowY !== 'visible') { c = c || p.getBoundingClientRect(); T = Math.max(T, c.top); B = Math.min(B, c.bottom); }
        }
        return { left: L, right: Math.max(L, R), top: T, bottom: Math.max(T, B) };
      }
      function watched(vv) {
        if (WATCH === null) return null;
        var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT), n, best = null, seen = false;
        while ((n = walker.nextNode())) {
          if (n.nodeValue.trim() !== WATCH || !n.parentElement) continue;
          var whole = n.parentElement.getBoundingClientRect();
          if (whole.width === 0 && whole.height === 0) continue;
          var r = unclipped(n.parentElement);
          var o = corner(vv);
          var x = { left: r.left - o.x, right: r.right - o.x, top: r.top - o.y, bottom: r.bottom - o.y };
          var cx = (x.left + x.right) / 2, cy = (x.top + x.bottom) / 2;
          // Clipped away entirely leaves a zero-width rect, whose centre can still fall on screen.
          x.visible = x.right - x.left > 1 && x.bottom - x.top > 1 &&
                      cx >= 0 && cx <= vv.width && cy >= 0 && cy <= vv.height;
          // The last copy on screen: a task's details come after its row.
          if (x.visible || !seen) { best = x; seen = seen || x.visible; }
        }
        return best;
      }
      function report() {
        var el = document.activeElement, vv = window.visualViewport, msg;
        if (!vv) return;
        if (!el || el === document.body || el === document.documentElement) {
          msg = { focused: false };
        } else {
          var r = el.getBoundingClientRect(), o = corner(vv);
          var text = typeof el.value === 'string' ? el.value : (el.innerText || '');
          msg = { focused: true, top: r.top, bottom: r.bottom, viewTop: o.y, viewHeight: vv.height,
                  left: r.left - o.x, right: r.right - o.x, text: text.slice(0, 60) };
        }
        msg.watch = watched(vv);
        var s = JSON.stringify(msg);
        if (s === last) return;
        last = s;
        window.webkit.messageHandlers.\(viewportHandler).postMessage(msg);
      }
      document.addEventListener('focusin', report, true);
      document.addEventListener('focusout', function () { setTimeout(report, 0); }, true);
      if (window.visualViewport) {
        window.visualViewport.addEventListener('resize', report);
        window.visualViewport.addEventListener('scroll', report);
      }
      setInterval(report, 250);
    })();
    """
    }

    /// A JavaScript string literal (JSON is one), or `null`.
    private static func jsonLiteral(_ text: String?) -> String {
        guard let text,
              let data = try? JSONSerialization.data(withJSONObject: text, options: .fragmentsAllowed),
              let literal = String(data: data, encoding: .utf8)
        else { return "null" }
        // `</script>` cannot end a user script, but U+2028/9 end a line in older engines.
        return literal.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    /// Where the watched text is: "watch visible: x 20–380, y 284–343", "watch hidden: …" or
    /// "watch not found", then whether the focused field sits in the watched text's column.
    static func watchVerdict(_ body: Any) -> String {
        guard let reading = body as? [String: Any], let watch = reading["watch"] as? [String: Any],
              let left = number(watch["left"]), let right = number(watch["right"]),
              let top = number(watch["top"]), let bottom = number(watch["bottom"])
        else { return "watch not found" }
        let visible = (watch["visible"] as? Bool) == true
        var verdict = (visible ? "watch visible: " : "watch hidden: ")
            + "x \(Int(left.rounded()))–\(Int(right.rounded())), y \(Int(top.rounded()))–\(Int(bottom.rounded()))"
        if (reading["focused"] as? Bool) == true,
           let fieldLeft = number(reading["left"]), let fieldRight = number(reading["right"]) {
            let sameColumn = fieldRight > left && fieldLeft < right
            verdict += sameColumn ? ", field in its column" : ", field in another column"
        }
        return verdict
    }

    /// "visible: …", "hidden: …" or "no field focused", from one `viewportScript` message.
    /// Visible means the field's top and its middle (the line being typed on) are inside the
    /// visual viewport, or, for a field taller than the viewport (a grown textarea), its top.
    /// A bottom edge under the keys is named, not failed: the third live run's iPhone quick add
    /// showed its text with the field's last 7 px under the keyboard's accessory bar.
    static func viewportVerdict(_ body: Any) -> String {
        guard let reading = body as? [String: Any], (reading["focused"] as? Bool) == true,
              let top = number(reading["top"]), let bottom = number(reading["bottom"]),
              let viewTop = number(reading["viewTop"]), let viewHeight = number(reading["viewHeight"])
        else { return "no field focused" }
        let viewBottom = viewTop + viewHeight
        let slack = 1.0
        let topInside = top >= viewTop - slack && top < viewBottom
        let middleInside = (top + bottom) / 2 <= viewBottom + slack || bottom - top > viewHeight
        let span = "field \(Int(top.rounded()))–\(Int(bottom.rounded())), viewport \(Int(viewTop.rounded()))–\(Int(viewBottom.rounded()))"
        let visible = topInside && middleInside
        var verdict = (visible ? "visible: " : "hidden: ") + span
        if visible, bottom > viewBottom + slack, bottom - top <= viewHeight {
            verdict += ", bottom \(Int((bottom - viewBottom).rounded())) px under the keys"
        }
        // What the field holds, so a test can tell the text arrived without WebKit's AX values.
        if let text = reading["text"] as? String, !text.isEmpty { verdict += " text \"\(text)\"" }
        return verdict
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        return nil
    }

    /// The first `name=value` pair of a Cookie header, split on its FIRST `=` (a JWT can end in one).
    private static func sessionPair(_ header: String?) -> (String, String)? {
        guard let first = header?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces),
              let equals = first.firstIndex(of: "=")
        else { return nil }
        let name = String(first[..<equals])
        let value = String(first[first.index(after: equals)...])
        guard !name.isEmpty, !value.isEmpty else { return nil }
        return (name, value)
    }

    fileprivate static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        guard let schemeA = a.scheme?.lowercased(), let schemeB = b.scheme?.lowercased(),
              let hostA = a.host?.lowercased(), let hostB = b.host?.lowercased()
        else { return false }
        return schemeA == schemeB && hostA == hostB && a.port == b.port
    }

    /// Same origin, or the same scheme and port on a host and its `www.` twin.
    fileprivate static func sameSite(_ a: URL, _ b: URL) -> Bool {
        if sameOrigin(a, b) { return true }
        guard let schemeA = a.scheme?.lowercased(), let schemeB = b.scheme?.lowercased(),
              let hostA = a.host?.lowercased(), let hostB = b.host?.lowercased(),
              schemeA == schemeB, a.port == b.port
        else { return false }
        return hostA == "www." + hostB || hostB == "www." + hostA
    }
}
#endif

// The view is in the iOS app (both checks) and the Mac app (the parity check's desktop web).
#if DEBUG && (os(iOS) || os(macOS))
import Combine
import SwiftUI
import WebKit

/// The web app, full screen, with the keyboard left to WebKit as Safari leaves it: the web view
/// does not shrink for the keyboard (`ignoresSafeArea(.keyboard)`), its visual viewport does.
struct WebKeyboardCheckView: View {
    let configuration: WebKeyboardCheck.Configuration
    @StateObject private var page = WebKeyboardCheckPage()

    var body: some View {
        if configuration.fullBleed {
            // The parity check (ADEV-1018): the page where the native app's content would be,
            // the status lines still in the accessibility tree but drawn behind it.
            ZStack(alignment: .top) {
                statusLines
                // Under the status bar and home indicator too, as Safari draws: the page still
                // lays out inside them (the scroll view insets it), and the strips show the
                // page's own background instead of the hosting view's white.
                WebKeyboardCheckWebView(configuration: configuration, page: page)
                    .ignoresSafeArea(configuration.ignoredSafeAreaRegions)
            }
            .ignoresSafeArea(.keyboard)
        } else {
            VStack {
                // One height whatever the lines say: they grew from two lines to three as text
                // arrived, which shrank the web view under the field being typed in (ADEV-1122).
                statusLines
                    .frame(height: WebKeyboardCheck.statusLinesHeight, alignment: .top)
                    .clipped()
                WebKeyboardCheckWebView(configuration: configuration, page: page)
            }
            .ignoresSafeArea(.keyboard)
        }
    }

    @ViewBuilder private var statusLines: some View {
        VStack {
            // A page that never loads says why here, so a failed run names its cause (ADEV-984:
            // the first live run showed a blank page on every device and nothing else).
            Text(verbatim: page.problem.isEmpty ? page.location : page.problem)
                .accessibilityIdentifier(WebKeyboardCheck.urlIdentifier)
            Text(verbatim: page.viewport)
                .accessibilityIdentifier(WebKeyboardCheck.viewportIdentifier)
            if configuration.watch != nil {
                Text(verbatim: page.watch)
                    .accessibilityIdentifier(WebKeyboardCheck.watchIdentifier)
            }
            // Only once there is one, and one line tall, so the other lines keep their place.
            if !page.errors.isEmpty {
                Text(verbatim: page.errors.joined(separator: " | "))
                    .lineLimit(1)
                    .accessibilityIdentifier(WebKeyboardCheck.errorsIdentifier)
            }
        }
    }
}

extension WebKeyboardCheck.Configuration {
    /// What the web view ignores: every safe area in the parity check, only the keyboard
    /// otherwise (the keyboard check needs the page laid out as Safari lays it out).
    var ignoredSafeAreaRegions: SafeAreaRegions { drawsUnderSafeAreas ? .all : .keyboard }
}

/// Where the web view is: path and query, which is what tells one list or task from another.
final class WebKeyboardCheckPage: ObservableObject {
    @Published var location = ""
    /// Why the page is not showing: a failed load, an error status or a blocked navigation.
    @Published var problem = ""
    /// `WebKeyboardCheck.viewportVerdict` of the page's latest report.
    @Published var viewport = "no field focused"
    /// `WebKeyboardCheck.watchVerdict` of the page's latest report.
    @Published var watch = "watch not found"
    /// The page's latest JavaScript errors (`WebKeyboardCheck.errorScript`).
    @Published var errors: [String] = []
}

#if os(iOS)
extension WebKeyboardCheckWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateUIView(_ webView: WKWebView, context: Context) {}
}
#else
extension WebKeyboardCheckWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateNSView(_ webView: WKWebView, context: Context) {}
}
#endif

private struct WebKeyboardCheckWebView {
    let configuration: WebKeyboardCheck.Configuration
    let page: WebKeyboardCheckPage

    func makeCoordinator() -> Coordinator { Coordinator(configuration: configuration, page: page) }

    @MainActor
    private func makeWebView(coordinator: Coordinator) -> WKWebView {
        let webConfiguration = WKWebViewConfiguration()
        // Nothing the check signs in with outlives the run.
        webConfiguration.websiteDataStore = .nonPersistent()
        webConfiguration.userContentController.addUserScript(
            WKUserScript(source: WebKeyboardCheck.errorScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webConfiguration.userContentController.addUserScript(
            WKUserScript(source: WebKeyboardCheck.viewportScript(watch: configuration.watch), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        if let themeScript = WebKeyboardCheck.themeScript(configuration.theme) {
            webConfiguration.userContentController.addUserScript(
                WKUserScript(source: themeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        #if os(iOS)
        if TapTiming.path != nil {
            webConfiguration.userContentController.addUserScript(
                WKUserScript(source: TapTiming.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        #endif
        webConfiguration.userContentController.add(coordinator, name: WebKeyboardCheck.viewportHandler)
        let webView = WKWebView(frame: .zero, configuration: webConfiguration)
        webView.isInspectable = true
        webView.navigationDelegate = coordinator
        coordinator.observe(webView)
        // A page load as Safari makes it: no `x-platform` header, since this is the WEB app being
        // looked at, not the iOS app calling its API (the analytics would count it as iOS).
        let request = URLRequest(url: configuration.url)
        // Load once, after the session cookie is set. The cookie store's callback is not always
        // called before a page has loaded, so after a few seconds load anyway and say so.
        if let cookie = configuration.httpCookie {
            let store = webView.configuration.websiteDataStore.httpCookieStore
            if let twin = configuration.twinHttpCookie { store.setCookie(twin) }
            store.setCookie(cookie) { [weak coordinator, weak webView] in
                DispatchQueue.main.async {
                    guard let webView else { return }
                    coordinator?.loadOnce(request, in: webView, problem: nil)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak coordinator, weak webView] in
                guard let webView else { return }
                coordinator?.loadOnce(request, in: webView,
                                      problem: "cookie store never answered; loaded without waiting")
            }
        } else {
            coordinator.loadOnce(request, in: webView, problem: nil)
        }
        return webView
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let configuration: WebKeyboardCheck.Configuration
        let page: WebKeyboardCheckPage
        private var observation: NSKeyValueObservation?
        private var loaded = false

        func loadOnce(_ request: URLRequest, in webView: WKWebView, problem: String?) {
            guard !loaded else { return }
            loaded = true
            if let problem { page.problem = problem }
            webView.load(request)
        }

        init(configuration: WebKeyboardCheck.Configuration, page: WebKeyboardCheckPage) {
            self.configuration = configuration
            self.page = page
        }

        func observe(_ webView: WKWebView) {
            // `url` follows pushState too, which is how the web app moves between lists.
            observation = webView.observe(\.url, options: [.initial, .new]) { [weak self] webView, _ in
                let location = webView.url.map { url in
                    url.path + (url.query.map { "?" + $0 } ?? "")
                } ?? ""
                DispatchQueue.main.async { self?.page.location = location }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let isMainFrame = action.targetFrame?.isMainFrame ?? true
            let allowed = !isMainFrame || configuration.allowsNavigation(to: action.request.url)
            if !allowed { report("blocked navigation to \(action.request.url?.absoluteString ?? "nil")") }
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
                report("HTTP \(http.statusCode) for \(http.url?.absoluteString ?? "nil")")
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            report(Self.describe(error))
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(Self.describe(error))
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            #if os(iOS)
            if let step = (message.body as? [String: Any])?["tapTiming"] as? [String: Any] { return TapTiming.write(step) }
            #endif
            if let error = WebKeyboardCheck.pageError(message.body) {
                DispatchQueue.main.async { self.page.errors = WebKeyboardCheck.appending(error, to: self.page.errors) }
                return
            }
            let verdict = WebKeyboardCheck.viewportVerdict(message.body)
            let watch = WebKeyboardCheck.watchVerdict(message.body)
            DispatchQueue.main.async {
                self.page.viewport = verdict
                self.page.watch = watch
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            report("web content process terminated")
        }

        /// The first problem stays: a blocked navigation is followed by its own "interrupted"
        /// failure, which says less.
        private func report(_ problem: String) {
            DispatchQueue.main.async {
                if self.page.problem.isEmpty { self.page.problem = problem }
            }
        }

        private static func describe(_ error: Error) -> String {
            let error = error as NSError
            return "load failed: \(error.domain) \(error.code) \(error.localizedDescription)"
        }
    }
}
#endif

// ADEV-1216, measuring only, not for main: when a finger lands and lifts, on one clock for the
// web view and the native app, and each step the page takes after it.
#if DEBUG && os(iOS)
import UIKit

@MainActor
enum TapTiming {
    static let path = ProcessInfo.processInfo.environment["ASTRID_TAP_LOG"]
    private static var observer: NSObjectProtocol?
    private static weak var marker: UIView?
    private static var clearing: DispatchWorkItem?

    static func start() {
        guard path != nil, observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { note in
            MainActor.assumeIsolated {
                guard let window = note.object as? UIWindow, marker == nil else { return }
                window.addGestureRecognizer(TapTimingRecognizer(target: nil, action: nil))
                // Seen in the film, so its frames can be placed against the finger.
                let square = UIView(frame: CGRect(x: 0, y: window.bounds.height * 0.45, width: 10, height: 10))
                square.isUserInteractionEnabled = false
                square.layer.zPosition = 10_000
                window.addSubview(square)
                marker = square
            }
        }
    }

    /// `epoch` is the event's own timestamp as wall time; `late` how long after it this ran.
    static func touch(_ name: String, uptime: TimeInterval, colour: UIColor) {
        let now = ProcessInfo.processInfo.systemUptime
        let epoch = Date().timeIntervalSince1970 - (now - uptime)
        write(["n": "native." + name, "epoch": epoch * 1000, "late": (now - uptime) * 1000])
        marker?.backgroundColor = colour
        clearing?.cancel()
        let clear = DispatchWorkItem { marker?.backgroundColor = .clear }
        clearing = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: clear)
    }

    static func write(_ entry: [String: Any]) {
        guard let path, let data = try? JSONSerialization.data(withJSONObject: entry, options: .sortedKeys) else { return }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        file.seekToEndOfFile()
        file.write(data + Data("\n".utf8))
        file.closeFile()
    }

    /// `n` the step, `now` performance.now() when it was seen, `stamp` the event's own timeStamp.
    static let script = """
    (function () {
      function log(n, stamp, more) {
        var now = performance.now();
        var m = { n: n, now: now, epoch: performance.timeOrigin + now };
        if (typeof stamp === 'number') m.stamp = stamp;
        if (more) m.more = more;
        window.webkit.messageHandlers.keyboardCheck.postMessage({ tapTiming: m });
      }
      // Scripts blocked, as opposed to frames not drawn (`stall`): a 10 ms timer that ran late.
      var beat = performance.now();
      setInterval(function () {
        var t = performance.now();
        if (t - beat > 40) log('js.blocked', undefined, Math.round(t - beat) + ' ms');
        beat = t;
      }, 10);
      try {
        new PerformanceObserver(function (list) {
          list.getEntries().forEach(function (e) {
            log('event.' + e.name, e.startTime, 'handlers ran ' + Math.round(e.processingStart - e.startTime) + '-'
              + Math.round(e.processingEnd - e.startTime) + ' ms after it, painted by ' + e.duration);
          });
        }).observe({ type: 'event', durationThreshold: 16 });
      } catch (e) { log('no event timing'); }
      ['pointerdown', 'touchstart', 'pointerup', 'touchend', 'touchcancel', 'mouseover', 'mousemove', 'mousedown', 'click'].forEach(function (n) {
        document.addEventListener(n, function (e) {
          log(n, e.timeStamp);
          if (n === 'click') {
            requestAnimationFrame(function () { log('frame1.afterClick'); requestAnimationFrame(function () { log('frame2.afterClick'); }); });
          }
        }, { capture: true, passive: true });
      });
      var PANEL = '.task-panel-mobile[data-task-pane], .task-panel-desktop', last = null;
      function look() {
        var p = document.querySelector(PANEL), c = p ? p.className : null;
        if (c === last) return;
        log(last === null ? 'panel.added' : c === null ? 'panel.removed' : 'panel.class', undefined, String(c).slice(0, 160));
        last = c;
      }
      new MutationObserver(look).observe(document, { subtree: true, childList: true, attributes: true, attributeFilter: ['class'] });
      ['transitionrun', 'transitionstart', 'transitionend', 'transitioncancel', 'animationstart', 'animationend'].forEach(function (n) {
        document.addEventListener(n, function (e) {
          if (e.target && e.target.matches && e.target.matches(PANEL)) log('panel.' + n, e.timeStamp, e.propertyName || e.animationName);
        }, true);
      });
      // Main-thread stalls: a gap between two frames of more than three.
      var before = performance.now();
      requestAnimationFrame(function tick() {
        var t = performance.now();
        if (t - before > 50) log('stall', undefined, Math.round(t - before) + ' ms');
        before = t;
        requestAnimationFrame(tick);
      });
      try {
        new PerformanceObserver(function (list) {
          list.getEntries().forEach(function (e) {
            log('resource', e.startTime, Math.round(e.duration) + ' ms ' + e.name.split('?')[0].slice(-90));
          });
        }).observe({ type: 'resource', buffered: false });
      } catch (e) { log('no resource timing'); }
      window.addEventListener('load', function () {
        log('load');
        fetch('/api/health').then(function (r) { return r.json(); }).then(function (j) { log('commit', undefined, j.commitSha); });
      });
    })();
    """
}

private final class TapTimingRecognizer: UIGestureRecognizer {
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { TapTiming.touch("down", uptime: touch.timestamp, colour: .magenta) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { TapTiming.touch("up", uptime: touch.timestamp, colour: .green) }
        state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { TapTiming.touch("cancelled", uptime: touch.timestamp, colour: .green) }
        state = .failed
    }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}
#endif
