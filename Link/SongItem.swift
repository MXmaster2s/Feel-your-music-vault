import AVFoundation

/// A song opened with exact timing. Without it an MP3's length is an estimate (seconds off for
/// some files) and a seek lands on the nearest MP3 frame (26 ms steps) while the player
/// reports the place that was asked for. Feel and Feel TV both play from their own copy and
/// must be at the same sample, so both open every song this way.
enum SongItem {
    static func asset(_ url: URL) -> AVURLAsset {
        AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    }
    static func make(_ url: URL) -> AVPlayerItem { AVPlayerItem(asset: asset(url)) }
}
