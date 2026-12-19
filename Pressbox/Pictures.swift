// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import SwiftUI
import UIKit

/// Artwork, from the server's resized copies when it has them (see `Picture`),
/// kept in memory and in the system's URL cache.
@MainActor
final class Pictures {
  static let shared = Pictures()

  private let cache = NSCache<NSString, UIImage>()
  /// Keeps what was loaded on disk, so artwork shows offline.
  private let session: URLSession = {
    let configuration = URLSessionConfiguration.default
    configuration.urlCache = URLCache(
      memoryCapacity: 4 << 20, diskCapacity: 200 << 20,
      directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("artwork", isDirectory: true))
    configuration.requestCachePolicy = .returnCacheDataElseLoad
    return URLSession(configuration: configuration)
  }()

  private func key(_ picture: Picture, _ size: Picture.Size) -> NSString {
    "\(size.rawValue) \(picture.id ?? "") \(picture.original?.absoluteString ?? "")" as NSString
  }

  /// The picture, if it is in memory.
  func cached(_ picture: Picture, _ size: Picture.Size) -> UIImage? {
    cache.object(forKey: key(picture, size))
  }

  /// The picture from the server, or from where the feed has it if the server
  /// doesn't.
  func load(_ picture: Picture, _ size: Picture.Size, api: APIClient) async -> UIImage? {
    if let cached = cached(picture, size) { return cached }
    var image: UIImage?
    if let id = picture.id {
      var api = api
      api.session = session
      image = (try? await api.image(id, size: size)).flatMap(UIImage.init(data:))
    }
    if image == nil, !Task.isCancelled, let original = picture.original {
      image = (try? await session.data(from: original)).flatMap { UIImage(data: $0.0) }
    }
    // Decoded now, off the main thread, rather than when it is drawn.
    guard let image = await image?.byPreparingForDisplay() else { return nil }
    cache.setObject(image, forKey: key(picture, size))
    return image
  }

  /// Forgets everything, when leaving a server.
  func removeAll() {
    cache.removeAllObjects()
    session.configuration.urlCache?.removeAllCachedResponses()
  }
}

/// Shows a picture once it is loaded, and something else until then.
struct PictureView<Loaded: View, Placeholder: View>: View {
  @Environment(Store.self) private var store
  let picture: Picture?
  let size: Picture.Size
  let loaded: (Image) -> Loaded
  let placeholder: () -> Placeholder

  @State private var image: UIImage?

  init(
    picture: Picture?, size: Picture.Size,
    @ViewBuilder loaded: @escaping (Image) -> Loaded,
    @ViewBuilder placeholder: @escaping () -> Placeholder
  ) {
    self.picture = picture
    self.size = size
    self.loaded = loaded
    self.placeholder = placeholder
  }

  var body: some View {
    Group {
      if let image = image ?? picture.flatMap({ Pictures.shared.cached($0, size) }) {
        loaded(Image(uiImage: image))
      } else {
        placeholder()
      }
    }
    .task(id: picture) {
      image = nil
      guard let picture else { return }
      let found = await Pictures.shared.load(picture, size, api: store.api)
      if !Task.isCancelled { image = found }
    }
  }
}

extension Store {
  /// An item's artwork: the episode's, else its feed's.
  func picture(for item: Item) -> Picture? {
    item.media?.picture ?? feeds.first { $0.id == item.feedId }?.picture
  }
}
