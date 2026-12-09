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
        Stream(title: "Apple HLS sample – MPEG-TS segments",
               url: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8",
               subtitleURL: nil),
        Stream(title: "Direct MP4 test – 1080p H.264",
               url: "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_1MB.mp4",
               subtitleURL: nil)
    ]

    static let channelListTitle = "Demo channel guide"
    static let channelListURL = "https://raw.githubusercontent.com/HamzaMuhammad867/mediadeck-tvos/main/DemoMedia/demo-channels.m3u"
}
