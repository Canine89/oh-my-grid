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
        }
        guard let imageURL = Bundle.main.url(forResource: "CatTransitions", withExtension: "png"),
              let jsonURL = Bundle.main.url(forResource: "CatTransitions", withExtension: "json"),
              let data = try? Data(contentsOf: jsonURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let atlas = CGImageSourceCreateImageAtIndex(source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
            glog("고양이 전환 atlas 로드 실패")
            return
        }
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
                return atlas.cropping(to: CGRect(x: r.x, y: r.y, width: r.w, height: r.h))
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
}
