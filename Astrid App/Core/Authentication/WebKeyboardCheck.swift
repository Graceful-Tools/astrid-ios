import Foundation

#if DEBUG
enum WebKeyboardCheck {
    static let urlArgument = "-keyboardCheckURL"

    struct Configuration: Equatable {
        let url: URL
        let cookieName: String
        let cookieValue: String
        let cookieDomain: String
        let cookieIsSecure: Bool
        var httpCookie: HTTPCookie? { nil }
        func allowsNavigation(to target: URL?) -> Bool { false }
    }

    static func configuration(arguments: [String], cookie: String?, serverBaseURL: String) -> Configuration? {
        nil
    }
}
#endif
