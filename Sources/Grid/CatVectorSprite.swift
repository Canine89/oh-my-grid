import AppKit
import QuartzCore

/// 한 좌표계(104 × 104)에서 그려지는 코리안 숏헤어 벡터 리그.
///
/// PNG 프레임을 서로 교체하면 각 그림의 투명 여백·안티앨리어싱 차이만큼 등록점이
/// 흔들릴 수 있다. 이 리그는 SVG와 같은 path/shape 모델을 Core Animation 레이어로
/// 직접 표현한다. 따라서 모든 표정과 시선이 동일한 `anchorPoint`를 공유하고, 추적
/// 중에는 벡터 path만 바뀐다.
@MainActor
final class CatVectorSprite {
    static let canvasSize: CGFloat = 104

    let layer = CALayer()

    private let head = CAShapeLayer()
    private let muzzle = CAShapeLayer()
    private let stripes = CAShapeLayer()
    private let features = CAShapeLayer()
    private let pupils = CAShapeLayer()
    private let sleepyEyes = CAShapeLayer()
    private let angryBrows = CAShapeLayer()

    private let fur = NSColor(calibratedRed: 0.60, green: 0.43, blue: 0.27, alpha: 1).cgColor
    private let cream = NSColor(calibratedRed: 0.88, green: 0.75, blue: 0.57, alpha: 1).cgColor
    private let ink = NSColor(calibratedWhite: 0.10, alpha: 1).cgColor

    init() {
        layer.bounds = CGRect(x: 0, y: 0, width: Self.canvasSize, height: Self.canvasSize)
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.masksToBounds = false
        layer.actions = ["transform": NSNull(), "position": NSNull(), "bounds": NSNull()]

        configureStaticArt()
        [head, muzzle, stripes, features, pupils, sleepyEyes, angryBrows].forEach(layer.addSublayer)
        apply(assetName: "cat-center")
    }

    /// 기존 스프라이트의 논리 이름을 받아 동일한 상태를 표시한다.
    func apply(assetName: String) {
        let gaze: CGPoint
        let sleep: CGFloat
        let angry: Bool
        switch assetName {
        case "cat-up": gaze = CGPoint(x: 0, y: -5); sleep = 0; angry = false
        case "cat-down": gaze = CGPoint(x: 0, y: 5); sleep = 0; angry = false
        case "cat-right": gaze = CGPoint(x: 6, y: 0); sleep = 0; angry = false
        case "cat-up-right": gaze = CGPoint(x: 5, y: -4); sleep = 0; angry = false
        case "cat-down-right": gaze = CGPoint(x: 5, y: 4); sleep = 0; angry = false
        case "cat-doze0": gaze = .zero; sleep = 0.36; angry = false
        case "cat-doze1": gaze = .zero; sleep = 0.70; angry = false
        case "cat-doze2": gaze = .zero; sleep = 1; angry = false
        case "cat-angry": gaze = .zero; sleep = 0; angry = true
        default: gaze = .zero; sleep = 0; angry = false
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pupils.path = pupilPath(offset: gaze)
        pupils.isHidden = sleep > 0.05
        sleepyEyes.path = sleepyPath(closing: sleep)
        sleepyEyes.isHidden = sleep <= 0.05
        angryBrows.isHidden = !angry
        CATransaction.commit()
    }

    private func configureStaticArt() {
        let face = CGMutablePath()
        face.move(to: CGPoint(x: 21, y: 34))
        face.addLine(to: CGPoint(x: 28, y: 13))
        face.addCurve(to: CGPoint(x: 44, y: 26), control1: CGPoint(x: 32, y: 18), control2: CGPoint(x: 37, y: 22))
        face.addCurve(to: CGPoint(x: 60, y: 26), control1: CGPoint(x: 49, y: 23), control2: CGPoint(x: 55, y: 23))
        face.addLine(to: CGPoint(x: 76, y: 13))
        face.addLine(to: CGPoint(x: 83, y: 35))
        face.addCurve(to: CGPoint(x: 76, y: 77), control1: CGPoint(x: 87, y: 57), control2: CGPoint(x: 82, y: 71))
        face.addCurve(to: CGPoint(x: 52, y: 88), control1: CGPoint(x: 69, y: 85), control2: CGPoint(x: 59, y: 88))
        face.addCurve(to: CGPoint(x: 28, y: 77), control1: CGPoint(x: 43, y: 88), control2: CGPoint(x: 34, y: 85))
        face.addCurve(to: CGPoint(x: 21, y: 34), control1: CGPoint(x: 22, y: 68), control2: CGPoint(x: 17, y: 51))
        face.closeSubpath()
        head.path = face
        head.fillColor = fur
        head.strokeColor = ink
        head.lineWidth = 2.6

        let m = CGMutablePath()
        m.addEllipse(in: CGRect(x: 34, y: 55, width: 18, height: 18))
        m.addEllipse(in: CGRect(x: 52, y: 55, width: 18, height: 18))
        muzzle.path = m
        muzzle.fillColor = cream

        let s = CGMutablePath()
        // 이마 M 무늬와 뺨의 태비 줄. 선의 끝을 둥글게 처리해 손그림 느낌을 남긴다.
        s.move(to: CGPoint(x: 40, y: 27)); s.addLine(to: CGPoint(x: 45, y: 38)); s.addLine(to: CGPoint(x: 50, y: 28))
        s.move(to: CGPoint(x: 54, y: 28)); s.addLine(to: CGPoint(x: 59, y: 38)); s.addLine(to: CGPoint(x: 64, y: 27))
        s.move(to: CGPoint(x: 27, y: 51)); s.addLine(to: CGPoint(x: 38, y: 54))
        s.move(to: CGPoint(x: 26, y: 60)); s.addLine(to: CGPoint(x: 37, y: 61))
        s.move(to: CGPoint(x: 77, y: 51)); s.addLine(to: CGPoint(x: 66, y: 54))
        s.move(to: CGPoint(x: 78, y: 60)); s.addLine(to: CGPoint(x: 67, y: 61))
        stripes.path = s
        stripes.fillColor = nil
        stripes.strokeColor = ink
        stripes.lineWidth = 3.2
        stripes.lineCap = .round
        stripes.lineJoin = .round

        let f = CGMutablePath()
        // 코와 입, 수염. 상태가 바뀌어도 이 기준점은 절대 이동하지 않는다.
        f.move(to: CGPoint(x: 52, y: 65)); f.addLine(to: CGPoint(x: 48, y: 69)); f.addLine(to: CGPoint(x: 52, y: 72)); f.addLine(to: CGPoint(x: 56, y: 69)); f.closeSubpath()
        f.move(to: CGPoint(x: 52, y: 72)); f.addLine(to: CGPoint(x: 52, y: 77))
        f.move(to: CGPoint(x: 52, y: 77)); f.addCurve(to: CGPoint(x: 45, y: 78), control1: CGPoint(x: 49, y: 80), control2: CGPoint(x: 46, y: 80))
        f.move(to: CGPoint(x: 52, y: 77)); f.addCurve(to: CGPoint(x: 59, y: 78), control1: CGPoint(x: 55, y: 80), control2: CGPoint(x: 58, y: 80))
        features.path = f
        features.fillColor = ink
        features.strokeColor = ink
        features.lineWidth = 2.4
        features.lineCap = .round

        sleepyEyes.fillColor = nil
        sleepyEyes.strokeColor = ink
        sleepyEyes.lineWidth = 3.4
        sleepyEyes.lineCap = .round

        let brows = CGMutablePath()
        brows.move(to: CGPoint(x: 35, y: 46)); brows.addLine(to: CGPoint(x: 46, y: 42))
        brows.move(to: CGPoint(x: 69, y: 46)); brows.addLine(to: CGPoint(x: 58, y: 42))
        angryBrows.path = brows
        angryBrows.fillColor = nil
        angryBrows.strokeColor = ink
        angryBrows.lineWidth = 3.5
        angryBrows.lineCap = .round
    }

    private func pupilPath(offset: CGPoint) -> CGPath {
        let p = CGMutablePath()
        p.addEllipse(in: CGRect(x: 38 + offset.x, y: 45 + offset.y, width: 7, height: 10))
        p.addEllipse(in: CGRect(x: 59 + offset.x, y: 45 + offset.y, width: 7, height: 10))
        return p
    }

    private func sleepyPath(closing: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let sag = 1.5 + closing * 3
        p.move(to: CGPoint(x: 35, y: 51)); p.addQuadCurve(to: CGPoint(x: 46, y: 51), control: CGPoint(x: 40.5, y: 51 + sag))
        p.move(to: CGPoint(x: 58, y: 51)); p.addQuadCurve(to: CGPoint(x: 69, y: 51), control: CGPoint(x: 63.5, y: 51 + sag))
        return p
    }
}
