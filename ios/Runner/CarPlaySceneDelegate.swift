import CarPlay
import UIKit

/// The app on a car's screen: what you are listening to, the library, series
/// and downloads. The lists come from the Dart side through `PhoneBridge`.
class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate,
  CPNowPlayingTemplateObserver
{
  private struct Row {
    let id: String
    let title: String
    let detail: String
    let progress: Double
    let playing: Bool
    let cover: URL?

    init?(_ value: Any) {
      guard let map = value as? [String: Any], let id = map["id"] as? String else { return nil }
      self.id = id
      title = map["title"] as? String ?? ""
      detail = map["detail"] as? String ?? ""
      progress = map["progress"] as? Double ?? 0
      playing = map["playing"] as? Bool ?? false
      cover = (map["cover"] as? String).flatMap(URL.init(string:))
    }
  }

  private var controller: CPInterfaceController?
  private var bridge: PhoneBridge? {
    (UIApplication.shared.delegate as? AppDelegate)?.bridge
  }
  private let covers = NSCache<NSURL, UIImage>()

  private let listening = CarPlaySceneDelegate.tab("Listening", "headphones")
  private let library = CarPlaySceneDelegate.tab("Library", "books.vertical")
  private let series = CarPlaySceneDelegate.tab("Series", "square.stack")
  private let downloads = CarPlaySceneDelegate.tab("Downloads", "arrow.down.circle")

  private static func tab(_ title: String, _ image: String) -> CPListTemplate {
    let template = CPListTemplate(title: title, sections: [])
    template.tabTitle = title
    template.tabImage = UIImage(systemName: image)
    return template
  }

  // MARK: Connecting

  func templateApplicationScene(
    _ scene: CPTemplateApplicationScene, didConnect controller: CPInterfaceController
  ) {
    self.controller = controller
    controller.setRootTemplate(
      CPTabBarTemplate(templates: [listening, library, series, downloads]),
      animated: false, completion: nil)
    setUpNowPlaying()
    bridge?.onChange = { [weak self] in self?.reload() }
    reload()
  }

  func templateApplicationScene(
    _ scene: CPTemplateApplicationScene,
    didDisconnectInterfaceController controller: CPInterfaceController
  ) {
    self.controller = nil
    bridge?.onChange = nil
    CPNowPlayingTemplate.shared.remove(self)
  }

  // MARK: Lists

  private func reload() {
    // Before Dart has started there is no answer. It calls `changed` then.
    bridge?.call("library") { [weak self] answer in
      guard let self, let map = answer as? [String: Any] else { return }
      self.show(map)
    }
  }

  private func show(_ map: [String: Any]) {
    func rows(_ key: String) -> [Row] { (map[key] as? [Any] ?? []).compactMap(Row.init) }
    let signedIn = map["signedIn"] as? Bool ?? false
    let empty = { (text: String) in [signedIn ? text : "Sign in on your iPhone first."] }

    let started = rows("listening")
    let next = rows("next")
    var sections: [CPListSection] = []
    if !started.isEmpty { sections.append(section(started, header: nil)) }
    if !next.isEmpty { sections.append(section(next, header: "Next in your series")) }
    listening.emptyViewSubtitleVariants = empty("Books you start show up here.")
    listening.updateSections(sections)

    library.emptyViewSubtitleVariants = empty("This library has no audiobooks yet.")
    library.updateSections(byLetter(rows("books")))

    downloads.emptyViewSubtitleVariants = empty("Download books on your iPhone.")
    let saved = rows("downloads")
    downloads.updateSections(saved.isEmpty ? [] : [section(saved, header: nil)])

    series.emptyViewSubtitleVariants = empty("None of these books are in a series.")
    let groups = (map["series"] as? [[String: Any]] ?? []).prefix(CPListTemplate.maximumItemCount)
    let items = groups.map { group -> CPListItem in
      let title = group["title"] as? String ?? ""
      let books = (group["books"] as? [Any] ?? []).compactMap(Row.init)
      let item = CPListItem(
        text: title, detailText: books.count == 1 ? "1 book" : "\(books.count) books")
      item.accessoryType = .disclosureIndicator
      item.handler = { [weak self] _, done in
        guard let self, let controller = self.controller else { return done() }
        let list = CPListTemplate(title: title, sections: [self.section(books, header: nil)])
        controller.pushTemplate(list, animated: true) { _, _ in done() }
      }
      return item
    }
    series.updateSections(items.isEmpty ? [] : [CPListSection(items: items)])
  }

  private func section(_ rows: [Row], header: String?, index: String? = nil) -> CPListSection {
    CPListSection(
      items: rows.prefix(CPListTemplate.maximumItemCount).map(item),
      header: header, sectionIndexTitle: index)
  }

  /// Splits an ordered list by first letter, for the letters at its side.
  private func byLetter(_ all: [Row]) -> [CPListSection] {
    var groups: [(String, [Row])] = []
    for row in all.prefix(CPListTemplate.maximumItemCount) {
      let first = row.title.first.map { String($0).uppercased() } ?? "#"
      let letter = first.first?.isLetter == true ? first : "#"
      if groups.last?.0 == letter {
        groups[groups.count - 1].1.append(row)
      } else {
        groups.append((letter, [row]))
      }
    }
    return groups.prefix(CPListTemplate.maximumSectionCount).map {
      section($0.1, header: $0.0, index: $0.0)
    }
  }

  private func item(_ row: Row) -> CPListItem {
    let item = CPListItem(text: row.title, detailText: row.detail)
    item.playbackProgress = CGFloat(row.progress)
    item.isPlaying = row.playing
    item.handler = { [weak self] _, done in self?.play(row.id, done) ?? done() }
    if let url = row.cover { load(url, into: item) }
    return item
  }

  private func play(_ id: String, _ done: @escaping () -> Void) {
    bridge?.call("play", ["id": id]) { [weak self] answer in
      defer { done() }
      guard let self, let controller = self.controller else { return }
      if answer as? Bool == true {
        if controller.topTemplate !== CPNowPlayingTemplate.shared {
          controller.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
        }
      } else {
        let ok = CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
          self?.controller?.dismissTemplate(animated: true, completion: nil)
        }
        controller.presentTemplate(
          CPAlertTemplate(titleVariants: ["This book can't be played now."], actions: [ok]),
          animated: true, completion: nil)
      }
    }
  }

  private func load(_ url: URL, into item: CPListItem) {
    if let image = covers.object(forKey: url as NSURL) {
      item.setImage(image)
      return
    }
    let size = CPListItem.maximumImageSize
    URLSession.shared.dataTask(with: url) { [weak self, weak item] data, _, _ in
      guard let image = data.flatMap(UIImage.init(data:))?.preparingThumbnail(of: size)
      else { return }
      DispatchQueue.main.async {
        self?.covers.setObject(image, forKey: url as NSURL)
        item?.setImage(image)
      }
    }.resume()
  }

  // MARK: Now playing

  private func setUpNowPlaying() {
    let playing = CPNowPlayingTemplate.shared
    playing.add(self)
    playing.isUpNextButtonEnabled = true
    playing.upNextTitle = "Chapters"
    playing.updateNowPlayingButtons([
      CPNowPlayingPlaybackRateButton { [weak self] _ in self?.bridge?.call("speed") }
    ])
  }

  func nowPlayingTemplateUpNextButtonTapped(_ template: CPNowPlayingTemplate) {
    bridge?.call("chapters") { [weak self] answer in
      guard let self, let controller = self.controller,
        let chapters = answer as? [[String: Any]], !chapters.isEmpty
      else { return }
      // Long books can have more chapters than a list holds: start near here.
      let current = chapters.firstIndex { $0["current"] as? Bool == true } ?? 0
      let room = CPListTemplate.maximumItemCount
      let from = max(0, min(current - 3, chapters.count - room))
      let items = chapters.enumerated().dropFirst(from).prefix(room).map {
        index, chapter -> CPListItem in
        let item = CPListItem(
          text: chapter["title"] as? String, detailText: chapter["detail"] as? String)
        item.isPlaying = index == current
        item.handler = { [weak self] _, done in
          self?.bridge?.call("chapter", ["index": index])
          self?.controller?.popTemplate(animated: true, completion: nil)
          done()
        }
        return item
      }
      controller.pushTemplate(
        CPListTemplate(title: "Chapters", sections: [CPListSection(items: items)]),
        animated: true, completion: nil)
    }
  }
}
