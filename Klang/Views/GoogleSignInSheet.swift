import SwiftUI
import WebKit

/// In-app Google / YouTube Music sign-in sheet.
/// Extracts authentication cookies directly on-device and saves them exclusively to iOS Keychain.
struct GoogleSignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSignedIn: () -> Void

    @State private var statusText: String = "Google 계정으로 YouTube Music에 로그인해 주세요."
    @State private var didComplete: Bool = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(KlangTheme.accent)
                    Text(statusText)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(KlangTheme.surface)

                YouTubeLoginWebView { cookieHeader, sapisid in
                    guard !didComplete else { return }
                    didComplete = true
                    KeychainAuthStore.shared.saveSession(
                        cookieHeader: cookieHeader,
                        sapisid: sapisid,
                        hint: "YouTube Music 계정 연동됨"
                    )
                    statusText = "연동 완료! 보관함을 동기화합니다..."
                    onSignedIn()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        dismiss()
                    }
                }
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
            .navigationTitle("YouTube Music 로그인")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("닫기") { dismiss() }
                        .foregroundStyle(KlangTheme.textSecondary)
                }
            }
        }
    }
}

private struct YouTubeLoginWebView: UIViewRepresentable {
    let onCaptured: (String, String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCaptured: onCaptured)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1"

        // Clear stale Google cookies if re-logging in cleanly
        let loginURL = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F")!
        webView.load(URLRequest(url: loginURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCaptured: (String, String) -> Void
        private var finished = false

        init(onCaptured: @escaping (String, String) -> Void) {
            self.onCaptured = onCaptured
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            checkCookies(webView)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            checkCookies(webView)
        }

        private func checkCookies(_ webView: WKWebView) {
            guard !finished else { return }
            let host = webView.url?.host ?? ""
            guard host.contains("youtube.com") else { return }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.finished else { return }
                let ytCookies = cookies.filter { c in
                    c.domain.contains("youtube.com") || c.domain.contains("google.com")
                }
                var map: [String: String] = [:]
                for c in ytCookies {
                    map[c.name] = c.value
                }
                let sapisid = map["SAPISID"] ?? map["__Secure-3PAPISID"] ?? ""
                let hasLogin = !sapisid.isEmpty && (map["SID"] != nil || map["__Secure-3PSID"] != nil)
                guard hasLogin else { return }

                let header = map.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
                self.finished = true
                DispatchQueue.main.async {
                    self.onCaptured(header, sapisid)
                }
            }
        }
    }
}
