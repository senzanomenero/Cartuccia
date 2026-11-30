import Foundation

/// Versione pubblicata sul Play Store, letta dalla pagina pubblica dell'app. Al meglio delle possibilità:
/// per molte app Google non la mostra («Varia in base al dispositivo») e allora non si sa.
public enum PlayStore {
    public static func pageURL(_ package: String) -> URL {
        URL(string: "https://play.google.com/store/apps/details?id=\(package)&hl=en&gl=US")!
    }

    /// Chi siamo, senza fingerci un browser.
    public static let userAgent = "Cartuccia/0.1"
    public static func request(_ package: String) -> URLRequest {
        var r = URLRequest(url: pageURL(package), timeoutInterval: 15)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return r
    }

    public static func version(html: String) -> String? {
        let patterns = [#"\[\[\["([^"]{1,40})"\]\],\[\[\[\d+\]\],\[\[\[\d+,"[^"]*"\]\]\]\]"#,
                        #"\[\[\["(\d+(?:\.\d+)+[^"]{0,40})"\]\]"#]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let r = Range(m.range(at: 1), in: html) else { continue }
                let v = String(html[r])
                if v.first?.isNumber == true { return v }
            }
        }
        return nil
    }
}
