import CoreGraphics
import Foundation
import Testing
import NovaCore

@Test func faceAlignmentRecoversASimilarityTransform() throws {
    let expected = CGAffineTransform(rotationAngle: 0.3).scaledBy(x: 0.4, y: 0.4).translatedBy(x: 30, y: -12)
    let source = [CGPoint(x: 100, y: 120), CGPoint(x: 190, y: 118), CGPoint(x: 145, y: 170), CGPoint(x: 110, y: 215), CGPoint(x: 182, y: 214)]
    let target = source.map { $0.applying(expected) }
    let found = try #require(FaceGeometry.similarity(from: source, to: target))
    for (s, t) in zip(source, target) {
        let mapped = s.applying(found)
        #expect(abs(mapped.x - t.x) < 1e-6 && abs(mapped.y - t.y) < 1e-6)
    }
    #expect(FaceGeometry.similarity(from: Array(repeating: .zero, count: 5), to: FaceGeometry.arcFaceTemplate) == nil)
    #expect(FaceGeometry.similarity(from: [.zero], to: [.zero]) == nil)
}

@Test func faceMatchNeedsCentroidAndBestPoseAboveThreshold() {
    let a: [Float] = [1, 0, 0, 0], b: [Float] = [0.96, 0.28, 0, 0], c: [Float] = [0.96, -0.28, 0, 0]
    let template = FaceTemplate(modelID: "test", embeddings: [a, b, c])
    #expect(template.isUsable)
    #expect(FaceMatcher.matches([2, 0, 0, 0], template: template, strictness: .strict))
    #expect(!FaceMatcher.matches([0, 1, 0, 0], template: template, strictness: .balanced))
    #expect(!FaceMatcher.matches([1, 0, 0], template: template, strictness: .balanced))      // wrong length
    #expect(!FaceMatcher.matches([.nan, 0, 0, 0], template: template, strictness: .balanced))
    let thin = FaceTemplate(modelID: "test", embeddings: [a, b])
    #expect(!thin.isUsable && !FaceMatcher.matches(a, template: thin, strictness: .balanced))
}

@Test func faceTemplateDropsBadVectorsAndKeepsTheNewest() {
    var vectors: [[Float]] = [[0, 0, 0], [.infinity, 1, 0]]
    for index in 0..<60 { vectors.append([Float(index + 1), 1, 0]) }
    let template = FaceTemplate(modelID: "m", embeddings: vectors)
    #expect(template.embeddings.count == FaceTemplate.maxEmbeddings)
    #expect(template.embeddings.allSatisfy { abs($0.reduce(0) { $0 + $1 * $1 } - 1) < 1e-4 })
}

private func frames(yaw: [Double], eyes: [Double]) -> FaceLiveness {
    var liveness = FaceLiveness()
    for (index, (y, e)) in zip(yaw, eyes).enumerated() {
        liveness.add(FaceFrame(time: Double(index) * 0.1, yaw: y, roll: 0, eyeOpenness: e))
    }
    return liveness
}

@Test func faceLivenessRejectsAStillPhoto() {
    let still = frames(yaw: Array(repeating: 0.01, count: 20), eyes: Array(repeating: 0.3, count: 20))
    #expect(!still.sawMotion(.balanced) && !still.sawBlink)
    #expect(!still.isLive(strictness: .balanced))
}

@Test func faceLivenessAcceptsABlinkOrNaturalMotion() {
    let blink = frames(yaw: Array(repeating: 0, count: 10), eyes: [0.3, 0.3, 0.31, 0.3, 0.1, 0.08, 0.3, 0.31, 0.3, 0.3])
    #expect(blink.sawBlink && !blink.sawMotion(.balanced))
    #expect(blink.isLive(strictness: .balanced) && !blink.isLive(strictness: .strict))
    let turn = frames(yaw: [0, 0.02, 0.04, 0.07, 0.09, 0.06], eyes: Array(repeating: 0.3, count: 6))
    #expect(turn.sawMotion(.strict) && turn.isLive(strictness: .balanced))
    let micro = frames(yaw: [0, 0.01, 0.02, 0.03, 0.02, 0.01], eyes: Array(repeating: 0.3, count: 6))
    #expect(micro.isLive(strictness: .balanced) && !micro.sawMotion(.strict))
    let both = frames(yaw: [0, 0.03, 0.06, 0.09, 0.05, 0.02, 0, 0, 0], eyes: [0.3, 0.3, 0.3, 0.09, 0.3, 0.3, 0.3, 0.3, 0.3])
    #expect(both.isLive(strictness: .strict))
}

@Test func faceLivenessForgetsFramesOutsideTheWindow() {
    var liveness = FaceLiveness()
    liveness.add(FaceFrame(time: 0, yaw: 0.5, roll: 0, eyeOpenness: 0.3))
    for index in 0..<8 { liveness.add(FaceFrame(time: 10 + Double(index) * 0.1, yaw: 0, roll: 0, eyeOpenness: 0.3)) }
    #expect(!liveness.sawMotion(.balanced))
}

@Test func enablingFaceUnlockOrLooseningItNeedsAuthentication() {
    let base = SecurityPreferences(lockEnabled: true)
    var face = base; face.faceUnlock = true
    #expect(NovaLockPolicy.changeNeedsAuthentication(from: base, to: face))
    #expect(!NovaLockPolicy.changeNeedsAuthentication(from: face, to: base))
    var strict = face; strict.faceStrictness = .strict
    #expect(!NovaLockPolicy.changeNeedsAuthentication(from: face, to: strict))
    #expect(NovaLockPolicy.changeNeedsAuthentication(from: strict, to: face))
    let decoded = try? JSONDecoder().decode(SecurityPreferences.self, from: Data(#"{"faceUnlock":true,"faceStrictness":"loose"}"#.utf8))
    #expect(decoded?.faceUnlock == true && decoded?.faceStrictness == .balanced)
}

@Test func estimatedPoseReadsFrontalTurnedAndTiltedFaces() throws {
    let frontal = [CGPoint(x: 40, y: 50), CGPoint(x: 80, y: 50), CGPoint(x: 60, y: 70), CGPoint(x: 45, y: 90), CGPoint(x: 75, y: 90)]
    let straight = try #require(FaceGeometry.estimatedPose(frontal))
    #expect(abs(straight.yaw) < 0.01 && abs(straight.roll) < 0.01)
    // Nose 8 px towards one eye on a 40 px eye line: offset 0.2 → yaw ≈ asin(0.2/0.6) ≈ 0.34 rad.
    var turned = frontal; turned[2].x += 8
    let side = try #require(FaceGeometry.estimatedPose(turned))
    #expect(abs(side.yaw - 0.34) < 0.01)
    // A head tilted 0.3 rad without turning keeps yaw near zero.
    let tilt = CGAffineTransform(rotationAngle: 0.3)
    let tilted = try #require(FaceGeometry.estimatedPose(frontal.map { $0.applying(tilt) }))
    #expect(abs(tilted.yaw) < 0.01 && abs(tilted.roll - 0.3) < 0.01)
    #expect(FaceGeometry.estimatedPose([CGPoint](repeating: .zero, count: 5)) == nil)
}
