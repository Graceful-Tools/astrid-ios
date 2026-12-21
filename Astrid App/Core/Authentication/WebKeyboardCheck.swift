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
              let index = arguments.firstIndex(of: urlArgument),
              index + 1 < arguments.count
        else { return nil }
        let raw = arguments[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty,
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
        return Configuration(url: url, cookieName: name, cookieValue: value,
                             cookieDomain: host, cookieIsSecure: scheme == "https")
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

#if DEBUG && os(iOS)
import Combine
import SwiftUI
import WebKit

/// The web app, full screen, with the keyboard left to WebKit as Safari leaves it: the web view
/// does not shrink for the keyboard (`ignoresSafeArea(.keyboard)`), its visual viewport does.
struct WebKeyboardCheckView: View {
    let configuration: WebKeyboardCheck.Configuration
    @StateObject private var page = WebKeyboardCheckPage()

    var body: some View {
        VStack {
            // A page that never loads says why here, so a failed run names its cause (ADEV-984:
            // the first live run showed a blank page on every device and nothing else).
            Text(verbatim: page.problem.isEmpty ? page.location : page.problem)
                .accessibilityIdentifier(WebKeyboardCheck.urlIdentifier)
            WebKeyboardCheckWebView(configuration: configuration, page: page)
        }
        .ignoresSafeArea(.keyboard)
    }
}

/// Where the web view is: path and query, which is what tells one list or task from another.
final class WebKeyboardCheckPage: ObservableObject {
    @Published var location = ""
    /// Why the page is not showing: a failed load, an error status or a blocked navigation.
    @Published var problem = ""
}

private struct WebKeyboardCheckWebView: UIViewRepresentable {
    let configuration: WebKeyboardCheck.Configuration
    let page: WebKeyboardCheckPage

    func makeCoordinator() -> Coordinator { Coordinator(configuration: configuration, page: page) }

    func makeUIView(context: Context) -> WKWebView {
        let webConfiguration = WKWebViewConfiguration()
        // Nothing the check signs in with outlives the run.
        webConfiguration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: webConfiguration)
        webView.isInspectable = true
        webView.navigationDelegate = context.coordinator
        context.coordinator.observe(webView)
        // A page load as Safari makes it: no `x-platform` header, since this is the WEB app being
        // looked at, not the iOS app calling its API (the analytics would count it as iOS).
        let request = URLRequest(url: configuration.url)
        // Load once, after the session cookie is set. The cookie store's callback is not always
        // called before a page has loaded, so after a few seconds load anyway and say so.
        let coordinator = context.coordinator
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

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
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
