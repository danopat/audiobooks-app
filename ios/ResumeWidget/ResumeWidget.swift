import SwiftUI
import WidgetKit

private let ground = Color(red: 0.125, green: 0.137, blue: 0.169)
private let accent = Color(red: 1, green: 0.702, blue: 0.361)
private let onAccent = Color(red: 0.141, green: 0.078, blue: 0)

struct BookEntry: TimelineEntry {
  var date = Date()
  var title: String?
  var author = ""
  var left = ""
  var percent = 0
  var playing = false
  var cover: UIImage?

  /// What the app last wrote for the widget.
  static func current() -> BookEntry {
    let data = UserDefaults(suiteName: "group.com.danopat.audiobooksApp")
    return BookEntry(
      title: data?.string(forKey: "title"),
      author: data?.string(forKey: "author") ?? "",
      left: data?.string(forKey: "left") ?? "",
      percent: data?.integer(forKey: "percent") ?? 0,
      playing: data?.bool(forKey: "playing") ?? false,
      cover: data?.string(forKey: "cover").flatMap(UIImage.init(contentsOfFile:)))
  }
}

struct BookProvider: TimelineProvider {
  func placeholder(in context: Context) -> BookEntry {
    BookEntry(title: "Your book", author: "Author", left: "2h 10m left", percent: 40)
  }

  func getSnapshot(in context: Context, completion: @escaping (BookEntry) -> Void) {
    let entry = BookEntry.current()
    completion(context.isPreview && entry.title == nil ? placeholder(in: context) : entry)
  }

  // The app asks for a new timeline whenever something changes.
  func getTimeline(in context: Context, completion: @escaping (Timeline<BookEntry>) -> Void) {
    completion(Timeline(entries: [BookEntry.current()], policy: .never))
  }
}

struct ResumeWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: BookEntry

  var body: some View {
    Group {
      if entry.title == nil {
        Text("Open the app to pick a book")
          .foregroundStyle(.white)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      } else if family == .systemSmall {
        VStack(alignment: .leading, spacing: 8) {
          HStack(alignment: .top) {
            cover(size: 64)
            Spacer(minLength: 0)
            button
          }
          Spacer(minLength: 0)
          words
        }
      } else {
        HStack(spacing: 14) {
          cover(size: 104)
          VStack(alignment: .leading, spacing: 8) {
            words
            HStack {
              Spacer(minLength: 0)
              button
            }
          }
        }
      }
    }
    .containerBackground(ground, for: .widget)
  }

  private var words: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(entry.title ?? "")
        .font(.headline)
        .foregroundStyle(.white)
        .lineLimit(family == .systemSmall ? 1 : 2)
      Text(entry.left)
        .font(.subheadline)
        .foregroundStyle(.white.opacity(0.7))
        .lineLimit(1)
      ProgressView(value: Double(min(max(entry.percent, 0), 100)), total: 100)
        .tint(accent)
    }
  }

  @ViewBuilder private func cover(size: CGFloat) -> some View {
    if let image = entry.cover {
      Image(uiImage: image)
        .resizable()
        .scaledToFill()
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }
  }

  private var button: some View {
    Button(intent: ToggleBookIntent()) {
      Image(systemName: entry.playing ? "pause.fill" : "play.fill")
        .font(.title2)
        .foregroundStyle(onAccent)
        .frame(width: 48, height: 48)
        .background(accent, in: Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(entry.playing ? "Pause" : "Resume")
  }
}

@main
struct ResumeWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "ResumeWidget", provider: BookProvider()) {
      ResumeWidgetView(entry: $0)
    }
    .configurationDisplayName("Resume")
    .description("Your current book, with a button to resume it.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}
