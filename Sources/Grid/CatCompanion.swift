import AppKit
import QuartzCore

/// 중앙 고양이. Aseprite에서 그린 방향 간 직접 전환을 재생한다.
/// 눈이 먼저 보고 얼굴이 뒤따른다. 입력이 바뀌면 현재 프레임을 유지한 채
/// 가장 가까운 새 방향 전환으로 즉시 이어 재생한다.
@MainActor
final class CatCompanion {

    /// 시선 방향. 에셋 접두사와 1:1 로 대응한다(왼쪽도 직접 그려져 있어 반전이 없다).
    enum Direction: String, CaseIterable {
        case up, down, left, right
        case upLeft = "up-left", upRight = "up-right"
        case downLeft = "down-left", downRight = "down-right"

        /// 8방향 섹터(0 = 오른쪽, 반시계 방향으로 45°씩).
        static func forSector(_ sector: Int) -> Direction {
            switch ((sector % 8) + 8) % 8 {
            case 0: return .right
            case 1: return .upRight
            case 2: return .up
            case 3: return .upLeft
            case 4: return .left
            case 5: return .downLeft
            case 6: return .down
            default: return .downRight
            }
        }
    }

    // MARK: 튜닝 값

    static let sectorCount = 8
    static let dozeSteps = 3

    /// 머리 반지름(pt). 128pt 캔버스 안에서 머리가 약 96pt 다.
    static let headRadius: CGFloat = 48
    /// 커서가 **얼굴 한가운데**를 밟았을 때만 짜증.
    static let annoyRadius: CGFloat = headRadius * 0.7
    /// 머리 외곽을 벗어나면 풀린다. 경계에서 표정이 떨리지 않도록 히스테리시스를 둔다.
    static let annoyReleaseRadius: CGFloat = headRadius
    /// 이 거리(pt) 안쪽이면 중립으로 돌아간다.
    static let centerDeadZone: CGFloat = headRadius * 0.45
    /// 섹터 경계를 이만큼(도) 확실히 넘어야 방향을 바꾼다.
    /// 없으면 경계에 커서를 두었을 때 0.6° 떨림에도 포즈가 초당 몇 번씩 튄다.
    static let sectorHysteresis = 4.0

    /// 졸기 시작까지 / 눈이 한 단계 더 감기는 간격(초). 마지막 단계에서는 멈춘다.
    private let dozeDelay: TimeInterval = 2.5
    private let dozeInterval: TimeInterval = 0.45
    /// 추적 중 눈을 깜빡이는 간격 범위와 한 프레임 길이(초).
    private let blinkEvery: ClosedRange<TimeInterval> = 3.5...7.0
    private let blinkFrame: TimeInterval = 0.07
    /// 오버레이를 가리지 않도록 살짝 투명하게.
    private let restingOpacity: Float = 0.9

    // MARK: 상태

    private enum Mood {
        case tracking
        case annoyed
        case dozing(Int)
        case asleep
    }

    let layer = CALayer()
    private let eyes = CALayer()
    private var pointerGaze: CGPoint = .zero

    /// 스프라이트 캐시는 **인스턴스가 아니라 타입에** 둔다. 오버레이 창은 arm 마다 새로
    /// 만들어지므로 인스턴스 캐시였다면 그리드를 켤 때마다 53장을 다시 디코딩했을 것이다.
    private static var sprites: [String: CGImage] = [:]
    /// 스프라이트 한 변(pt). 에셋에서 읽어 둔다.
    private static var canvasSize: CGFloat = 128

    private var mood: Mood = .tracking
    /// 지금 바라보는 방향. nil 이면 중립.
    private var facing: Direction?
    private var target: Direction?
    private var transitioning = false
    private var activeDestination: Direction?
    private var transitionStartedAt: CFTimeInterval = 0
    private var playingSamples: [CatTransitionLibrary.Sample] = []
    private var playingDurations: [TimeInterval] = []
    private var playbackGeneration = 0
    private var idleGeneration = 0
    private var completionTimer: Timer?
    private var sleepPending = false
    private var timer: Timer?
    /// 지금 idle 타이머가 "마지막 움직임 후 dozeDelay" 를 기다리는 중인지(졸음 단계 타이머와 구분).
    private var idleTimerWaitsForActivity = false
    private var lastActivity: CFTimeInterval = 0
    /// 깜빡임 예약과 눈을 다시 뜨는 타이머 모두 여기 둔다 → `stop()`이 확실히 내린다.
    private var blinkTimer: Timer?
    /// 동작 줄이기(손쉬운 사용): 머리 전환·눈 이동을 애니메이션 없이 최종 포즈로 바로 바꾼다.
    private var reduceMotion = false
    /// 머리 중심의 뷰-로컬 좌표. `start(center:)`에서 한 번만 정해진다.
    private var center: CGPoint = .zero

    init() {
        layer.isHidden = true
        layer.opacity = restingOpacity
        // 픽셀아트 — 보간하면 도트가 흐려진다.
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        // contents 는 클립 애니메이션이 직접 다루므로 암묵 애니메이션을 끈다.
        layer.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(),
                         "hidden": NSNull(), "opacity": NSNull(), "transform": NSNull()]
        eyes.actions = layer.actions
        eyes.magnificationFilter = .nearest
        eyes.minificationFilter = .nearest
        eyes.isHidden = true
        layer.addSublayer(eyes)
    }

    // MARK: 수명주기

    /// 세션 시작. `center`는 뷰-로컬 좌표(그리드 사용 영역의 중앙)다.
    func start(center: CGPoint, contentsScale: CGFloat) {
        self.center = center
        Self.loadSpritesIfNeeded()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = CGRect(x: 0, y: 0, width: Self.canvasSize, height: Self.canvasSize)
        layer.contentsScale = contentsScale
        layer.position = center
        layer.isHidden = false
        layer.removeAnimation(forKey: Self.clipKey)
        layer.contents = Self.sprites[Self.neutralName]
        eyes.bounds = layer.bounds
        eyes.position = CGPoint(x: 64, y: 64)
        eyes.contents = CatTransitionLibrary.eyes
        eyes.isHidden = true
        eyes.removeAllAnimations()
        pointerGaze = .zero
        CATransaction.commit()

        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        mood = .tracking
        facing = nil
        target = nil
        transitioning = false
        sleepPending = false
        playbackGeneration += 1
        completionTimer?.invalidate(); completionTimer = nil
        playingSamples = []; playingDurations = []
        noteActivity()
        scheduleBlink()
    }

    /// 세션 종료. 타이머를 반드시 내려야 오버레이가 사라진 뒤에도 돌지 않는다.
    func stop() {
        playbackGeneration += 1
        idleGeneration += 1
        completionTimer?.invalidate(); completionTimer = nil
        transitioning = false
        sleepPending = false
        timer?.invalidate(); timer = nil
        blinkTimer?.invalidate(); blinkTimer = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: Self.clipKey)
        eyes.removeAllAnimations()
        layer.isHidden = true
        CATransaction.commit()
    }

    /// 커서 이동. **이벤트 탭 경로에서 매 이동마다 호출되므로 가벼워야 한다.**
    func track(cursor: CGPoint) {
        guard !layer.isHidden else { return }

        let dx = cursor.x - center.x
        let dy = cursor.y - center.y
        let distance = (dx * dx + dy * dy).squareRoot()

        // 짜증 ↔ 추적 전환은 히스테리시스로 경계 떨림을 막는다.
        let annoyed: Bool
        if case .annoyed = mood {
            annoyed = distance <= Self.annoyReleaseRadius
        } else {
            annoyed = distance < Self.annoyRadius
        }
        noteActivity()
        sleepPending = false

        if annoyed {
            if case .annoyed = mood {} else {
                mood = .annoyed
                facing = nil
                target = nil
                showStatic("cat-angry")
            }
            return
        }

        // Waking must reset the static sleepy/angry pose even if direction is unchanged.
        if case .tracking = mood {} else {
            facing = nil
            showStatic(Self.neutralName)
        }
        mood = .tracking
        pointerGaze = Self.gaze(dx: dx, dy: dy)
        target = Self.direction(dx: dx, dy: dy, distance: distance, current: target ?? facing)
        advanceTransition()
        if !eyes.isHidden, let pose = currentSample()?.pose { aimEyes(pose: pose) }
    }

    /// Continuous attention, including small movements within one head sector.
    static func gaze(dx: CGFloat, dy: CGFloat) -> CGPoint {
        let distance = hypot(dx, dy)
        guard distance > 0 else { return .zero }
        let reach = min(5.2, max(3.0, distance / 55))
        return CGPoint(x: dx / distance * reach, y: -dy / distance * reach)
    }

    static func transitionName(from: Direction?, to: Direction?) -> String {
        "\(from?.rawValue ?? "neutral")_to_\(to?.rawValue ?? "neutral")"
    }

    // MARK: 매핑 (에셋 없이도 검증할 수 있게 순수 함수로 둔다)

    /// 커서 방향을 8방향 섹터로 뭉뚱그린다. 코앞이면 nil(중립).
    /// 좌표계는 뷰-로컬(y 는 위쪽이 +)이다 — 여기가 뒤집히면 커서 반대를 쳐다본다.
    ///
    /// `current` 를 주면 **그 방향을 유지하는 쪽에 히스테리시스만큼 가산점**을 준다.
    /// 없으면 섹터 경계에 커서를 둔 것만으로 포즈가 초당 몇 번씩 튄다.
    static func direction(dx: CGFloat, dy: CGFloat, distance: CGFloat,
                          current: Direction? = nil) -> Direction? {
        guard distance > centerDeadZone else { return nil }
        var degrees = atan2(Double(dy), Double(dx)) * 180 / .pi
        if degrees < 0 { degrees += 360 }

        let step = 360.0 / Double(sectorCount)
        let plain = Direction.forSector(Int((degrees / step).rounded()))
        guard let current, plain != current, let ring = sector(of: current) else { return plain }

        var offset = abs(degrees - Double(ring) * step)
        if offset > 180 { offset = 360 - offset }
        return offset <= step / 2 + sectorHysteresis ? current : plain
    }

    /// 방향 → 섹터 번호(역방향 조회).
    static func sector(of direction: Direction) -> Int? {
        (0..<sectorCount).first { Direction.forSector($0) == direction }
    }

    // MARK: Direction-to-direction playback
    private static let clipKey = "cat.clip"
    private static let neutralName = "cat-neutral"

    private func advanceTransition() {
        guard !layer.isHidden else { return }
        if transitioning {
            guard target != activeDestination, let current = currentSample(),
                  let samples = CatTransitionLibrary.continuation(from: current, to: target?.rawValue ?? "neutral") else { return }
            play(samples: samples, destination: target)
            return
        }
        guard facing != target else {
            if sleepPending { sleepPending = false; advanceIdle() }
            return
        }
        let destination = target
        let name = Self.transitionName(from: facing, to: destination)
        guard let clip = CatTransitionLibrary.clips[name],
              !clip.images.isEmpty else {
            // Keep a usable static fallback when a resource is absent.
            showStatic(destination.map { "cat-\($0.rawValue)-6" } ?? Self.neutralName)
            facing = destination
            if sleepPending { sleepPending = false; advanceIdle() }
            return
        }

        play(samples: clip.samples, destination: destination)
    }

    /// Eyes respond within the first refresh; the elastic tail gets more settling time.
    static func frameDurations(count: Int) -> [TimeInterval] {
        guard count >= 2 else { return [] }
        return (0..<(count - 1)).map { index in
            let progress = Double(index) / Double(max(1, count - 2))
            return 0.012 + 0.018 * progress * progress
        }
    }

    private func currentSample() -> CatTransitionLibrary.Sample? {
        guard !playingSamples.isEmpty else { return nil }
        var elapsed = max(0, CACurrentMediaTime() - transitionStartedAt)
        for (index, duration) in playingDurations.enumerated() {
            if elapsed < duration { return playingSamples[index] }
            elapsed -= duration
        }
        return playingSamples.last
    }

    private func play(samples: [CatTransitionLibrary.Sample], destination: Direction?) {
        guard let last = samples.last else { return }
        let durations = Self.frameDurations(count: samples.count)
        let total = durations.reduce(0, +)
        guard total > 0 else { return }
        if reduceMotion {
            showSettled(last: last, destination: destination)
            return
        }
        var elapsed = 0.0
        var keyTimes: [NSNumber] = [0]
        for duration in durations {
            elapsed += duration
            keyTimes.append(NSNumber(value: elapsed / total))
        }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = samples.map(\.image)
        animation.keyTimes = keyTimes
        animation.calculationMode = .discrete
        animation.duration = total
        animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        transitioning = true
        activeDestination = destination
        transitionStartedAt = CACurrentMediaTime()
        playingSamples = samples
        playingDurations = durations
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = CatTransitionLibrary.settledImage(for: destination?.rawValue ?? "neutral") ?? last.image
        layer.add(animation, forKey: Self.clipKey)
        let positions = samples.map { sample -> NSValue in
            let offset = sample.pose.eyeOffset(toward: pointerGaze)
            return NSValue(point: CGPoint(x: 64 + offset.x, y: 64 + offset.y))
        }
        // 정적 포즈(눈이 그림에 포함, 눈 레이어 숨김)에서 시작하면 숨어 있던 옛 위치가 아니라
        // 클립 첫 프레임의 눈 위치에서 출발한다.
        let oldEyePosition = eyes.isHidden ? positions[0].pointValue
                                           : (eyes.presentation()?.position ?? eyes.position)
        eyes.isHidden = false
        let eyeMotion = CAKeyframeAnimation(keyPath: "position")
        eyeMotion.values = [NSValue(point: oldEyePosition)] + positions.dropFirst()
        eyeMotion.keyTimes = keyTimes
        eyeMotion.calculationMode = .discrete
        eyeMotion.duration = total
        eyeMotion.beginTime = animation.beginTime
        eyes.position = positions.last!.pointValue
        eyes.add(eyeMotion, forKey: "gaze")
        CATransaction.commit()
        scheduleCompletion(after: total, destination: destination)
    }

    /// 동작 줄이기: 전환 클립 없이 목적지 포즈와 눈 위치를 바로 보여 주고, 완료 처리는 평소대로 한다.
    private func showSettled(last: CatTransitionLibrary.Sample, destination: Direction?) {
        let offset = last.pose.eyeOffset(toward: pointerGaze)
        transitioning = true
        activeDestination = destination
        transitionStartedAt = CACurrentMediaTime()
        playingSamples = [last]
        playingDurations = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: Self.clipKey)
        layer.contents = CatTransitionLibrary.settledImage(for: destination?.rawValue ?? "neutral") ?? last.image
        eyes.removeAllAnimations()
        eyes.position = CGPoint(x: 64 + offset.x, y: 64 + offset.y)
        eyes.isHidden = false
        CATransaction.commit()
        scheduleCompletion(after: 0, destination: destination)
    }

    private func aimEyes(pose: CatTransitionLibrary.Pose) {
        let offset = pose.eyeOffset(toward: pointerGaze)
        let destination = CGPoint(x: 64 + offset.x, y: 64 + offset.y)
        // 머리 전환 클립은 시작 시점의 조준으로 눈 경로를 미리 짜 둔다. 재생 중(~0.17초)에는 그 경로를
        // 유지하고, 완료 콜백이 곧바로 이 함수를 다시 불러 그 사이 바뀐 조준으로 옮긴다.
        guard !transitioning else { return }
        guard eyes.position != destination else { return }
        if reduceMotion {
            eyes.removeAnimation(forKey: "gaze")
            eyes.position = destination
            return
        }
        let current = eyes.presentation()?.position ?? eyes.position
        let midpoint = CGPoint(x: ((current.x + destination.x) / 4).rounded() * 2,
                               y: ((current.y + destination.y) / 4).rounded() * 2)
        let animation = CAKeyframeAnimation(keyPath: "position")
        animation.values = [NSValue(point: current), NSValue(point: midpoint), NSValue(point: destination)]
        animation.keyTimes = [0, 0.35, 1]
        animation.calculationMode = .discrete
        animation.duration = 0.045
        eyes.position = destination
        eyes.add(animation, forKey: "gaze")
    }

    private func scheduleCompletion(after delay: TimeInterval, destination: Direction?) {
        completionTimer?.invalidate()
        playbackGeneration += 1
        let generation = playbackGeneration
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.layer.isHidden, self.playbackGeneration == generation else { return }
                self.facing = destination
                self.transitioning = false
                self.completionTimer = nil
                self.advanceTransition()
                if !self.eyes.isHidden, let pose = self.currentSample()?.pose { self.aimEyes(pose: pose) }
            }
        }
        completionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// 클립을 끊고 한 장을 바로 보여 준다(짜증·졸음·깜빡임).
    private func showStatic(_ name: String) {
        playbackGeneration += 1
        completionTimer?.invalidate(); completionTimer = nil
        transitioning = false
        guard let image = Self.sprites[name] else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: Self.clipKey)
        eyes.isHidden = true
        eyes.removeAllAnimations()
        layer.contents = image
        CATransaction.commit()
    }

    // MARK: 깜빡임

    /// 추적 중 가끔 눈을 깜빡인다. 살아 있는 느낌을 준다.
    private func scheduleBlink() {
        scheduleBlinkTimer(after: .random(in: blinkEvery)) { $0.blink() }
    }

    private func scheduleBlinkTimer(after delay: TimeInterval, _ action: @escaping (CatCompanion) -> Void) {
        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                // 세션이 끝났으면(숨김) 다시 예약하지 않는다 — 다음 `start()`가 새로 예약한다.
                guard let self, !self.layer.isHidden else { return }
                action(self)
            }
        }
    }

    private func blink() {
        guard case .tracking = mood, !transitioning else {
            scheduleBlink()
            return
        }
        if !eyes.isHidden, let closed = CatTransitionLibrary.closedEyes {
            // 눈 레이어만 감은 눈으로 바꾼다 — 머리 방향과 무관하게 깜빡일 수 있다.
            // (정면 전용 그림 cat-doze1 을 쓰면 옆을 볼 때 고개가 정면으로 튀었다 돌아온다.)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            eyes.contents = closed
            CATransaction.commit()
            scheduleBlinkTimer(after: blinkFrame) { cat in
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                cat.eyes.contents = CatTransitionLibrary.eyes
                CATransaction.commit()
                cat.scheduleBlink()
            }
        } else if facing == nil {
            // 눈이 그림에 포함된 정면 정지 포즈.
            showStatic("cat-doze1")
            scheduleBlinkTimer(after: blinkFrame) { cat in
                if case .tracking = cat.mood, cat.facing == nil, !cat.transitioning {
                    cat.showStatic(Self.neutralName)
                }
                cat.scheduleBlink()   // 도중에 움직였어도 다음 깜빡임은 이어진다.
            }
        } else {
            scheduleBlink()
        }
    }

    // MARK: idle — 눈 감기 → 잠

    /// 커서가 움직였다. 이벤트마다 타이머를 새로 만들지 않고 시각만 기록한다 — 이미 "움직임 후
    /// dozeDelay" 타이머가 있으면 그 타이머가 깨어났을 때 남은 시간만큼 다시 기다린다.
    private func noteActivity() {
        lastActivity = CACurrentMediaTime()
        guard !(idleTimerWaitsForActivity && timer != nil) else { return }
        restartTimer(after: dozeDelay, waitsForActivity: true)
    }

    private func restartTimer(after delay: TimeInterval, waitsForActivity: Bool = false) {
        timer?.invalidate()
        idleGeneration += 1
        idleTimerWaitsForActivity = waitsForActivity
        let generation = idleGeneration
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.idleGeneration == generation else { return }
                if self.idleTimerWaitsForActivity {
                    let remaining = self.dozeDelay - (CACurrentMediaTime() - self.lastActivity)
                    if remaining > 0.01 {
                        self.restartTimer(after: remaining, waitsForActivity: true)
                        return
                    }
                }
                self.timer = nil
                self.idleTimerWaitsForActivity = false
                self.advanceIdle()
            }
        }
    }

    private func advanceIdle() {
        guard !layer.isHidden else { return }
        switch mood {
        case .tracking, .annoyed:
            if transitioning || facing != nil {
                sleepPending = true
                target = nil
                pointerGaze = .zero
                advanceTransition()
                return
            }
            mood = .dozing(0)
            showStatic("cat-doze0")
            restartTimer(after: dozeInterval)

        case .dozing(let step) where step + 1 < Self.dozeSteps:
            mood = .dozing(step + 1)
            showStatic("cat-doze\(step + 1)")
            restartTimer(after: dozeInterval)

        case .dozing:
            // 완전히 잠들면 그대로 멈춘다. 타이머를 내려 두면 커서가 움직일 때까지
            // 아무 일도 일어나지 않는다.
            mood = .asleep
            showStatic("cat-doze\(Self.dozeSteps - 1)")
            timer?.invalidate()
            timer = nil

        case .asleep:
            break
        }
    }

    // MARK: 에셋

    static func loadSpritesIfNeeded() {
        guard sprites.isEmpty else { return }
        CatTransitionLibrary.load()
        var names = [neutralName, "cat-angry"]
        names += (0..<dozeSteps).map { "cat-doze\($0)" }
        for direction in Direction.allCases {
            names.append("cat-\(direction.rawValue)-6")
        }
        for name in names {
            guard let image = NSImage(named: name) else {
                glog("고양이 스프라이트 없음: \(name)")
                continue
            }
            sprites[name] = bestCGImage(of: image)
            canvasSize = image.size.width
        }
    }

    /// 에셋 카탈로그의 @1x/@2x 중 **픽셀이 가장 큰 표현**을 고른다.
    private static func bestCGImage(of image: NSImage) -> CGImage? {
        let best = image.representations.max { $0.pixelsWide < $1.pixelsWide }
        if let bitmap = best as? NSBitmapImageRep, let cg = bitmap.cgImage { return cg }
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
