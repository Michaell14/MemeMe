import MemeMeCore
import SwiftUI

extension MascotFace: VectorArithmetic {}

/// The app icon's "M", alive: the white blob with a face that can be any `MascotFace`. Changes animate like any other
/// view's, so `withAnimation` (or `.animation`) moves its eyes, brows and mouth.
struct MascotView: View, Animatable {
    var face: MascotFace
    var fill: Color = .white
    var ink: Color = Theme.mascotInk

    var animatableData: MascotFace {
        get { face }
        set { face = newValue }
    }

    /// Width over height of the blob.
    static let aspectRatio: CGFloat = 650 / 436

    var body: some View {
        let face = self.face, color = fill, ink = self.ink
        Canvas { context, size in
            // The icon's own coordinates (Resources/AppIcon/AppIcon.svg), from the blob's top-left corner.
            let scale = min(size.width / 650, size.height / 436)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -92, y: -80)
            context.fill(MascotArt.blob, with: .color(color))
            MascotArt.drawFace(face, ink: ink, in: context)
        }
        .aspectRatio(MascotView.aspectRatio, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The mascot on its own: it blinks now and then, and floats a little unless Reduce Motion is on.
struct LivingMascot: View {
    var face: MascotFace
    var floats = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBlinking = false
    @State private var isUp = false

    var body: some View {
        MascotView(face: shown)
            .offset(y: isUp ? -5 : 0)
            .onChange(of: floats && !reduceMotion, initial: true) { _, isFloating in
                // Going back down with an animation of its own is what ends the repeating one.
                withAnimation(isFloating ? .easeInOut(duration: 1.7).repeatForever(autoreverses: true) : .easeOut(duration: 0.25)) {
                    isUp = isFloating
                }
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64.random(in: 2_200_000_000...5_000_000_000))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeIn(duration: 0.06)) { isBlinking = true }
                    try? await Task.sleep(nanoseconds: 110_000_000)
                    withAnimation(.easeOut(duration: 0.1)) { isBlinking = false }
                }
            }
    }

    private var shown: MascotFace {
        guard isBlinking else { return face }
        var shut = face
        shut.leftEye = min(shut.leftEye, 0.26)
        shut.rightEye = min(shut.rightEye, 0.26)
        return shut
    }
}

/// How the mascot is drawn, in the app icon's coordinates.
private enum MascotArt {
    static let leftEye = CGPoint(x: 305, y: 329)
    static let rightEye = CGPoint(x: 531, y: 328)
    static let mouth = CGPoint(x: 418, y: 392)
    static let tongueColor = Color(.sRGB, red: 1, green: 0.44, blue: 0.42, opacity: 1)

    static func drawFace(_ face: MascotFace, ink: Color, in context: GraphicsContext) {
        var context = context
        // Looking somewhere moves the whole face a little, the eyes the most.
        context.translateBy(x: face.gazeX * 12, y: face.gazeY * 9)
        let lookX = face.gazeX * 26, lookY = face.gazeY * 24
        drawEye(at: CGPoint(x: leftEye.x + lookX, y: leftEye.y + lookY), open: face.leftEye, ink: ink, in: context)
        drawEye(at: CGPoint(x: rightEye.x + lookX, y: rightEye.y + lookY), open: face.rightEye, ink: ink, in: context)
        drawBrow(over: leftEye, raise: face.leftBrow, inward: 1, ink: ink, in: context)
        drawBrow(over: rightEye, raise: face.rightBrow, inward: -1, ink: ink, in: context)
        drawMouth(face, ink: ink, in: context)
    }

    /// The icon's round eye, squashed as it shuts; shut, a happy little arc.
    private static func drawEye(at center: CGPoint, open: Double, ink: Color, in context: GraphicsContext) {
        guard open > 0.24 else {
            var arc = Path()
            arc.move(to: CGPoint(x: center.x - 34, y: center.y + 8))
            arc.addQuadCurve(to: CGPoint(x: center.x + 34, y: center.y + 8), control: CGPoint(x: center.x, y: center.y - 26))
            context.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: 20, lineCap: .round))
            return
        }
        let width: CGFloat = 33 * (1 + (CGFloat(open) - 1) * 0.3)
        let height: CGFloat = 33 * CGFloat(open)
        context.fill(Path(ellipseIn: CGRect(x: center.x - width, y: center.y - height, width: width * 2, height: height * 2)),
                     with: .color(ink))
    }

    /// Fades in with how far it is from rest: the icon has none. A frown drops its inner end.
    private static func drawBrow(over eye: CGPoint, raise: Double, inward: CGFloat, ink: Color, in context: GraphicsContext) {
        let strength = min(1, abs(raise) * 1.6)
        guard strength > 0.02 else { return }
        let lift = CGFloat(max(0, raise))
        let y: CGFloat = eye.y - 62 - lift * 14
        let slant: CGFloat = 20 * CGFloat(max(0, -raise))
        var brow = Path()
        brow.move(to: CGPoint(x: eye.x - inward * 32, y: y - slant * 0.4))
        brow.addQuadCurve(to: CGPoint(x: eye.x + inward * 32, y: y + slant),
                          control: CGPoint(x: eye.x, y: y - lift * 22))
        context.stroke(brow, with: .color(ink.opacity(strength)), style: StrokeStyle(lineWidth: 17, lineCap: .round))
    }

    /// One outline for every mouth: closed, its lips meet in the icon's smile (or a frown); open, the lower one drops.
    private static func drawMouth(_ face: MascotFace, ink: Color, in context: GraphicsContext) {
        let open: CGFloat = min(1, max(0, CGFloat(face.mouthOpen)))
        let half: CGFloat = 54 * CGFloat(face.mouthWidth)
        let smile = CGFloat(face.smile), tongue = CGFloat(face.tongue)
        let frownDrop: CGFloat = 26 * max(0, -smile)
        let y: CGFloat = mouth.y + frownDrop - open * 14
        let left = CGPoint(x: mouth.x - half, y: y), right = CGPoint(x: mouth.x + half, y: y)
        let bend: CGFloat = 58 * smile
        // As cubic curves: 2/3 of a quadratic's bend; an open mouth's sides go straight down, so it rounds out.
        let flattened: CGFloat = 1 - 0.7 * min(1, open * 2)
        let upper: CGFloat = (bend * flattened - open * 42) * 2 / 3
        let lower: CGFloat = (bend + open * 128) * 2 / 3
        let pinch: CGFloat = half * 2 / 3 * (1 - open)
        var path = Path()
        path.move(to: left)
        path.addCurve(to: right, control1: CGPoint(x: left.x + pinch, y: y + upper),
                      control2: CGPoint(x: right.x - pinch, y: y + upper))
        path.addCurve(to: left, control1: CGPoint(x: right.x - pinch, y: y + lower),
                      control2: CGPoint(x: left.x + pinch, y: y + lower))
        path.closeSubpath()
        context.fill(path, with: .color(ink))
        context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 30, lineCap: .round, lineJoin: .round))

        let bottom: CGFloat = y + lower * 0.75
        if open > 0.3, tongue < 0.5 {
            // The tongue at the bottom of an open mouth.
            var inside = context
            inside.clip(to: path)
            inside.opacity = min(1, (open - 0.3) * 5)
            inside.fill(Path(ellipseIn: CGRect(x: mouth.x - half * 0.6, y: bottom - 22, width: half * 1.2, height: 56)),
                        with: .color(tongueColor))
        }
        if tongue > 0.02 {
            let top: CGFloat = y + lower * 0.3
            let length: CGFloat = 24 + 54 * tongue
            context.fill(Path(roundedRect: CGRect(x: mouth.x - 25, y: top, width: 50, height: length), cornerRadius: 25),
                         with: .color(tongueColor))
            var crease = Path()
            crease.move(to: CGPoint(x: mouth.x, y: top + 12))
            crease.addLine(to: CGPoint(x: mouth.x, y: top + length * 0.55))
            context.stroke(crease, with: .color(ink.opacity(0.28)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
        }
    }

    /// The M: three points a curve (two controls, then its end).
    static let blob: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 440.7, y: 510))
        for i in stride(from: 0, to: curves.count, by: 6) {
            path.addCurve(to: CGPoint(x: curves[i + 4], y: curves[i + 5]),
                          control1: CGPoint(x: curves[i], y: curves[i + 1]),
                          control2: CGPoint(x: curves[i + 2], y: curves[i + 3]))
        }
        path.closeSubpath()
        return path
    }()

    private static let curves: [CGFloat] = [
        457.3, 507.2, 474, 500.9, 492, 490.7,
        505.8, 482.9, 516.7, 473.6, 534.2, 454.8,
        546.4, 441.7, 551.4, 438.6, 561, 438.6,
        569.7, 438.5, 574.7, 441.6, 584.2, 452.6,
        596, 466.4, 603, 472.4, 614.5, 478.1,
        635.8, 488.7, 662.5, 489.9, 683.9, 481,
        704.9, 472.4, 724.2, 451.4, 730.9, 430,
        738.7, 404.7, 737.4, 390.4, 717, 283.5,
        711.9, 256.7, 703.1, 208, 698.4, 179.7,
        695.2, 160.5, 692.3, 151.5, 685.9, 141,
        679.8, 131, 663.5, 114.3, 654.8, 109.2,
        631.2, 95.3, 596.3, 94.3, 569.5, 106.9,
        555.9, 113.2, 557.1, 112.3, 507, 158.5,
        498.9, 166, 487, 177.2, 471.5, 192,
        453.6, 209.1, 443.3, 213.2, 431.3, 208,
        423.2, 204.6, 420.8, 201.4, 398, 165,
        363.2, 109.3, 359.1, 104.5, 337.2, 93.8,
        320, 85.5, 305, 83.4, 285.9, 86.6,
        260.4, 90.9, 241.9, 101.8, 226.5, 121.5,
        219.2, 130.8, 186.2, 196.2, 124.7, 323,
        108, 357.4, 106.3, 361.2, 104.2, 367.5,
        95.6, 393, 97.8, 423.5, 109.7, 444,
        115.3, 453.6, 131.6, 469.7, 141, 474.9,
        161.5, 486.2, 186.5, 488.5, 209.2, 481.4,
        222, 477.3, 229.9, 472, 245.5, 456.9,
        258.3, 444.6, 260.1, 443.1, 266, 441.2,
        279.8, 436.5, 288.7, 439.2, 299, 451.1,
        330.5, 487.4, 358.3, 504.8, 393, 510.1,
        409, 512.5, 426.1, 512.5, 440.7, 510,
    ]
}
