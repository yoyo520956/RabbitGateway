import SwiftUI

/// 兔子网关 App 入口。
/// 全部数据保存在本机沙盒，无账户、无服务器、无网络服务端。
@main
struct RabbitGatewayApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}