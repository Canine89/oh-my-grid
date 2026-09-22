import AppKit
import ImageIO

/// Native Aseprite frames, decoded once before cursor tracking starts.
@MainActor
enum CatTransitionLibrary {
    struct Pose {
        let head: CGPoint
        let gaze: CGPoint

        /// Skin displacement at the feature rig's center, in logical pixels.
        var headShift: CGPoint {
            let vx = head.x / 4, vy = head.y / 4
            let strength = hypot(vx, vy)
            guard strength > 0 else { return .zero }
            let ux = vx / strength, uy = vy / strength
            let anchor = CGPoint(x: 31.5 - ux * 12, y: 32 - uy * 10)
            let rx = 31.5 - anchor.x, ry = 34 - anchor.y
            let a = (rx * ux + ry * uy) * (1 + 0.105 * strength)
            let b = (-rx * uy + ry * ux) * (1 - 0.025 * strength)
            return CGPoint(x: anchor.x + a * ux - b * uy - 31.5,
                           y: anchor.y + a * uy + b * ux - 34)
        }

        func eyeOffset(toward target: CGPoint) -> CGPoint {
            let shift = headShift
            let rig = CGPoint(x: floor(shift.x + gaze.x * 0.75 + 0.5),
                              y: floor(shift.y + gaze.y * 0.75 + 0.5))
            // Aim harder than the mouth, but keep clearance from cheeks below.
            let x = min(rig.x + 1, max(rig.x - 1, shift.x + target.x * 1.1))
            let y = min(rig.y + 0.5, max(rig.y - 2, shift.y + target.y * 1.1))
            return CGPoint(x: floor(x + 0.5) * 2, y: -floor(y + 0.5) * 2)
        }

        func distance(to other: Pose) -> Double {
            let hx = head.x - other.head.x, hy = head.y - other.head.y
            let gx = gaze.x - other.gaze.x, gy = gaze.y - other.gaze.y
            return Double(hx * hx + hy * hy + 1.5 * (gx * gx + gy * gy))
        }
    }

    struct Sample {
        let image: CGImage
        let pose: Pose
    }

    struct Clip {
        let images: [CGImage]
        /// Seconds for each frame; the final pose is held by the layer.
        let durations: [TimeInterval]
        let samples: [Sample]
    }

    private struct Manifest: Decodable {
        struct Entry: Decodable {
            struct Rect: Decodable { let x, y, w, h: Int }
            let filename: String
            let frame: Rect
            let duration: Double
        }
        let frames: [Entry]
    }

    private(set) static var clips: [String: Clip] = [:]
    private(set) static var eyes: CGImage?
    /// 깜빡임용 감은 눈. `eyes`의 두 눈동자 자리에 가로 눈꺼풀을 그린 같은 크기 이미지라
    /// 어느 방향을 보고 있든 눈 레이어만 바꿔 깜빡일 수 있다.
    private(set) static var closedEyes: CGImage?
    private static var routesTo: [String: [Clip]] = [:]
    private static var attempted = false

    /// These coordinates match scripts/draw-cat-transitions.lua (image y points down).
    private static let positions: [String: CGPoint] = [
        "neutral": .zero, "right": CGPoint(x: 4, y: 0), "left": CGPoint(x: -4, y: 0),
        "up": CGPoint(x: 0, y: -4), "down": CGPoint(x: 0, y: 4),
        "up-right": CGPoint(x: 3, y: -3), "up-left": CGPoint(x: -3, y: -3),
        "down-right": CGPoint(x: 3, y: 3), "down-left": CGPoint(x: -3, y: 3),
    ]
    private static let headAmounts: [CGFloat] = [0, 0.05, 0.16, 0.35, 0.60, 0.83, 1.05, 1.08, 1.025, 1]
    private static let gazeAmounts: [CGFloat] = [0, 0.4, 0.75, 1, 1, 1, 1, 1, 1, 1]

    static func settledImage(for destination: String) -> CGImage? {
        if destination == "neutral" { return clips["right_to_neutral"]?.images.last }
        return clips["neutral_to_" + destination]?.images.last
    }

    /// Search ~80 predecoded samples, with no drawing or image decoding on input.
    /// Preserve the current frame, then continue from the nearest head/eye pose.
    static func continuation(from current: Sample, to destination: String) -> [Sample]? {
        var best: (clip: Clip, index: Int, distance: Double)?
        for clip in routesTo[destination] ?? [] {
            for (index, sample) in clip.samples.enumerated() {
                let distance = current.pose.distance(to: sample.pose)
                if best == nil || distance < best!.distance {
                    best = (clip, index, distance)
                }
            }
        }
        guard let best else { return nil }
        let tail = Array(best.clip.samples.dropFirst(best.index + 1))
        return [current] + (tail.isEmpty ? [best.clip.samples.last!] : tail)
    }

    static func load() {
        guard !attempted else { return }
        attempted = true
        if let url = Bundle.main.url(forResource: "CatEyes", withExtension: "png"),
           let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            eyes = CGImageSourceCreateImageAtIndex(source, 0, nil)
            closedEyes = eyes.flatMap(makeClosedEyes)
        }
        guard let imageURL = Bundle.main.url(forResource: "CatTransitions", withExtension: "png"),
              let jsonURL = Bundle.main.url(forResource: "CatTransitions", withExtension: "json"),
              let data = try? Data(contentsOf: jsonURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let encoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let atlas = compactAtlas(encoded) else {
            glog("고양이 전환 atlas 로드 실패")
            return
        }
        let frames = atlas.image, scale = atlas.scale
        let groups = Dictionary(grouping: manifest.frames) {
            String($0.filename.split(separator: " ").first ?? "")
        }
        for (name, entries) in groups {
            let sorted = entries.sorted {
                $0.filename.localizedStandardCompare($1.filename) == .orderedAscending
            }
            let images = sorted.compactMap { entry -> CGImage? in
                let r = entry.frame
                guard r.w == 128, r.h == 128, entry.duration > 0 else { return nil }
                return frames.cropping(to: CGRect(x: r.x / scale, y: r.y / scale,
                                                  width: r.w / scale, height: r.h / scale))
            }
            let route = name.components(separatedBy: "_to_")
            guard images.count == 10, route.count == 2,
                  let from = positions[route[0]], let to = positions[route[1]] else { continue }
            func point(_ t: CGFloat) -> CGPoint {
                CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            }
            let samples = images.enumerated().map { index, image in
                Sample(image: image, pose: Pose(head: point(headAmounts[index]), gaze: point(gazeAmounts[index])))
            }
            clips[name] = Clip(images: images, durations: sorted.map { $0.duration / 1000 }, samples: samples)
        }
        for name in clips.keys.sorted() {
            let destination = name.components(separatedBy: "_to_")[1]
            routesTo[destination, default: []].append(clips[name]!)
        }
    }

    /// 지금 디코딩해 둔 atlas 와 원본 대비 축소 배율. 입력 콜백에서 디코딩이 일어나지 않게 한 번에 푼다.
    /// 아트는 2×2 픽셀 블록 단위(64 도트를 128px 로 내보냄)라 절반 해상도가 픽셀 단위로 같다 —
    /// 레이어가 nearest 로 확대하므로 화면 결과는 동일하고 상주 메모리는 47MB → 12MB 가 된다.
    static func compactAtlas(_ image: CGImage) -> (image: CGImage, scale: Int)? {
        let width = image.width, height = image.height
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let full = rgbaPixels(of: image, space: space) else { return nil }
        if let half = halfResolution(full, width: width, height: height) {
            return makeImage(half, width: width / 2, height: height / 2, space: space).map { ($0, 2) }
        }
        return makeImage(full, width: width, height: height, space: space).map { ($0, 1) }
    }

    /// 2×2 블록마다 한 픽셀을 그대로 취한 절반 해상도 RGBA. 블록이 균일하지 않으면(아트 규칙 위반)
    /// nil — 도트가 어긋나 보이느니 메모리를 더 쓰는 편이 낫다.
    static func halfResolution(_ full: [UInt8], width: Int, height: Int) -> [UInt8]? {
        guard width % 2 == 0, height % 2 == 0, full.count == width * height * 4 else { return nil }
        let halfWidth = width / 2, halfHeight = height / 2
        var pixels = [UInt8](repeating: 0, count: halfWidth * halfHeight * 4)
        for y in 0..<halfHeight {
            for x in 0..<halfWidth {
                let source = ((y * 2) * width + x * 2) * 4
                let right = source + 4, below = source + width * 4, diagonal = below + 4
                for c in 0..<4 {
                    let value = full[source + c]
                    guard full[right + c] == value, full[below + c] == value, full[diagonal + c] == value else {
                        glog("고양이 atlas 가 2×2 블록 규칙을 벗어남 → 원본 해상도 사용")
                        return nil
                    }
                    pixels[(y * halfWidth + x) * 4 + c] = value
                }
            }
        }
        return pixels
    }

    /// 눈동자마다(가로로 떨어진 불투명 덩어리) 세로 가운데에 2 도트 두께 눈꺼풀을 그린다:
    /// 윗줄은 눈 폭 + 양옆 1 도트, 아랫줄은 가운데 3 도트(졸린 표정 `cat-doze1`과 같은 결).
    static func makeClosedEyes(from eyes: CGImage) -> CGImage? {
        let width = eyes.width, height = eyes.height
        let space = eyes.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let pixels = rgbaPixels(of: eyes, space: space) else { return nil }
        var columns: [Int: (minY: Int, maxY: Int)] = [:]
        var ink: (UInt8, UInt8, UInt8, UInt8) = (8, 8, 8, 255)
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 0 {
                let i = (y * width + x) * 4
                ink = (pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3])
                let old = columns[x]
                columns[x] = (min(old?.minY ?? y, y), max(old?.maxY ?? y, y))
            }
        }
        var blobs: [(minX: Int, maxX: Int, minY: Int, maxY: Int)] = []
        for x in columns.keys.sorted() {
            let span = columns[x]!
            if var last = blobs.last, last.maxX == x - 1 {
                last.maxX = x
                last.minY = min(last.minY, span.minY)
                last.maxY = max(last.maxY, span.maxY)
                blobs[blobs.count - 1] = last
            } else {
                blobs.append((x, x, span.minY, span.maxY))
            }
        }
        guard !blobs.isEmpty else { return nil }
        let dot = 2   // 도트 1개 = 이미지 2px
        var closed = [UInt8](repeating: 0, count: width * height * 4)
        func fill(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int) {
            for y in max(0, y0)...min(height - 1, y1) {
                for x in max(0, x0)...min(width - 1, x1) {
                    let i = (y * width + x) * 4
                    closed[i] = ink.0; closed[i + 1] = ink.1; closed[i + 2] = ink.2; closed[i + 3] = ink.3
                }
            }
        }
        for blob in blobs {
            // 짝수 경계에 맞춰 도트 격자를 유지한다.
            let middle = ((blob.minY + blob.maxY + 1) / 2) / dot * dot
            fill(blob.minX - dot, blob.maxX + dot, middle, middle + dot - 1)
            fill(blob.minX + dot, blob.maxX - dot, middle + dot, middle + 2 * dot - 1)
        }
        return makeImage(closed, width: width, height: height, space: space)
    }

    /// RGBA8(위→아래 행 순서)로 읽는다. 투명/불투명만 있는 도트 아트라 프리멀티플라이 손실이 없다.
    /// 원본 색 공간 그대로 그려 색 변환이 일어나지 않게 한다.
    static func rgbaPixels(of image: CGImage, space: CGColorSpace) -> [UInt8]? {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    static func makeImage(_ pixels: [UInt8], width: Int, height: Int, space: CGColorSpace) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
