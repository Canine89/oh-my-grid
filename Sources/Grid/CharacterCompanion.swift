import AppKit
import QuartzCore

/// 그리드 중앙의 클레이 캐릭터. 커서를 바라본다.
///
/// 움직임은 점 눈 캐릭터를 실제 애니메이션에서 다루는 방식을 따른다
/// (`assets/character-preview.html` 과 같은 모델, 수치도 같다). 에셋 제작·코드 방식은
/// `.agents/skills/clay-gaze-character/SKILL.md`. 캐릭터는 여럿이고 설정(`Settings.companionCharacter`)으로 고른다.
/// - 눈은 계속 미끄러지지 않고 휙 옮겨간 뒤 멈춘다. 눈이 먼저, 머리가 뒤따른다.
/// - 머리는 중간 프레임 없이 9방향 포즈를 바꿔 끼우고, 바꾸는 순간 깜빡여 교체를 가린다.
/// - 포즈마다 눈 위치·크기·기울기는 그 그림에 그려진 눈을 쓴다(먼 쪽 눈은 좁고, 대각선에선 눈선이 기운다).
/// - 눈은 얼굴 마스크 안에만 그려진다(숙이면 앞머리 뒤로 가려진다).
///
/// 좌표: 모델은 캔버스 비율·y 아래 방향. 레이어에 적용할 때만 AppKit(y 위)로 바꾼다.
@MainActor
final class CharacterCompanion {

    // MARK: 배치(캔버스 비율)

    /// 캔버스 한 변(pt). 머리·몸통 배치는 캐릭터마다 `Layout`(캔버스 비율)으로 정한다.
    static let canvasSize: CGFloat = 112
    nonisolated static let defaultCharacter = "hoodie"

    // MARK: 움직임 튜닝

    /// 가상 화면 깊이: 가까운 커서는 작게, 먼 커서는 부드럽게 포화. 눈이 머리보다 먼저 끝까지 간다.
    private static let eyeDepth: CGFloat = 0.12, headDepth: CGFloat = 0.34
    /// 커서가 얼굴에서 이만큼 안이면 머리는 정면.
    private static let headDeadZone: CGFloat = 0.09
    /// 눈이 휙 옮겨가는 속도(반감기 12ms ≈ 2~3프레임).
    private static let eyeHalfLife: Double = 0.012
    /// 멈춘 위치에서 가동 범위의 35% 이상 벗어나면 옮긴다. 12% 이상 벗어난 채 0.45초 지나면 작게 맞춘다.
    private static let dartThreshold: CGFloat = 0.35, dartSmall: CGFloat = 0.12
    private static let dartRefresh: Double = 0.45, dartMinGap: Double = 0.11
    /// 눈이 먼저 가고 이만큼 뒤에 머리를 교체(깜빡임이 거의 감긴 때).
    private static let headLag: Double = 0.08
    /// 머리를 연달아 바꾸지 않는 최소 간격.
    private static let headMinHold: Double = 0.2
    /// 교체 뒤 머리 위치가 튕겼다 자리 잡는 스프링.
    private static let headFrequency: Double = 3.2, headDamping: Double = 0.85
    /// 머리 목표가 끝 포즈의 이 비율을 넘으면 돌린다(±여유).
    private static let headTurnAt: CGFloat = 0.42, headTurnHysteresis: CGFloat = 0.06
    /// 새 방향 포즈가 이만큼 더 맞아야 바꾼다(경계 떨림 방지).
    private static let headAngleHysteresis: CGFloat = 9 * .pi / 180
    /// 얼굴 위에서 눈이 움직일 수 있는 범위(머리 캔버스 비율).
    private static let eyeRangeX: CGFloat = 0.018, eyeRangeUp: CGFloat = 0.012, eyeRangeDown: CGFloat = 0.014
    /// 머리 전체가 시선 쪽으로 밀리는 비율(시차).
    private static let headShift: CGFloat = 0.08
    /// 깜빡임: 감기·감은 채·뜨기(초), 자연 간격, 시선이 크게 튈 때(가동 범위 배수), 최소 간격.
    private static let blinkClose = 0.04, blinkHold = 0.06, blinkOpen = 0.08
    private static let blinkInterval: ClosedRange<Double> = 1.2...6.5
    private static let blinkGazeJump: CGFloat = 1.3, blinkMinGap = 0.7
    /// 커서가 멈추면 아주 작게 시선을 옮긴다.
    private static let idleAfter = 1.2, idleGap: ClosedRange<Double> = 0.35...1.8
    private static let idleAmplitude: CGFloat = 0.0015
    /// 오버레이를 가리지 않도록 살짝 투명하게.
    private static let restingOpacity: Float = 0.92

    // MARK: 리소스

    /// 얼굴(머리)만 띄운다 — 상반신까지 그리면 오버레이 위에서 어색하다.
    struct Layout {
        var headSize: CGFloat = 0.66, headTop: CGFloat = 0.17
        /// 커서 방향을 재는 기준점(눈 높이 근처).
        var eyeLevel: CGPoint { CGPoint(x: 0.5, y: headTop + headSize * 0.62) }
    }

    /// 머리가 돌 수 있는 끝(가장 바깥 포즈 node).
    struct Extent { var x: CGFloat = 1, up: CGFloat = 1, down: CGFloat = 1 }

    /// 한 캐릭터의 포즈·이미지. 앱 시작 시 한 번 디코딩해 타입에 캐시한다.
    struct Rig {
        let id: String
        let names: [String: String]      // 언어 코드 → 표시 이름
        let layout: Layout
        let poses: [String: Pose]
        let images: [String: CGImage]
        let extent: Extent
        let sideAngles: [(name: String, angle: CGFloat)]

        func name(for language: AppLanguage) -> String { names[language.rawValue] ?? names["en"] ?? id }
        func image(_ part: String) -> CGImage? { images[part] }
    }

    struct Eye {
        var position: CGPoint   // 머리 캔버스 비율, y 아래
        var size: CGSize
        var rotation: CGFloat   // 도, 이미지 좌표에서 시계 방향 +
    }

    struct Pose {
        let name: String
        let node: CGPoint       // 정면 대비 눈 한가운데의 변위(머리 캔버스 비율, y 아래)
        /// 이 포즈에서 두 눈이 함께 움직일 수 있는 범위(왼·오른·위·아래, 머리 캔버스 비율).
        /// 눈이 얼굴 밖으로 밀려 잘리거나 수염·입·볼터치 위로 미끄러지지 않게 빌드에서 잰 값.
        var travel: (l: CGFloat, r: CGFloat, u: CGFloat, d: CGFloat) = (1, 1, 1, 1)
        let left: Eye, right: Eye
    }

    private(set) static var rigs: [String: Rig] = [:]
    /// 메뉴에 보일 순서(Characters.json).
    private(set) static var characterIDs: [String] = []
    private static var loaded = false

    // MARK: 레이어

    let layer = CALayer()
    private let headGroup = CALayer()
    private let headLayer = CALayer()
    private let eyesLayer = CALayer()
    private let faceMask = CALayer()
    private let eyeLayers = [CALayer(), CALayer()]

    // MARK: 상태

    private struct Spring { var x = CGPoint.zero, v = CGPoint.zero }

    private var rig: Rig?
    private var center: CGPoint = .zero
    private var pointer: CGPoint?            // 캔버스 비율, y 아래
    private var time: Double = 0
    private var lastTick: CFTimeInterval = 0
    private var pointerMovedAt: Double = 0
    private var eyeHold: CGPoint = .zero
    private var lastDart: Double = -1
    private var gaze = Spring()
    private var head = Spring()
    private var wantedPose = "center"
    private var shownPose = "center"
    private var pendingPose: String?
    private var pendingAt: Double = 0
    private var swapAt: Double = -1
    private var idleOffset: CGPoint = .zero
    private var idleNext: Double = 0
    private var blinkStart: Double = -1
    private var blinkNext: Double = 2.5
    private var blinkLast: Double = -10
    private var eyeOpen: CGFloat = 1
    private var timer: Timer?
    /// 동작 줄이기(손쉬운 사용): 눈·머리를 튕김 없이 바로 목표로 옮기고 깜빡이지 않는다.
    private var reduceMotion = false

    init() {
        layer.isHidden = true
        layer.opacity = Self.restingOpacity
        let still: [String: CAAction] = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(),
                                         "hidden": NSNull(), "opacity": NSNull(), "transform": NSNull()]
        for l in [layer, headGroup, headLayer, eyesLayer, faceMask] + eyeLayers {
            l.actions = still
            l.contentsGravity = .resize
        }
        layer.addSublayer(headGroup)
        headGroup.addSublayer(headLayer)
        headGroup.addSublayer(eyesLayer)
        eyesLayer.mask = faceMask
        eyeLayers.forEach(eyesLayer.addSublayer)
    }

    // MARK: 수명주기

    /// 세션 시작. `center`는 뷰-로컬 좌표(그리드 사용 영역의 중앙)다.
    /// `character` 를 생략하면 설정에서 고른 캐릭터(없으면 기본 캐릭터).
    func start(center: CGPoint, contentsScale: CGFloat, character: String? = nil) {
        stop()
        Self.loadIfNeeded()  // 리소스가 없으면(테스트 등) 빈 레이어로 수명주기만 돈다
        let id = character ?? Settings.shared.companionCharacter
        rig = Self.rigs[id] ?? Self.rigs[Self.defaultCharacter] ?? Self.characterIDs.first.flatMap { Self.rigs[$0] }
        self.center = center
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        time = 0; lastTick = CACurrentMediaTime()
        pointer = nil; pointerMovedAt = 0
        eyeHold = .zero; lastDart = -1; gaze = Spring(); head = Spring()
        wantedPose = "center"; shownPose = "center"; pendingPose = nil; swapAt = -1
        idleOffset = .zero; idleNext = 0
        blinkStart = -1; blinkNext = 2.5; blinkLast = -10; eyeOpen = 1

        let c = Self.canvasSize, layout = rig?.layout ?? Layout(), s = c * layout.headSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [layer, headLayer, eyesLayer, faceMask] + eyeLayers { l.contentsScale = contentsScale }
        layer.bounds = CGRect(x: 0, y: 0, width: c, height: c)
        layer.position = center
        headGroup.bounds = CGRect(x: 0, y: 0, width: s, height: s)
        for l in [headLayer, eyesLayer, faceMask] { l.frame = headGroup.bounds }
        eyeLayers[0].contents = rig?.image("Eye-left")
        eyeLayers[1].contents = rig?.image("Eye-right")
        layer.isHidden = false
        CATransaction.commit()
        render()

        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// 세션 종료. 타이머를 반드시 내려야 오버레이가 사라진 뒤에도 돌지 않는다.
    func stop() {
        timer?.invalidate(); timer = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.isHidden = true
        CATransaction.commit()
    }

    /// 커서 이동(뷰-로컬 좌표). 이벤트 경로에서 불리므로 값만 기록한다(계산·그리기는 타이머에서).
    func track(cursor: CGPoint) {
        guard !layer.isHidden else { return }
        let c = Self.canvasSize
        pointer = CGPoint(x: (cursor.x - (center.x - c / 2)) / c, y: ((center.y + c / 2) - cursor.y) / c)
        pointerMovedAt = time
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(now - lastTick, 1.0 / 20)
        lastTick = now
        guard dt > 0 else { return }
        step(dt)
        render()
    }

    // MARK: 모델

    /// 커서 → 눈 오프셋 목표와 머리 목표점(머리 캔버스 비율, y 아래).
    static func targets(pointer: CGPoint?, eyeLevel: CGPoint = Layout().eyeLevel,
                        extent: Extent = Extent()) -> (eye: CGPoint, head: CGPoint) {
        guard let p = pointer else { return (.zero, .zero) }
        let dx = p.x - eyeLevel.x, dy = p.y - eyeLevel.y, r = hypot(dx, dy)
        guard r > 1e-6 else { return (.zero, .zero) }
        let ux = dx / r, uy = dy / r
        let eyeMag = sin(atan2(r, eyeDepth))
        let headMag = sin(atan2(max(0, r - headDeadZone), headDepth))
        return (CGPoint(x: eyeRangeX * eyeMag * ux, y: (uy < 0 ? eyeRangeUp : eyeRangeDown) * eyeMag * uy),
                CGPoint(x: extent.x * headMag * ux, y: (uy < 0 ? extent.up : extent.down) * headMag * uy))
    }

    /// 머리 목표점 → 포즈. 눈 중심의 이동량 대신 3×3 방향 각도로 고른다: 충분히 멀면 각도가 가장 가까운 포즈, 가까우면 정면. 둘 다 히스테리시스.
    static func choosePose(for target: CGPoint, current: String, extent: Extent = Extent(),
                           sideAngles: [(name: String, angle: CGFloat)] = []) -> String {
        let q = CGPoint(x: target.x / extent.x, y: target.y / (target.y < 0 ? extent.up : extent.down))
        let magnitude = hypot(q.x, q.y), angle = atan2(q.y, q.x)
        let threshold = current == "center" ? headTurnAt + headTurnHysteresis : headTurnAt - headTurnHysteresis
        if magnitude < threshold { return "center" }
        guard let best = sideAngles.min(by: { angleDiff($0.angle, angle) < angleDiff($1.angle, angle) }) else { return current }
        if current == "center" { return best.name }
        guard let now = sideAngles.first(where: { $0.name == current }) else { return best.name }
        return angleDiff(best.angle, angle) + headAngleHysteresis < angleDiff(now.angle, angle) ? best.name : current
    }

    /// 눈 중심의 변위는 얼굴 비대칭·정렬 오차도 포함한다. 방향 선택에는 3×3 포즈의 방향을 쓴다.
    static func direction(for name: String) -> CGPoint {
        CGPoint(x: name.contains("left") ? -1 : name.contains("right") ? 1 : 0,
                y: name.contains("up") ? -1 : name.contains("down") ? 1 : 0)
    }

    /// 두 눈을 한 쌍으로 이동한다. 같은 배율로 제한해야 대각선의 방향·눈 간격이 보존된다.
    static func eyeOffset(_ gaze: CGPoint, pose: Pose, front: Pose) -> CGPoint {
        let perspective = min(1, pose.left.size.width / front.left.size.width,
                              pose.right.size.width / front.right.size.width)
        let x = gaze.x * perspective, y = gaze.y * perspective
        let tr = pose.travel
        let rx = min(eyeRangeX, x < 0 ? tr.l : tr.r)
        let ry = min(y < 0 ? eyeRangeUp : eyeRangeDown, y < 0 ? tr.u : tr.d)
        if (rx <= 0 && abs(x) > 1e-9) || (ry <= 0 && abs(y) > 1e-9) { return .zero }
        let scale = max(1, hypot(x / max(rx, 1e-9), y / max(ry, 1e-9)))
        return CGPoint(x: x / scale, y: y / scale)
    }

    private static func angleDiff(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let d = (a - b).truncatingRemainder(dividingBy: 2 * .pi)
        return abs((d + 3 * .pi).truncatingRemainder(dividingBy: 2 * .pi) - .pi)
    }

    private func startBlink() {
        guard !reduceMotion, blinkStart < 0, time - blinkLast > Self.blinkMinGap else { return }
        blinkStart = time
    }

    private func step(_ dt: Double) {
        time += dt
        let t = time
        let extent = rig?.extent ?? Extent()
        let target = Self.targets(pointer: pointer, eyeLevel: rig?.layout.eyeLevel ?? Layout().eyeLevel, extent: extent)
        var d = target.eye

        // 커서가 멈춰 있으면 아주 작게 시선을 옮긴다(살아 있는 느낌)
        if !reduceMotion, pointer != nil, t - pointerMovedAt > Self.idleAfter {
            if t >= idleNext {
                idleOffset = CGPoint(x: .random(in: -1...1) * Self.idleAmplitude,
                                     y: .random(in: -1...1) * Self.idleAmplitude * 0.6)
                idleNext = t + .random(in: Self.idleGap)
            }
        } else { idleOffset = .zero }
        // 미세 움직임도 커서 반대편으로 시선을 뒤집지 않는다.
        d.x += idleOffset.x * min(1, abs(d.x) / Self.idleAmplitude)
        d.y += idleOffset.y * min(1, abs(d.y) / Self.idleAmplitude)

        // 눈: 멈춰 있는 위치에서 충분히 벗어났을 때만 휙 옮긴다
        let off = hypot(d.x - eyeHold.x, d.y - eyeHold.y) / Self.eyeRangeX
        let since = t - lastDart
        let reversed = d.x * eyeHold.x < 0 || d.y * eyeHold.y < 0
        if hypot(d.x, d.y) < 1e-6 || reversed || (since > Self.dartMinGap && (off > Self.dartThreshold || (off > Self.dartSmall && since > Self.dartRefresh))) {
            if off > Self.blinkGazeJump { startBlink() }
            eyeHold = d; lastDart = t
        }

        // 머리: 원하는 포즈가 바뀌면 눈이 먼저 가고, 깜빡이기 시작해 거의 감긴 순간 교체한다.
        // 이미 기다리는 교체가 있으면 목표만 바꾸고 시각은 그대로 둔다(매번 다시 세면 교체가 계속 미뤄진다).
        wantedPose = Self.choosePose(for: target.head, current: wantedPose, extent: extent,
                                     sideAngles: rig?.sideAngles ?? [])
        if wantedPose == shownPose {
            pendingPose = nil
        } else if wantedPose != pendingPose {
            if pendingPose == nil {
                pendingAt = max(t + Self.headLag, swapAt + Self.headMinHold)
            }
            pendingPose = wantedPose
            eyeHold = d; lastDart = t
        }
        eyeOpen = advanceBlink()
        if reduceMotion {
            shownPose = wantedPose; pendingPose = nil
            eyeHold = target.eye; eyeOpen = 1
        } else if let next = pendingPose {
            // 최소 유지 시간이 끝나기 직전에 감는다. 자연 깜빡임 제한 때문에 열린 눈으로
            // 교체되거나, 감았다가 다시 뜬 뒤 교체되던 문제를 막는다.
            if t >= pendingAt - Self.blinkClose && (blinkStart < 0 || t - blinkStart >= Self.blinkClose + Self.blinkHold) {
                blinkStart = t
                eyeOpen = advanceBlink()
            }
            if t >= pendingAt && eyeOpen <= 0.12 {
                shownPose = next; pendingPose = nil; swapAt = t
            }
        }
        let goal = rig?.poses[shownPose]?.node ?? .zero
        if reduceMotion {
            gaze.x = eyeHold; head.x = goal
        } else {
            Self.criticalSpring(&gaze, goal: eyeHold, halfLife: Self.eyeHalfLife, dt: dt)
            Self.dampedSpring(&head, goal: goal, frequency: Self.headFrequency, damping: Self.headDamping, dt: dt)
        }
    }

    private func advanceBlink() -> CGFloat {
        if blinkStart < 0 && time >= blinkNext && !reduceMotion { blinkStart = time }
        guard blinkStart >= 0 else { return 1 }
        let k = time - blinkStart
        let closed: Double
        if k < Self.blinkClose { closed = k / Self.blinkClose }
        else if k < Self.blinkClose + Self.blinkHold { closed = 1 }
        else if k < Self.blinkClose + Self.blinkHold + Self.blinkOpen {
            closed = 1 - (k - Self.blinkClose - Self.blinkHold) / Self.blinkOpen
        } else {
            blinkStart = -1; blinkLast = time; blinkNext = time + .random(in: Self.blinkInterval)
            return 1
        }
        return CGFloat(1 - 0.9 * closed * closed * (3 - 2 * closed))
    }

    // 임계감쇠 스프링(theorangeduck, "Spring-It-On")
    private static func criticalSpring(_ s: inout Spring, goal: CGPoint, halfLife: Double, dt: Double) {
        let y = 2 * log(2.0) / halfLife, e = CGFloat(exp(-y * dt)), yy = CGFloat(y), t = CGFloat(dt)
        func axis(_ x: inout CGFloat, _ v: inout CGFloat, _ g: CGFloat) {
            let j0 = x - g, j1 = v + j0 * yy
            x = e * (j0 + j1 * t) + g
            v = e * (v - j1 * yy * t)
        }
        axis(&s.x.x, &s.v.x, goal.x)
        axis(&s.x.y, &s.v.y, goal.y)
    }

    // 감쇠 스프링(살짝 넘침). 프레임이 길어도 안정적이도록 잘게 나눈다.
    private static func dampedSpring(_ s: inout Spring, goal: CGPoint, frequency: Double, damping: Double, dt: Double) {
        let k = CGFloat(pow(2 * .pi * frequency, 2)), c = CGFloat(2 * damping) * k.squareRoot()
        let n = Int((dt / 0.004).rounded(.up)), h = CGFloat(dt) / CGFloat(max(n, 1))
        for _ in 0..<max(n, 1) {
            s.v.x += (k * (goal.x - s.x.x) - c * s.v.x) * h
            s.v.y += (k * (goal.y - s.x.y) - c * s.v.y) * h
            s.x.x += s.v.x * h
            s.x.y += s.v.y * h
        }
    }

    // MARK: 그리기

    private func render() {
        guard let rig, let pose = rig.poses[shownPose], let front = rig.poses["center"] else { return }
        let c = Self.canvasSize, s = c * rig.layout.headSize

        let offset = Self.eyeOffset(gaze.x, pose: pose, front: front)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        headLayer.contents = rig.image("Head-\(pose.name)")
        faceMask.contents = rig.image("Face-\(pose.name)")
        // 머리 위치: 튕김 스프링만큼 시선 쪽으로 밀린다(y 아래 → 위로 뒤집는다)
        headGroup.position = CGPoint(x: c / 2 + head.x.x * Self.headShift * s,
                                     y: c * (1 - rig.layout.headTop) - s / 2 - head.x.y * Self.headShift * s)

        for (i, eye) in [pose.left, pose.right].enumerated() {
            let w = eye.size.width * s, h = eye.size.height * s * eyeOpen
            // 깜빡일 때는 아래쪽으로 약간 치우쳐 감긴다
            let cy = eye.position.y + offset.y + (0.1 - 0.1 * eyeOpen) * eye.size.height
            let l = eyeLayers[i]
            l.bounds = CGRect(x: 0, y: 0, width: w, height: max(h, 0.5))
            l.position = CGPoint(x: (eye.position.x + offset.x) * s, y: (1 - cy) * s)
            l.setAffineTransform(CGAffineTransform(rotationAngle: -eye.rotation * .pi / 180))
        }
        CATransaction.commit()
    }

    // MARK: 리소스 로드

    /// 앱 시작 시 한 번 디코딩한다(커서 이벤트 경로에서는 절대 디코딩하지 않는다).
    static func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = Bundle.main.url(forResource: "Characters", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let order = root["order"] as? [String] else {
            glog("캐릭터 목록 없음")
            return
        }
        for id in order {
            if let rig = loadRig(id) {
                rigs[id] = rig
                characterIDs.append(id)
            }
        }
    }

    private static func loadRig(_ id: String) -> Rig? {
        guard let url = Bundle.main.url(forResource: "Character-\(id)", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = root["poses"] as? [String: [String: Any]] else {
            glog("캐릭터 포즈 없음: \(id)")
            return nil
        }
        func point(_ v: Any?) -> CGPoint {
            let a = v as? [Double] ?? [0, 0]
            return CGPoint(x: a[0], y: a[1])
        }
        func eye(_ v: Any?) -> Eye {
            let d = v as? [String: Any] ?? [:], size = point(d["size"])
            return Eye(position: point(d["pos"]), size: CGSize(width: size.x, height: size.y),
                       rotation: CGFloat(d["rot"] as? Double ?? 0))
        }
        var poses: [String: Pose] = [:]
        for (name, p) in raw {
            let eyes = p["eyes"] as? [String: Any] ?? [:]
            var pose = Pose(name: name, node: point(p["node"]), left: eye(eyes["left"]), right: eye(eyes["right"]))
            if let t = p["travel"] as? [String: Double] {
                pose.travel = (CGFloat(t["l"] ?? 1), CGFloat(t["r"] ?? 1), CGFloat(t["u"] ?? 1), CGFloat(t["d"] ?? 1))
            }
            poses[name] = pose
        }
        let l = root["layout"] as? [String: Double] ?? [:]
        let defaults = Layout()
        let layout = Layout(headSize: CGFloat(l["headSize"] ?? defaults.headSize),
                            headTop: CGFloat(l["headTop"] ?? defaults.headTop))
        let nodes = poses.values.map(\.node)
        let extent = Extent(x: nodes.map { abs($0.x) }.max() ?? 1, up: -(nodes.map(\.y).min() ?? -1),
                            down: nodes.map(\.y).max() ?? 1)
        let sideAngles = poses.values.filter { $0.name != "center" }.map { pose in
            let q = direction(for: pose.name)
            return (name: pose.name, angle: atan2(q.y, q.x))
        }.sorted { $0.name < $1.name }

        var images: [String: CGImage] = [:]
        var parts = ["Eye-left", "Eye-right"]
        for name in poses.keys { parts += ["Head-\(name)", "Face-\(name)"] }
        for part in parts {
            guard let url = Bundle.main.url(forResource: "Character-\(id)-\(part)", withExtension: "png"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else {
                glog("캐릭터 이미지 없음: \(id)-\(part)")
                continue
            }
            images[part] = image
        }
        return Rig(id: id, names: root["name"] as? [String: String] ?? [:], layout: layout, poses: poses,
                   images: images, extent: extent, sideAngles: sideAngles)
    }
}
