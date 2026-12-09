import Foundation

/// Openly licensed / public test streams. CI (scripts/verify_streams.sh) checks every https URL
/// in this file on each build, so dead links are caught before they reach the TV.
enum DemoContent {
    struct Stream {
        let title: String
        let url: String
        let subtitleURL: String?
    }

    static let repoRaw = "https://raw.githubusercontent.com/HamzaMuhammad867/mediadeck-tvos/main/DemoMedia"

    static let streams: [Stream] = [
        Stream(title: "Apple HLS sample – adaptive, multi-audio, subtitles",
               url: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8",
               subtitleURL: nil),
        Stream(title: "Big Buck Bunny – HLS (Blender, CC BY)",
               url: "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
               subtitleURL: nil),
        Stream(title: "Tears of Steel – HLS (Blender, CC BY)",
               url: "https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8",
               subtitleURL: nil),
        Stream(title: "External subtitle test (WebVTT)",
               url: "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
               subtitleURL: "https://raw.githubusercontent.com/HamzaMuhammad867/mediadeck-tvos/main/DemoMedia/subtitle-test.vtt"),
        Stream(title: "Live test stream (Akamai)",
               url: "https://cph-p2p-msl.akamaized.net/hls/live/2000341/test/master.m3u8",
               subtitleURL: nil)
    ]

    static let channelListTitle = "Demo channel guide"
    static let channelListURL = "https://raw.githubusercontent.com/HamzaMuhammad867/mediadeck-tvos/main/DemoMedia/demo-channels.m3u"
}
