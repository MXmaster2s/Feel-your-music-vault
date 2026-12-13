import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct FeelWidgets: WidgetBundle {
    var body: some Widget {
        FeelLiveActivity()
        FeelHomeWidget()
    }
}

private typealias State = FeelActivityAttributes.ContentState
struct FeelLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FeelActivityAttributes.self) { context in
            // Lock Screen and Notification Center: the same as the opened Dynamic Island.
            VStack(spacing: 12) {
                TopRow(state: context.state)
                VolumeRow(state: context.state)
                ButtonRow(state: context.state)
            }
            .padding(16)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Mark(size: 36).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PlayButton(state: context.state, size: 36).padding(.trailing, 2)
                }
                DynamicIslandExpandedRegion(.center) {
                    Titles(state: context.state)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        VolumeRow(state: context.state)
                        ButtonRow(state: context.state)
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Mark(size: 22)
            } compactTrailing: {
                // Playing on another device (Apple TV, HomePod…): its symbol.
                Image(systemName: !["iphone", "headphones"].contains(context.state.outputIcon) ? context.state.outputIcon
                      : (context.state.isPlaying ? "waveform" : "pause.fill"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolEffect(.variableColor.iterative, isActive: context.state.isPlaying)
            } minimal: {
                Mark(size: 22)
            }
            .keylineTint(.white)
        }
    }
}

// MARK: Home Screen widget

private struct FeelEntry: TimelineEntry {
    var date: Date
    var state: State
}

private struct FeelProvider: TimelineProvider {
    static let sample = State(track: "my-music.mp3", isPlaying: false, volume: 0.9, hasFolder: true,
                              outputIcon: "iphone", pressStart: nil, pressEnd: nil)
    func placeholder(in context: Context) -> FeelEntry { FeelEntry(date: .now, state: Self.sample) }
    func getSnapshot(in context: Context, completion: @escaping (FeelEntry) -> Void) {
        completion(FeelEntry(date: .now, state: FeelShared.load() ?? Self.sample))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<FeelEntry>) -> Void) {
        completion(Timeline(entries: [FeelEntry(date: .now, state: FeelShared.load() ?? Self.sample)], policy: .never))
    }
}

/// The opened Dynamic Island on the Home Screen, without the X.
struct FeelHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FeelShared.widgetKind, provider: FeelProvider()) { entry in
            FeelWidgetView(state: entry.state)
        }
        .configurationDisplayName("Feel")
        .description("Feel on your Home Screen: play, pause, loop and change the volume without opening the app.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct FeelWidgetView: View {
    var state: State
    @Environment(\.widgetFamily) private var family
    var body: some View {
        if family == .systemLarge {
            FeelLarge(state: state)
                .containerBackground(widgetPage, for: .widget)
        } else {
            // The opened Dynamic Island, without the X.
            VStack(spacing: 8) {
                TopRow(state: state)
                VolumeRow(state: state)
                ButtonRow(state: state, showClose: false)
            }
            .containerBackground(.black, for: .widget)
        }
    }
}
