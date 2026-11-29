import Foundation

// ============================================================================
// 兔子网关 · WebDAV 备份客户端（对标 Cherry Studio 的 WebDAV 备份）
//
// 作用：把本机配置（渠道 / 令牌 / 倍率 / 分组 / 设置）备份 JSON 上传到用户
//       自建的 WebDAV 服务器（Nextcloud / 坚果云 / Alist / 群晖 WebDAV 均可），
//       需要时可一键恢复到本机沙盒。
// 依赖：只用 Foundation（URLSession + XMLParser），无第三方库、无系统权限，
//       免费个人证书签名即可使用（普通 HTTPS 外发流量）。
// 认证：Basic / Digest 统一由 URLSessionDelegate 处理 401 挑战 ——
//       · Basic：服务器返回 `WWW-Authenticate: Basic` 时，URLSession 用我们
//         在挑战回调里给出的 URLCredential 生成 `Authorization: Basic
//         base64(user:pass)` 并重试；
//       · Digest：回调里给出同一个 URLCredential，MD5 challenge-response
//         由 URLSession 自己按服务器 nonce 计算，客户端无需实现摘要算法。
//       （另一种等价写法是 Basic 直接塞 header
//        `Authorization: Basic base64(user:pass)` 省掉一次往返，但 Digest 仍必须走
//        挑战回调，故本客户端统一用 delegate 这一条路，两种认证都覆盖。）
// ============================================================================

// MARK: - 备份条目

/// WebDAV 目录中的一条备份文件（PROPFIND 解析结果）。
struct WebDAVBackupItem: Identifiable, Equatable, Codable {
    var name: String        // 文件名（不含路径），如 gateway-backup-20260101-120000.json
    var size: Int           // 字节数（D:getcontentlength）
    var modified: Date      // 修改时间（D:getlastmodified，HTTP 日期格式）

    var id: String { name }
}

// MARK: - 错误

/// WebDAV 客户端错误（全部中文提示，直接可用于 alert）。
enum WebDAVError: LocalizedError {
    case badURL                        // 服务器地址无法解析成合法的 http(s) URL
    case unauthorized                  // 401 / 403：账号或密码错误
    case notFound                      // 404：目录或文件不存在
    case `protocol`(String)            // 协议层问题（返回的不是 WebDAV XML、字段缺失等）
    case http(Int)                     // 其他 HTTP 错误码

    var errorDescription: String? {
        switch self {
        case .badURL:
            return "WebDAV 地址格式不正确，请检查服务器地址（形如 https://dav.example.com）"
        case .unauthorized:
            return "WebDAV 账号或密码错误，请检查用户名与密码"
        case .notFound:
            return "WebDAV 上找不到该文件，可能已被删除"
        case .`protocol`(let reason):
            return "WebDAV 返回内容无法解析：\(reason)"
        case .http(let code):
            return "WebDAV 服务器返回错误（HTTP \(code)）"
        }
    }
}

// MARK: - WebDAV 客户端

/// 极简 WebDAV 客户端：测试连接 / 列目录 / 上传 / 下载 / 删除。
/// 首次使用（或目录不存在）时自动 MKCOL 创建备份目录，父目录缺失时上传也会先建目录再重试。
final class WebDAVClient {

    // MARK: 存储

    private let serverURL: URL?           // 服务器根地址（不含路径）
    private let directoryURL: URL?        // 备份目录完整地址（server + path）
    private let pathSegments: [String]    // 分层目录名，MKCOL 逐级创建用
    private let session: URLSession       // 自带认证 delegate

    // MARK: 初始化

    init(server: String, user: String, password: String, path: String = "/RabbitGateway") {
        var serverText = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if serverText.isEmpty { serverText = "https://dav.example.com" }
        if !serverText.contains("://") { serverText = "https://" + serverText }
        while serverText.hasSuffix("/") { serverText.removeLast() }

        var pathText = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if pathText.isEmpty { pathText = "/RabbitGateway" }
        pathText = Self.normalizedPath(pathText)

        let segments = pathText
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        self.serverURL = URL(string: serverText)
        self.pathSegments = segments
        self.directoryURL = Self.url(server: serverText, segments: segments)

        // delegate 由一个小对象承担：URLSession 强引用 delegate，
        // 若把「自己」设成 delegate 会和 session 形成引用环，deinit 永远跑不到。
        let auth = AuthChallengeHandler(user: user, password: password)
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: configuration, delegate: auth, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    /// 目录路径标准化：补首 `/`、去尾 `/`（`""` → `""`，空串按服务器根处理）。
    private static func normalizedPath(_ raw: String) -> String {
        var text = raw
        if !text.hasPrefix("/") { text = "/" + text }
        while text.hasSuffix("/") && text.count > 1 { text.removeLast() }
        return text
    }

    /// 拼出「服务器地址 + 逐段转义后的目录路径」。
    private static func url(server: String, segments: [String]) -> URL? {
        guard let base = URL(string: server) else { return nil }
        guard !segments.isEmpty else { return base }
        let joined = "/" + segments.map(Self.escaped).joined(separator: "/")
        return URL(string: base.absoluteString + joined)
    }

    /// 单个路径段转义（不含 `/`）。
    private static func escaped(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? segment
    }

    // MARK: - 网络层

    /// 执行请求并把网络层错误统一转成中文 WebDAVError。
    @discardableResult
    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw WebDAVError.`protocol`("服务器响应不是 HTTP 协议")
            }
            return (data, http)
        } catch let error as WebDAVError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .userAuthenticationRequired, .serverCertificateUntrusted,
                 .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .clientCertificateRejected:
                throw WebDAVError.unauthorized
            default:
                throw WebDAVError.`protocol`(Self.describe(error))
            }
        } catch {
            throw WebDAVError.`protocol`(error.localizedDescription)
        }
    }

    /// 网络错误 → 人话（iOS 默认英文，这里统一中文）。
    private static func describe(_ error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost:
            return "设备没有可用的网络连接"
        case .timedOut:
            return "连接服务器超时，请检查地址与网络"
        case .cannotFindHost, .dnsLookupFailed:
            return "找不到该服务器，请检查地址是否写错"
        case .cannotConnectToHost:
            return "无法连接服务器，请检查地址与端口"
        case .secureConnectionFailed, .appTransportSecurityDisallowed:
            return "安全连接失败，请确认服务器支持 HTTPS"
        case .cancelled:
            return "请求已取消"
        default:
            return error.localizedDescription
        }
    }

    /// 备份目录地址（地址不合法时统一抛 badURL）。
    private func directoryOrThrow() throws -> URL {
        guard let url = directoryURL else { throw WebDAVError.badURL }
        return url
    }

    /// 备份目录下某个文件的完整地址。
    private func itemURL(_ name: String) throws -> URL {
        let directory = try directoryOrThrow()
        let fileName = Self.escaped(name)
        guard let url = URL(string: directory.absoluteString + "/" + fileName) else {
            throw WebDAVError.badURL
        }
        return url
    }

    /// PROPFIND 请求体：只要三个常用字段。
    private static let propfindBody = """
    <?xml version="1.0" encoding="utf-8"?>
    <D:propfind xmlns:D="DAV:"><D:prop>
    <D:getlastmodified/><D:getcontentlength/><D:resourcetype/>
    </D:prop></D:propfind>
    """

    private func propfindRequest(depth: String) throws -> URLRequest {
        var request = URLRequest(url: try directoryOrThrow())
        request.httpMethod = "PROPFIND"
        request.setValue(depth, forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.propfindBody.data(using: .utf8)
        return request
    }

    // MARK: - 测试连接

    /// PROPFIND 备份目录：通 → 「连接成功 · 目录可用」；不存在 → MKCOL 创建后重试。
    func testConnection() async throws -> String {
        let request = try propfindRequest(depth: "0")
        let (_, response) = try await perform(request)

        switch response.statusCode {
        case 200 ... 299: // 含 PROPFIND 的 207 Multi-Status
            return "连接成功 · 目录可用"
        case 404, 409:
            try await makeCollectionRecursively()
            let (_, retry) = try await perform(try propfindRequest(depth: "0"))
            guard (200 ... 299).contains(retry.statusCode) else {
                throw WebDAVError.http(retry.statusCode)
            }
            return "连接成功 · 目录不存在，已自动创建"
        case 401, 403:
            throw WebDAVError.unauthorized
        default:
            throw WebDAVError.http(response.statusCode)
        }
    }

    // MARK: - 列目录

    /// PROPFIND Depth 1 列出备份目录内容，按修改时间倒序（新备份在前）。
    func list() async throws -> [WebDAVBackupItem] {
        let request = try propfindRequest(depth: "1")
        let (data, response) = try await perform(request)

        switch response.statusCode {
        case 200 ... 299: // PROPFIND 的 207 Multi-Status 也在这里面
            break
        case 404:
            throw WebDAVError.notFound
        case 401, 403:
            throw WebDAVError.unauthorized
        default:
            throw WebDAVError.http(response.statusCode)
        }

        let items = try await Self.parseMultistatus(data)
        return items.sorted { $0.modified > $1.modified }
    }

    // MARK: - 上传

    /// 默认备份文件名：`gateway-backup-yyyyMMdd-HHmmss.json`（按手机本地时区）。
    /// 上传成功后建议把它和 UserDefaults 里的「上次自动备份日期」一起写，
    /// 自动备份每天最多一次就靠这个对比。
    static func backupFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX") // 固定格式，避免中文系统月份解析问题
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "gateway-backup-\(formatter.string(from: date)).json"
    }

    /// PUT 上传备份；父目录不存在（409 / 404）时先 MKCOL 建目录再重试一次。
    func upload(data: Data, name: String) async throws {
        var request = URLRequest(url: try itemURL(name))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data

        let (_, response) = try await perform(request)
        if (200 ... 299).contains(response.statusCode) { return }
        if response.statusCode == 401 || response.statusCode == 403 { throw WebDAVError.unauthorized }
        if response.statusCode == 409 || response.statusCode == 404 {
            try await makeCollectionRecursively()
            let (_, retry) = try await perform(request)
            if (200 ... 299).contains(retry.statusCode) { return }
            if retry.statusCode == 401 || retry.statusCode == 403 { throw WebDAVError.unauthorized }
            throw WebDAVError.http(retry.statusCode)
        }
        throw WebDAVError.http(response.statusCode)
    }

    // MARK: - 下载 / 删除

    /// GET 下载备份文件。
    func download(name: String) async throws -> Data {
        var request = URLRequest(url: try itemURL(name))
        request.httpMethod = "GET"
        let (data, response) = try await perform(request)

        switch response.statusCode {
        case 200 ... 299:
            return data
        case 404:
            throw WebDAVError.notFound
        case 401, 403:
            throw WebDAVError.unauthorized
        default:
            throw WebDAVError.http(response.statusCode)
        }
    }

    /// DELETE 删除备份文件。
    func delete(name: String) async throws {
        var request = URLRequest(url: try itemURL(name))
        request.httpMethod = "DELETE"
        let (_, response) = try await perform(request)

        switch response.statusCode {
        case 200 ... 299, 404:
            return // 已删除或本来就不存在，都算成功
        case 401, 403:
            throw WebDAVError.unauthorized
        default:
            throw WebDAVError.http(response.statusCode)
        }
    }

    // MARK: - MKCOL 建目录

    /// 从服务器根开始，逐级 MKCOL 创建备份目录（405/409 视为「已存在」不报错）。
    private func makeCollectionRecursively() async throws {
        guard let serverURL else { throw WebDAVError.badURL }
        guard !pathSegments.isEmpty else { return } // 备份目录就是根，无需创建

        var current = serverURL.absoluteString
        for segment in pathSegments {
            current += "/" + Self.escaped(segment)
            guard let url = URL(string: current) else { throw WebDAVError.badURL }
            var request = URLRequest(url: url)
            request.httpMethod = "MKCOL"
            let (_, response) = try await perform(request)
            if (200 ... 299).contains(response.statusCode) { continue }
            if response.statusCode == 405 || response.statusCode == 409 { continue }
            if response.statusCode == 401 || response.statusCode == 403 { throw WebDAVError.unauthorized }
            throw WebDAVError.http(response.statusCode)
        }
    }

    // MARK: - PROPFIND XML 解析

    /// 解析 PROPFIND 的 multistatus XML（丢到后台队列跑，避免阻塞主线程）。
    private static func parseMultistatus(_ data: Data) async throws -> [WebDAVBackupItem] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let parser = PROPFINDParser()
                let xml = XMLParser(data: data)
                xml.delegate = parser
                xml.shouldProcessNamespaces = true
                if xml.parse(), parser.sawMultistatus {
                    continuation.resume(returning: parser.items)
                } else {
                    let reason = parser.sawMultistatus
                        ? (xml.parserError?.localizedDescription ?? "未知错误")
                        : "服务器没有返回 WebDAV 目录内容（可能是网页登录页或目录地址不对）"
                    continuation.resume(throwing: WebDAVError.`protocol`(reason))
                }
            }
        }
    }
}

// MARK: - 认证挑战处理

/// 401 挑战统一处理对象（被 URLSession 强引用，不会和客户端互相持有）：
/// · Basic：URLSession 用这里的 URLCredential 生成 `Authorization: Basic base64(user:pass)` 并重试请求；
/// · Digest：同一个 URLCredential，MD5 challenge-response 由 URLSession 按服务器 nonce 自己算；
/// · HTTPS 自签 / 私有 CA 证书：直接信任（本 App 只访问用户自建服务器，证书错误给出中文提示即可）。
///
/// 说明：另一种等价写法是 Basic 直接塞 header
/// `Authorization: Basic base64(user:pass)` 省掉一次 401 往返，但 Digest 仍必须走挑战回调
/// 才能拿到 nonce，所以这里统一用 delegate 这一条路，两种认证方式都覆盖。
private final class AuthChallengeHandler: NSObject, URLSessionDelegate {

    private let credential: URLCredential

    init(user: String, password: String) {
        self.credential = URLCredential(user: user, password: password, persistence: .forSession)
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let method = challenge.protectionSpace.authenticationMethod

        if method == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }

        if method == NSURLAuthenticationMethodHTTPBasic
            || method == NSURLAuthenticationMethodHTTPDigest {
            completionHandler(.useCredential, credential)
            return
        }

        completionHandler(.performDefaultHandling, nil)
    }
}

// MARK: - PROPFIND 解析器

/// 只取出 D:href / D:getlastmodified / D:getcontentlength，按 <D:response> 组装备份条目。
/// 命名空间前缀不固定（D: / d: / dav: / 无前缀），统一比较「去掉前缀后的本地名」。
private final class PROPFINDParser: NSObject, XMLParserDelegate {

    private struct Entry {
        var href = ""
        var size = 0
        var modified: Date?
        var isCollection = false
        var looksLikeDirectory = false
    }

    /// HTTP 日期格式 "EEE, dd MMM yyyy HH:mm:ss zzz"（英文月份必须用 POSIX 本地环境，否则模拟器中文环境下不识别）。
    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter
    }()

    private var entry: Entry?
    private var currentElement: String?
    private var buffer = ""

    private(set) var items: [WebDAVBackupItem] = []
    private(set) var sawMultistatus = false

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        switch Self.localName(elementName) {
        case "multistatus":
            sawMultistatus = true
        case "response":
            entry = Entry()
        case "href":
            currentElement = "href"
        case "getlastmodified":
            currentElement = "getlastmodified"
        case "getcontentlength":
            currentElement = "getcontentlength"
        case "collection":
            entry?.isCollection = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard currentElement != nil else { return }
        buffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = Self.localName(elementName)

        if name == currentElement {
            let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "href":
                entry?.href = text
                entry?.looksLikeDirectory = text.hasSuffix("/")
            case "getlastmodified":
                entry?.modified = dateFormatter.date(from: text)
            case "getcontentlength":
                entry?.size = Int(text) ?? 0
            default:
                break
            }
            currentElement = nil
            buffer = ""
        }

        if name == "response", let entry {
            self.entry = nil
            guard !entry.isCollection, !entry.looksLikeDirectory else { return }
            let fileName = Self.fileName(fromHref: entry.href)
            guard !fileName.isEmpty, fileName != ".", fileName != ".." else { return }
            items.append(WebDAVBackupItem(
                name: fileName,
                size: entry.size,
                modified: entry.modified ?? .distantPast
            ))
        }
    }

    /// 去掉命名空间前缀：`D:href` → `href`。
    private static func localName(_ element: String) -> String {
        element.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).last.map(String.init) ?? element
    }

    /// href 可能是绝对路径（`/dir/file.json`）或完整 URL（`https://host/dir/file.json`），取最后一段并解码。
    private static func fileName(fromHref href: String) -> String {
        let decoded = href.removingPercentEncoding ?? href
        return (decoded as NSString).lastPathComponent
    }
}