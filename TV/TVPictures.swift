// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import SwiftUI
import UIKit

/// Artwork, from the server's resized copies when it has them, kept in memory
/// and in the system's URL cache, which tvOS may empty when it needs space.
@MainActor
final class TVPictures {
  static let shared = TVPictures()

  private let cache = NSCache<NSString, UIImage>()
  private let session: URLSession = {
    let configuration = URLSessionConfiguration.default
    configuration.requestCachePolicy = .returnCacheDataElseLoad
    return URLSession(configuration: configuration)
  }()

  private func key(_ picture: Picture, _ size: Picture.Size) -> NSString {
    "\(size.rawValue) \(picture.id ?? "") \(picture.original?.absoluteString ?? "")" as NSString
  }

  func cached(_ picture: Picture, _ size: Picture.Size) -> UIImage? {
    cache.object(forKey: key(picture, size))
  }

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
    guard let image = await image?.byPreparingForDisplay() else { return nil }
    cache.setObject(image, forKey: key(picture, size))
    return image
  }

  func removeAll() {
    cache.removeAllObjects()
    session.configuration.urlCache?.removeAllCachedResponses()
  }
}

/// Square artwork, or the title on the Birdland orange until it loads (or if
/// there is none).
struct ArtworkView: View {
  @Environment(TVStore.self) private var store
  let picture: Picture?
  let title: String

  @State private var image: UIImage?

  var body: some View {
    ZStack {
      if let image = image ?? picture.flatMap({ TVPictures.shared.cached($0, .full) }) {
        Image(uiImage: image).resizable().scaledToFill()
      } else {
        Color("TileOrange")
        Text(title)
          .font(.headline)
          .multilineTextAlignment(.center)
          .foregroundStyle(.white)
          .padding()
      }
    }
    .aspectRatio(1, contentMode: .fit)
    .clipped()
    .task(id: picture) {
      guard let picture else { return }
      let found = await TVPictures.shared.load(picture, .full, api: store.api)
      if !Task.isCancelled { image = found }
    }
  }
}
