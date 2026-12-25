//
//  SiteIconView.swift
//  Vela
//
//  Favicon artwork uses a neutral board. Missing artwork keeps its identity
//  with one stable hue, without changing how the underlying image is fetched.
//

import ImageIO
import SwiftUI
import UIKit

// MARK: - Icons

/// A favicon or a letter placeholder.
///
/// A favicon is not readable from outside the page, so when the site's own icon
/// cannot be fetched this shows the host's first letter on a deterministic
/// colour. The colour is derived from the host, so the same site always gets the
/// same swatch.
struct SiteIconView: View {
    var host: String
    var size: CGFloat = 28
    var faviconUrl: String?
    /// Whether the icon may be fetched from a third-party favicon service.
    /// A private tab passes false: its host must not be sent to Google just to
    /// draw a tile.
    var allowsThirdPartyLookup: Bool = true
    /// The tile's corner radius, when the caller owns the shape the tile sits
    /// in — the home's favourites pass their chosen shape through here. `nil`
    /// keeps the component's own proportion of the size.
    var cornerRadius: CGFloat? = nil
    /// Whether the site's own markup may be read to find a larger icon than
    /// the fixed paths offer. The home's tiles turn this on — they are drawn
    /// at up to 64 points, where a guessed 32-pixel `.ico` is visibly soft —
    /// and a list of history rows leaves it off, where one page fetch per
    /// host would be paid by every row for a 15-point picture.
    var allowsPageDiscovery: Bool = false
    /// When set, the resolved icon is persisted on disk and reused across
    /// launches without re-fetching from the network.
    var persistentCacheKey: String? = nil
    /// Bumped when the user manually refreshes a persisted icon.
    var refreshToken: Int = 0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    /// The decoded icon, once one of the candidate sources has answered.
    @State private var image: UIImage?

    /// Whether the icon brings a canvas of its own — a filled square, circle
    /// or rounded tile that the site drew — rather than a mark on
    /// transparency. Only a canvas has corners to round, so only a canvas is
    /// masked to the tile's shape.
    @State private var hasOpaqueCanvas = false

    init(
        host: String,
        size: CGFloat = 28,
        faviconUrl: String? = nil,
        allowsThirdPartyLookup: Bool = true,
        cornerRadius: CGFloat? = nil,
        allowsPageDiscovery: Bool = false,
        persistentCacheKey: String? = nil,
        refreshToken: Int = 0
    ) {
        self.host = host
        self.size = size
        self.faviconUrl = faviconUrl
        self.allowsThirdPartyLookup = allowsThirdPartyLookup
        self.cornerRadius = cornerRadius
        self.allowsPageDiscovery = allowsPageDiscovery
        self.persistentCacheKey = persistentCacheKey
        self.refreshToken = refreshToken
        if let persistentCacheKey,
           let cached = HomeFavoriteIconStore.shared.memoryCachedIcon(forKey: persistentCacheKey) {
            _image = State(initialValue: cached.image)
            _hasOpaqueCanvas = State(initialValue: cached.hasOpaqueCanvas)
        } else {
            _image = State(initialValue: nil)
            _hasOpaqueCanvas = State(initialValue: false)
        }
    }

    /// Decoded icons for this process, keyed by URL. `URLSession`'s own cache
    /// answers the bytes; this one answers the decode, so a tile that scrolls
    /// back into view shows instantly.
    private static let iconCache = NSCache<NSString, UIImage>()

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: resolvedCornerRadius, style: .continuous)
                .fill(iconBackground)

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    // An icon that brings its own canvas takes the tile's
                    // shape at the same proportion, the way iOS masks an app
                    // icon: a full-bleed white square lands as a rounded
                    // square inside a rounded tile instead of as a sharp
                    // square cutting across it. A mark on transparency has
                    // no corners to round and keeps its own silhouette.
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: hasOpaqueCanvas ? artworkCornerRadius : 0,
                            style: .continuous
                        )
                    )
                    .padding(size * Self.iconInset)
            } else {
                Text(initial)
                    .font(.system(size: size * BrowserSiteIconStyle.initialRatio, weight: .semibold, design: .rounded))
                    .foregroundStyle(BrowserSiteIconStyle.initialColor(hue: hue, dark: colorScheme == .dark))
                    .minimumScaleFactor(0.6)
            }
        }
        // The chosen shape is the tile's shape, picture included. An icon
        // that carries its own opaque background covers the fill entirely,
        // so shaping only the fill let 圆角/圆形/方角 change something no
        // one could see; clipping the stack makes the shape the icon's own
        // silhouette too.
        .clipShape(RoundedRectangle(cornerRadius: resolvedCornerRadius, style: .continuous))
        .overlay {
            // A hairline that keeps the tile reading as a tile over any
            // backdrop, the way Via's tiles hold their edge on a picture.
            RoundedRectangle(cornerRadius: resolvedCornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(BrowserSiteIconStyle.edgeOpacity),
                              lineWidth: BrowserControlSize.hairline)
                .allowsHitTesting(false)
        }
        .frame(width: size, height: size)
        .task(id: "\(host)|\(faviconUrl ?? "")|\(allowsThirdPartyLookup)|\(persistentCacheKey ?? "")|\(refreshToken)") {
            await loadIcon()
        }
    }

    private var resolvedCornerRadius: CGFloat {
        cornerRadius ?? size * BrowserSiteIconStyle.cornerRatio
    }

    /// How far the icon sits inside its tile, as a fraction of the tile.
    private static let iconInset = BrowserSiteIconStyle.artworkInset

    /// The radius the icon's own canvas is masked with. The canvas is inset
    /// inside the tile, so carrying the tile's radius inward by the same
    /// proportion lines the two shapes up instead of leaving the canvas's
    /// corners cutting across the tile's.
    private var artworkCornerRadius: CGFloat {
        resolvedCornerRadius * (1 - 2 * Self.iconInset)
    }

    /// The tile every icon rides: one quiet neutral, so a grid of them reads
    /// as a shelf of equals — the uniformity the reference home has — instead
    /// of every favicon arriving on whatever backdrop its own alpha implies.
    private var iconBackground: LinearGradient {
        let dark = colorScheme == .dark
        if image != nil {
            let board = dark ? BrowserSiteIconStyle.darkBoard : BrowserSiteIconStyle.lightBoard
            return LinearGradient(colors: [board, board], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(colors: [
            BrowserSiteIconStyle.placeholderColor(hue: hue, dark: dark, emphasized: false),
            BrowserSiteIconStyle.placeholderColor(hue: hue, dark: dark, emphasized: true)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// The source pixels the picture needs to fill the tile without being
    /// upscaled. The picture is drawn inside the tile's inset, so its
    /// on-screen edge is `size * (1 - 2 * inset)` points — 29 points on a
    /// 40-point tile, 46 on the 64-point tile the home offers.
    private static func neededEdge(for size: CGFloat, displayScale: CGFloat) -> CGFloat {
        max(48, (size * (1 - 2 * iconInset) * displayScale).rounded(.up))
    }

    /// How many source pixels a tile of this size wants.
    ///
    /// At 3x a 40-point tile needs 86 device pixels and a 64-point one 138,
    /// and a source smaller than that is upscaled and soft. The fixed
    /// 96-pixel bar this used to be sat below the largest tiles; the bar
    /// follows the tile now, with a quarter more than it needs so the same
    /// picture stays sharp when the tile grows.
    private static func sharpEdge(for size: CGFloat, displayScale: CGFloat) -> CGFloat {
        let needed = neededEdge(for: size, displayScale: displayScale)
        return max(96, (needed * 1.25).rounded(.up))
    }

    /// A picture big enough to paint while the search carries on. Below it the
    /// tile keeps its placeholder rather than flashing a 16-pixel mark that a
    /// sharper source would replace a moment later.
    private static let improvableEdge: CGFloat = 64

    /// Walks the candidate sources and keeps the largest picture they offer.
    ///
    /// `/apple-touch-icon.png` comes first because it is the icon the site
    /// built for a home screen — usually 152–180 pixels, which stays sharp at
    /// 40 points, where a 16-or-32-pixel `.ico` is mush. The favicon service
    /// answers for the sites that publish no touch icon at all. An explicit
    /// URL from the page outranks everything.
    ///
    /// The first picture that clears a usable bar is painted at once, so a
    /// tile is never left a letter placeholder while a better source is still
    /// loading, and a sharper one replaces it when it arrives. The fallback is
    /// the largest picture seen, not the first: the candidate list's order is
    /// the strength of its *guess*, and a site can answer a weak guess with a
    /// better picture than its next guess returns.
    private func loadIcon() async {
        if let persistentCacheKey,
           let cached = await HomeFavoriteIconStore.shared.loadCachedIconAsync(forKey: persistentCacheKey) {
            present(cached.image, opaque: cached.hasOpaqueCanvas)
            return
        }

        image = nil
        hasOpaqueCanvas = false
        let target = Self.sharpEdge(for: size, displayScale: displayScale)
        var best: UIImage?
        var bestEdge: CGFloat = 0

        /// Takes a decoded candidate and answers whether it is sharp enough
        /// to stop the search.
        func accept(_ candidate: UIImage) -> Bool {
            let edge = max(candidate.size.width, candidate.size.height)
            if edge > bestEdge {
                best = candidate
                bestEdge = edge
                if image == nil, edge >= Self.improvableEdge {
                    present(candidate)
                }
            }
            return edge >= target
        }

        // A home tile asks the site what it publishes before it guesses. The
        // declared renditions are the site's own artwork; the fixed paths and
        // the favicon service can answer with a small picture — the service
        // in particular returns a 16-pixel favicon upscaled to 256, which
        // measures as sharp and looks like mush. One request per host per
        // process, answered from its own cache afterwards.
        let declared: [URL]
        if allowsPageDiscovery, allowsThirdPartyLookup {
            declared = await SiteIconDiscovery.shared.iconUrls(forHost: host)
        } else {
            declared = []
        }

        let candidates = Self.candidates(
            host: host,
            faviconUrl: faviconUrl,
            allowsThirdParty: allowsThirdPartyLookup,
            declaredIcons: declared
        )
        for url in candidates.compactMap({ $0 }) {
            guard !Task.isCancelled else { return }
            guard let candidate = await Self.consume(url) else { continue }
            guard !Task.isCancelled else { return }
            if accept(candidate) {
                let opaque = Self.isOpaqueCanvas(candidate)
                present(candidate, opaque: opaque)
                if let persistentCacheKey {
                    HomeFavoriteIconStore.shared.save(candidate, hasOpaqueCanvas: opaque, forKey: persistentCacheKey)
                }
                return
            }
        }

        if let best {
            let opaque = Self.isOpaqueCanvas(best)
            present(best, opaque: opaque)
            if let persistentCacheKey {
                HomeFavoriteIconStore.shared.save(best, hasOpaqueCanvas: opaque, forKey: persistentCacheKey)
            }
        }
    }

    /// One candidate, from the decode cache when this process already has it.
    /// The cache answers the decode rather than the bytes, so a tile that
    /// scrolls back into view shows without another decode.
    private static func consume(_ url: URL) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        guard let prepared = await SiteIconLoader.shared.image(
            for: url,
            prepare: preparedArtwork
        ) else { return nil }
        iconCache.setObject(prepared, forKey: key)
        return prepared
    }

    /// Clears the in-memory decoded cache for URLs belonging to a host, used
    /// when the user manually refreshes a favorite's icon.
    static func clearMemoryCache() {
        iconCache.removeAllObjects()
    }

    /// Puts an icon on the tile together with the property the tile draws it
    /// by, so the two can never disagree about the same picture.
    private func present(_ image: UIImage, opaque: Bool? = nil) {
        self.image = image
        hasOpaqueCanvas = opaque ?? Self.isOpaqueCanvas(image)
    }

    /// Whether a decoded icon is a filled canvas rather than a mark.
    ///
    /// A canvas is an icon whose pixels are opaque nearly everywhere; a mark
    /// leaves the space between its strokes transparent. The check samples a
    /// 24-point thumbnail, so it costs the same whatever the source's
    /// resolution, and an icon with no alpha channel at all answers without
    /// painting anything.
    nonisolated static func isOpaqueCanvas(_ image: UIImage) -> Bool {
        guard let cgImage = image.cgImage else { return false }
        switch cgImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return true
        default:
            break
        }

        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let painted = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard painted else { return false }

        var opaque = 0
        for index in 0..<(side * side) where pixels[index * 4 + 3] > 240 {
            opaque += 1
        }
        return opaque * 10 >= side * side * 9
    }

    /// Everything the loader runs once per icon: the transparent margins
    /// trimmed, then a padded canvas removed from around the block it
    /// surrounds.
    nonisolated fileprivate static func preparedArtwork(_ image: UIImage) -> UIImage {
        canvasRemoved(trimmedToOpaqueBounds(image))
    }

    /// The icon cropped to the pixels that actually paint.
    ///
    /// A site's icon file is not always its artwork: favicons routinely carry
    /// transparent margins, and a glyph drawn across four fifths of its
    /// canvas lands in the tile visibly smaller than the neighbour that fills
    /// its own — the unevenness the uniform backdrop alone could not fix.
    /// Cropping to the opaque bounds makes every icon answer the tile at the
    /// same size. A fully opaque icon — the usual apple-touch-icon — has
    /// nothing to crop and is handed back untouched.
    nonisolated fileprivate static func trimmedToOpaqueBounds(_ image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage else { return image }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 1, height > 1,
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return image }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return image }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)

        let alphaThreshold: UInt8 = 6
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for y in 0..<height {
            let row = y * width * 4
            for x in 0..<width where pixels[row + x * 4 + 3] > alphaThreshold {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }

        // Nothing opaque, or nothing to trim: the original stands.
        guard maxX >= minX, maxY >= minY,
              minX > 0 || minY > 0 || maxX < width - 1 || maxY < height - 1 else {
            return image
        }

        let bounds = CGRect(
            x: minX,
            y: minY,
            width: maxX - minX + 1,
            height: maxY - minY + 1
        )
        guard let cropped = cgImage.cropping(to: bounds) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: .up)
    }

    /// Removes a canvas from around a mark that brings its own block.
    ///
    /// Two shapes carry a canvas, and both leave the mark smaller than its
    /// neighbours or fringed with the canvas colour:
    ///
    /// * A mark floating on a flat canvas — a logo exported with padding. The
    ///   canvas is the ring around the image, and the mark is what remains
    ///   once that ring is erased.
    /// * A block that reaches every edge — an exported app icon whose rounded
    ///   corners alone show the canvas behind it. The corner colour is the
    ///   canvas, and the mark is what remains once the corner regions are
    ///   erased.
    ///
    /// A glyph drawn on a canvas keeps its canvas: the white behind ChatGPT's
    /// knot is the mark, not padding. Erasing is therefore gated on what the
    /// canvas surrounds — a solid block or disc for the padded shape, a
    /// different colour at the centre for the corner shape — and only pixels
    /// connected to the edge are ever touched, so a white glyph inside the
    /// block is never reached.
    nonisolated static func canvasRemoved(_ image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage else { return image }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 8, height > 8,
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return image }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return image }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)

        // Only a canvas is opaque everywhere. A mark's gaps are transparent,
        // and `trimmedToOpaqueBounds` has already taken its margins.
        for index in 0..<(width * height) where pixels[index * 4 + 3] < 250 {
            return image
        }

        func matches(
            _ red: Int, _ green: Int, _ blue: Int,
            _ targetRed: Int, _ targetGreen: Int, _ targetBlue: Int,
            tolerance: Int
        ) -> Bool {
            abs(red - targetRed) <= tolerance
                && abs(green - targetGreen) <= tolerance
                && abs(blue - targetBlue) <= tolerance
        }

        // The ring around the image: its average colour is the canvas of the
        // padded shape, and how uniform it is decides whether there is a ring
        // to read at all.
        var ringCount = 0
        var ringRed = 0
        var ringGreen = 0
        var ringBlue = 0
        var ringMatches = 0
        for x in 0..<width {
            for y in [0, height - 1] {
                let index = (y * width + x) * 4
                ringRed += Int(pixels[index])
                ringGreen += Int(pixels[index + 1])
                ringBlue += Int(pixels[index + 2])
                ringCount += 1
            }
        }
        for y in 1..<(height - 1) {
            for x in [0, width - 1] {
                let index = (y * width + x) * 4
                ringRed += Int(pixels[index])
                ringGreen += Int(pixels[index + 1])
                ringBlue += Int(pixels[index + 2])
                ringCount += 1
            }
        }
        guard ringCount > 0 else { return image }
        let ringAverageRed = ringRed / ringCount
        let ringAverageGreen = ringGreen / ringCount
        let ringAverageBlue = ringBlue / ringCount
        for x in 0..<width {
            for y in [0, height - 1] {
                let index = (y * width + x) * 4
                if matches(
                    Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]),
                    ringAverageRed, ringAverageGreen, ringAverageBlue,
                    tolerance: 18
                ) {
                    ringMatches += 1
                }
            }
        }
        for y in 1..<(height - 1) {
            for x in [0, width - 1] {
                let index = (y * width + x) * 4
                if matches(
                    Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]),
                    ringAverageRed, ringAverageGreen, ringAverageBlue,
                    tolerance: 18
                ) {
                    ringMatches += 1
                }
            }
        }
        let ringIsUniform = ringMatches * 100 >= ringCount * 95

        // The four corners and the centre, for the second shape.
        let sampleSide = max(1, min(width, height) / 40)
        func sample(_ originX: Int, _ originY: Int) -> (red: Int, green: Int, blue: Int) {
            var red = 0
            var green = 0
            var blue = 0
            var count = 0
            for y in max(0, originY)..<min(height, originY + sampleSide) {
                for x in max(0, originX)..<min(width, originX + sampleSide) {
                    let index = (y * width + x) * 4
                    red += Int(pixels[index])
                    green += Int(pixels[index + 1])
                    blue += Int(pixels[index + 2])
                    count += 1
                }
            }
            guard count > 0 else { return (0, 0, 0) }
            return (red / count, green / count, blue / count)
        }
        let topLeft = sample(0, 0)
        let topRight = sample(width - sampleSide, 0)
        let bottomLeft = sample(0, height - sampleSide)
        let bottomRight = sample(width - sampleSide, height - sampleSide)
        let centre = sample(width / 2 - sampleSide / 2, height / 2 - sampleSide / 2)
        let cornersAgree = matches(
            topRight.red, topRight.green, topRight.blue,
            topLeft.red, topLeft.green, topLeft.blue,
            tolerance: 18
        ) && matches(
            bottomLeft.red, bottomLeft.green, bottomLeft.blue,
            topLeft.red, topLeft.green, topLeft.blue,
            tolerance: 18
        ) && matches(
            bottomRight.red, bottomRight.green, bottomRight.blue,
            topLeft.red, topLeft.green, topLeft.blue,
            tolerance: 18
        )
        let centreDiffers = !matches(
            centre.red, centre.green, centre.blue,
            topLeft.red, topLeft.green, topLeft.blue,
            tolerance: 60
        )

        // Which shape this is, and the colour the canvas is.
        let canvasRed: Int
        let canvasGreen: Int
        let canvasBlue: Int
        let erasesPadding: Bool
        if ringIsUniform {
            canvasRed = ringAverageRed
            canvasGreen = ringAverageGreen
            canvasBlue = ringAverageBlue
            erasesPadding = true
        } else if cornersAgree && centreDiffers {
            canvasRed = topLeft.red
            canvasGreen = topLeft.green
            canvasBlue = topLeft.blue
            erasesPadding = false
        } else {
            return image
        }

        func isCanvas(_ index: Int, tolerance: Int) -> Bool {
            matches(
                Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]),
                canvasRed, canvasGreen, canvasBlue,
                tolerance: tolerance
            )
        }

        var seeds: [Int] = []
        if erasesPadding {
            // The mark's bounds are everything that is not the canvas colour;
            // the wider tolerance leaves the antialiased seam out of them.
            var minX = width
            var minY = height
            var maxX = -1
            var maxY = -1
            for y in 0..<height {
                for x in 0..<width {
                    guard !isCanvas((y * width + x) * 4, tolerance: 32) else { continue }
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
            guard maxX >= minX, maxY >= minY else { return image }

            let contentWidth = maxX - minX + 1
            let contentHeight = maxY - minY + 1
            // Only when the canvas is actually padding: a mark that already
            // reaches both edges has nothing to remove.
            guard contentWidth < width * 96 / 100 || contentHeight < height * 96 / 100 else {
                return image
            }

            // The share of the block that is clearly not canvas. Counted at a
            // wide separation so a pale block on a pale canvas is not mistaken
            // for one: erasing around a block that is itself nearly the canvas
            // colour would erase the mark.
            var painted = 0
            for y in minY...maxY {
                for x in minX...maxX where !isCanvas((y * width + x) * 4, tolerance: 120) {
                    painted += 1
                }
            }
            guard painted * 100 >= contentWidth * contentHeight * 70 else { return image }

            for x in [0, width - 1] {
                seeds.append(x)
                seeds.append((height - 1) * width + x)
            }
            for y in 1..<(height - 1) {
                seeds.append(y * width)
                seeds.append(y * width + width - 1)
            }
        } else {
            // The block reaches the edges; only its corners show the canvas.
            for y in 0..<3 {
                for x in 0..<3 {
                    seeds.append(y * width + x)
                    seeds.append(y * width + width - 1 - x)
                    seeds.append((height - 1 - y) * width + x)
                    seeds.append((height - 1 - y) * width + width - 1 - x)
                }
            }
        }

        // Erase the canvas, but only the part that touches the edge or a
        // corner: the same colour further in — a white glyph, a ring within
        // the block — is the mark and stays. The tolerance is wide enough to
        // take the antialiased seam with it, which is what leaves a pale
        // fringe along a block's rounded edge otherwise.
        var visited = [Bool](repeating: false, count: width * height)
        var pending = seeds
        var erased = 0
        while let index = pending.popLast() {
            if visited[index] { continue }
            visited[index] = true
            guard isCanvas(index * 4, tolerance: 90) else { continue }
            pixels[index * 4] = 0
            pixels[index * 4 + 1] = 0
            pixels[index * 4 + 2] = 0
            pixels[index * 4 + 3] = 0
            erased += 1
            let x = index % width
            let y = index / width
            if x > 0 { pending.append(index - 1) }
            if x < width - 1 { pending.append(index + 1) }
            if y > 0 { pending.append(index - width) }
            if y < height - 1 { pending.append(index + width) }
        }

        // A corner shape can only lose its corners; an erase that reached far
        // past them means the four corners agreed by accident — a photograph
        // with a flat sky, say — and the picture is left as it was.
        if !erasesPadding, erased * 100 > width * height * 35 {
            return image
        }

        guard let erasedImage = context.makeImage() else { return image }
        return trimmedToOpaqueBounds(
            UIImage(cgImage: erasedImage, scale: image.scale, orientation: .up)
        )
    }

    /// The URLs to try, strongest first.
    ///
    /// The site's home-screen icon comes first, then the favicon service:
    /// a site's own `favicon.ico` is routinely 16 pixels (YouTube's is
    /// exactly that), and a 16-pixel mark blown up into a 40-point tile is
    /// the blur the grid showed. The service answers with the largest
    /// rendition it holds — 128-256 pixels for the sites that matter — and
    /// the site's own `.ico` is kept as the last resort for a network where
    /// the service cannot be reached.
    ///
    /// The candidate sources, in order. The third-party favicon service is
    /// included only when the caller allows it; an explicit page icon is kept
    /// only when it is local to the page's host or third-party lookups are
    /// allowed. These are guesses at fixed paths: when none of them is sharp
    /// enough, `SiteIconDiscovery` reads the renditions the site declares.
    static func candidates(
        host: String,
        faviconUrl: String?,
        allowsThirdParty: Bool,
        declaredIcons: [URL] = []
    ) -> [URL?] {
        var urls: [URL?] = []
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedHost = trimmed.lowercased()

        if let faviconUrl, !faviconUrl.isEmpty,
           let url = URL(string: faviconUrl) {
            let iconHost = url.host?.lowercased()
            if allowsThirdParty || iconHost == nil || iconHost == normalizedHost {
                urls.append(url)
            }
        }

        // What the page itself declares, largest first — already the site's
        // own artwork at the size it chose to publish.
        urls.append(contentsOf: declaredIcons.map { Optional($0) })

        if !trimmed.isEmpty, trimmed.contains(".") {
            urls.append(URL(string: "https://\(trimmed)/apple-touch-icon.png"))
            urls.append(URL(string: "https://\(trimmed)/apple-touch-icon-precomposed.png"))
            // The sized names Apple's convention puts in front of the generic
            // file; WordPress and most site builders ship these by default.
            urls.append(URL(string: "https://\(trimmed)/apple-touch-icon-180x180.png"))
            urls.append(URL(string: "https://\(trimmed)/apple-touch-icon-152x152.png"))
            if allowsThirdParty {
                urls.append(URL(string: "https://www.google.com/s2/favicons?sz=256&domain=\(trimmed)"))
            }
            urls.append(URL(string: "https://\(trimmed)/favicon.ico"))
        }
        return urls
    }

    private var initial: String {
        let trimmed = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return String(trimmed.first.map(String.init) ?? "?").uppercased()
    }

    /// A stable hue from the host. FNV-1a rather than `hashValue`, which is
    /// seeded per process and would make a site change colour between launches.
    ///
    /// The letter and its backdrop share the host's hue.
    private var hue: Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in host.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return Double(hash % 360) / 360.0
    }
}

// MARK: - Shared loader

/// Coalesces favicon requests and remembers the URLs that failed.
///
/// A grid of tiles can ask for the same host's icon several times at once, and
/// a site with no icon at any candidate URL used to be retried by every tile
/// on every appearance. The actor keeps one in-flight request per URL and a
/// bounded negative cache; the decoded-image cache remains in `SiteIconView`.
actor SiteIconLoader {
    static let shared = SiteIconLoader()

    typealias Fetch = (URL) async -> UIImage?

    private struct Failure {
        let at: Date
    }

    private let fetch: Fetch
    private var failures: [String: Failure] = [:]
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let maximumConcurrent = 6
    private var activeFetches = 0
    private var waitingFetches: [CheckedContinuation<Void, Never>] = []
    private let failureLifetime: TimeInterval = 15 * 60
    private let maximumFailures = 256

    init(fetch: @escaping Fetch = SiteIconLoader.defaultFetch) {
        self.fetch = fetch
    }

    private static func defaultFetch(_ url: URL) async -> UIImage? {
        var request = URLRequest(url: url)
        // An icon is small; a request that hangs is a tile that stays a
        // placeholder. A host that times out is in the loader's failure cache,
        // so the next tile does not wait on it again.
        request.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return decode(data)
    }

    /// Decodes the largest rendition a file carries.
    ///
    /// An icon file can hold several sizes at once — a `.ico` routinely
    /// carries 16, 32, 48 and 64-pixel renditions — so a decoder that answers
    /// with one of them at random is what turns a sharp file into a soft tile.
    /// The largest frame costs the same to decode and is the only one that
    /// holds up in a 40-point tile at 3x.
    nonisolated static func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        var bestIndex = 0
        if CGImageSourceGetCount(source) > 1 {
            var bestEdge = 0
            for index in 0..<CGImageSourceGetCount(source) {
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
                let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
                let edge = max(width, height)
                if edge > bestEdge {
                    bestEdge = edge
                    bestIndex = index
                }
            }
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, bestIndex, nil) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: image)
    }

    func image(
        for url: URL,
        prepare: @escaping (UIImage) -> UIImage
    ) async -> UIImage? {
        let key = url.absoluteString
        if let failure = failures[key],
           Date().timeIntervalSince(failure.at) < failureLifetime {
            return nil
        }
        if let task = inFlight[key] {
            return await task.value
        }

        let task = Task<UIImage?, Never> { [weak self] in
            await self?.acquireFetchSlot()
            let decoded = await fetch(url)
            await self?.releaseFetchSlot()
            guard let decoded else { return nil }
            return prepare(decoded)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil

        if let result {
            failures.removeValue(forKey: key)
            return result
        }
        failures[key] = Failure(at: Date())
        pruneFailures()
        return nil
    }

    /// Clears negative-cache entries matching a host so a manual refresh can
    /// immediately retry fetching the site's icon.
    func clearFailures(forHost host: String) {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        failures = failures.filter { key, _ in
            !key.lowercased().contains(normalized)
        }
    }

    private func acquireFetchSlot() async {
        if activeFetches < maximumConcurrent {
            activeFetches += 1
            return
        }
        await withCheckedContinuation { continuation in
            waitingFetches.append(continuation)
        }
    }

    private func releaseFetchSlot() {
        if waitingFetches.isEmpty {
            activeFetches = max(0, activeFetches - 1)
        } else {
            // Hand the slot directly to the next waiter; activeFetches stays
            // the same.
            waitingFetches.removeFirst().resume()
        }
    }

    private func pruneFailures() {
        guard failures.count > maximumFailures else { return }
        let cutoff = Date().addingTimeInterval(-failureLifetime)
        failures = failures.filter { $0.value.at >= cutoff }
        guard failures.count > maximumFailures else { return }
        let keep = failures
            .sorted { $0.value.at > $1.value.at }
            .prefix(maximumFailures)
        failures = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }
}
