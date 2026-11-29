import SwiftUI
import AVFoundation
import CoreTransferable
import UniformTypeIdentifiers

// ============================================================================
// App 背景层：默认极光 / 用户图片 / 用户视频（本机沙盒 backgrounds 目录）
// 媒体之上叠加压暗 + 模糊，保证任何模式下内容可读。
// 视频为静音循环播放（AVQueuePlayer + AVPlayerLooper）。
// ============================================================================

struct AppBackgroundView: View {
    var kind: BackgroundKind
    var assetURL: URL?
    var dim: Double
    var blur: Double

    var body: some View {
        ZStack {
            media
                .blur(radius: blur)
            Color.black.opacity(dim)
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var media: some View {
        switch kind {
        case .aurora:
            OceanBackground()
        case .image:
            if let assetURL, let image = UIImage(contentsOfFile: assetURL.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                OceanBackground()
            }
        case .video:
            if let assetURL {
                LoopingVideoView(url: assetURL)
            } else {
                OceanBackground()
            }
        }
    }
}

/// 循环播放的静音背景视频
private struct LoopingVideoView: UIViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerContainer {
        let view = PlayerContainer()
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        let item = AVPlayerItem(url: url)
        context.coordinator.looper = AVPlayerLooper(player: player, templateItem: item)
        view.playerLayer.player = player
        player.play()
        return view
    }

    func updateUIView(_ uiView: PlayerContainer, context: Context) {}

    static func dismantleUIView(_ uiView: PlayerContainer, context: Context) {
        uiView.playerLayer.player?.pause()
        uiView.playerLayer.player = nil
        context.coordinator.looper = nil
    }

    final class Coordinator {
        var looper: AVPlayerLooper?
    }
}

final class PlayerContainer: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        guard let layer = layer as? AVPlayerLayer else {
            fatalError("PlayerContainer 的 layer 必须是 AVPlayerLayer")
        }
        return layer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
        playerLayer.videoGravity = .resizeAspectFill
    }
}

/// 视频导入用 Transferable：把系统选择器给的临时文件立即搬进沙盒，返回稳定 URL。
struct VideoTransferable: Transferable {
    let url: URL
    let storedName: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("backgrounds")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let name = "bg-" + UUID().uuidString
            let dest = dir.appendingPathComponent(name)
            // FileRepresentation 的闭包收到的是 ReceivedTransferredFile，真实文件在 .file
            try? FileManager.default.moveItem(at: received.file, to: dest)
            return VideoTransferable(url: dest, storedName: name)
        }
    }
}

#Preview {
    AppBackgroundView(kind: .aurora, assetURL: nil, dim: 0.35, blur: 12)
}