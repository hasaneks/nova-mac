import Foundation
import Testing
import NovaCore

// MARK: - Embedding gate

@Test func embeddingGateLimitsToEightPerSecond() {
    var gate = FaceEmbeddingGate()
    // A 30 fps camera with good frames: about 8 of 30 frames get an embedding.
    var admitted = 0
    for frame in 0..<30 where gate.admit(at: Double(frame) / 30, quality: 0.6) { admitted += 1 }
    #expect(admitted >= 7 && admitted <= 8)
    // A 15 fps camera settles at every second frame (7.5 Hz), not every third.
    var slow = FaceEmbeddingGate(), slowAdmitted = 0
    for frame in 0..<15 where slow.admit(at: Double(frame) / 15, quality: 0.6) { slowAdmitted += 1 }
    #expect(slowAdmitted == 8)
}

@Test func embeddingGateSkipsLowQualityFramesWithoutSpendingTheSlot() {
    var gate = FaceEmbeddingGate()
    #expect({ !gate.admit(at: 0, quality: 0.05) }())
    #expect(gate.lastEmbedding == nil)
    #expect({ !gate.admit(at: 0.01, quality: .nan) }())
    #expect(gate.isDue(at: 0.02))
    #expect({ gate.admit(at: 0.033, quality: FaceEmbeddingGate.minimumQuality) }())
    #expect(!gate.isDue(at: 0.066))
    #expect({ !gate.admit(at: 0.066, quality: 0.9) }())
    // A failed quality request falls back to the rate limit alone.
    #expect({ gate.admit(at: 0.2, quality: nil) }())
    // Enrolment admits the lower quality of a turned face.
    var enrol = FaceEmbeddingGate(minimumQuality: FaceEmbeddingGate.enrolmentQuality)
    #expect({ !enrol.admit(at: 0, quality: 0.1) }())
    #expect({ enrol.admit(at: 0, quality: 0.15) }())
}

// MARK: - Frame rate

@Test func frameRateDropsToFifteenWithAFaceAndRecovers() {
    var policy = FaceFrameRatePolicy()
    #expect({ policy.update(faceFound: false, at: 0) == FaceFrameRatePolicy.searching }())
    #expect({ policy.update(faceFound: false, at: 0.03) == nil }())
    #expect({ policy.update(faceFound: true, at: 0.5) == FaceFrameRatePolicy.tracking }())
    #expect({ policy.update(faceFound: true, at: 0.6) == nil }())
    // A brief miss keeps 15 fps; a second without a face returns to 30.
    #expect({ policy.update(faceFound: false, at: 1.2) == nil }())
    #expect({ policy.update(faceFound: false, at: 1.7) == FaceFrameRatePolicy.searching }())
    policy.reset()
    #expect(policy.current == nil)
    #expect({ policy.update(faceFound: true, at: 0) == FaceFrameRatePolicy.tracking }())
    // A camera configured at 30 fps before it starts needs no change on its first frame.
    var preset = FaceFrameRatePolicy(preset: FaceFrameRatePolicy.searching)
    #expect({ preset.update(faceFound: false, at: 0) == nil }())
    #expect({ preset.update(faceFound: true, at: 0.1) == FaceFrameRatePolicy.tracking }())
}

@Test func frameRateRespectsTheDeviceRanges() {
    let ranges: [ClosedRange<Double>] = [1...30]
    #expect(FaceFrameRatePolicy.supported(15, in: ranges)?.rate == 15)
    #expect(FaceFrameRatePolicy.supported(60, in: ranges)?.rate == 30)
    // Fixed-rate formats: pick the closest offered.
    let fixed: [ClosedRange<Double>] = [24...24, 30...30]
    #expect(FaceFrameRatePolicy.supported(15, in: fixed)?.rate == 24)
    #expect(FaceFrameRatePolicy.supported(29, in: fixed).map { $0.rate == 30 && $0.range == 1 } == true)
    #expect(FaceFrameRatePolicy.supported(30, in: []) == nil)
}

// MARK: - Change filter

@Test func changeFilterPassesOnlyChanges() {
    var filter = FaceChangeFilter<FaceScanUpdate>()
    let scanning = FaceScanUpdate(hint: .scanning)
    #expect({ filter.pass(scanning) }())
    #expect({ !filter.pass(scanning) }())
    #expect({ filter.pass(FaceScanUpdate(hint: .closer)) }())
    #expect({ filter.pass(scanning) }())
    #expect({ filter.pass(FaceScanUpdate(hint: .scanning, finished: true)) }())
}

// MARK: - Verification and enrolment

private func face(_ time: Double, yaw: Double = 0, eyes: Double = 0.3, embedding: [Float]? = nil) -> FaceSample {
    FaceSample(faceCount: 1, frame: FaceFrame(time: time, yaw: yaw, roll: 0, eyeOpenness: eyes), embedding: embedding, hasPoints: true)
}

@Test func verificationNeedsTwoMatchesAndLiveness() throws {
    let template = FaceTemplate(modelID: "m", embeddings: [[1, 0, 0, 0], [0.96, 0.28, 0, 0], [0.96, -0.28, 0, 0]])
    var check = try #require(FaceVerification(template: template, strictness: .balanced))
    #expect({ check.add(FaceSample(faceCount: 0)) == FaceScanUpdate(hint: .lookStraight) }())
    // Two matching embeddings on a perfectly still face: not live yet.
    #expect({ !check.add(face(0.1, embedding: [1, 0, 0, 0])).finished }())
    #expect({ !check.add(face(0.2, embedding: [1, 0.01, 0, 0])).finished }())
    #expect(check.matches == 2 && !check.matched)
    // Natural micro-motion makes it live.
    _ = check.add(face(0.3, yaw: 0.02))
    let update = check.add(face(0.4, yaw: 0.05))
    #expect(update.finished && update.hint == .scanning)
    #expect(check.firstFace == 0.1 && check.firstEmbedding == 0.1 && check.matchedAt == 0.4)
    // A stranger never matches.
    var other = try #require(FaceVerification(template: template, strictness: .balanced))
    for step in 0..<10 { _ = other.add(face(Double(step) * 0.1, yaw: Double(step) * 0.02, embedding: [0, 1, 0, 0])) }
    #expect(!other.matched && other.matches == 0)
    #expect(FaceVerification(template: FaceTemplate(modelID: "m", embeddings: [[1, 0]]), strictness: .strict) == nil)
}

@Test func templateIndexScoresLikeTheMatcher() throws {
    let template = FaceTemplate(modelID: "m", embeddings: [[1, 0, 0, 0], [0.96, 0.28, 0, 0], [0.96, -0.28, 0, 0]])
    let index = try #require(FaceTemplateIndex(template))
    let probe: [Float] = [0.9, 0.1, 0.2, 0]
    let score = try #require(index.score(probe))
    let center = try #require(FaceMatcher.centroid(template.embeddings))
    let normalized = try #require(FaceMatcher.normalized(probe))
    #expect(abs(score.centroid - FaceMatcher.cosine(normalized, center)) < 1e-6)
    #expect(abs(score.best - template.embeddings.map { FaceMatcher.cosine(normalized, $0) }.max()!) < 1e-6)
    #expect(index.score([1, 0, 0]) == nil)
}

@Test func enrolmentWalksThroughThreePoses() {
    var enrolment = FaceEnrolment()
    let vector: [Float] = [1, 0, 0, 0]
    #expect({ enrolment.add(FaceSample(faceCount: 2)).hint == .oneFace }())
    var time = 0.0
    func next(_ yaw: Double) -> FaceScanUpdate { time += 0.1; return enrolment.add(face(time, yaw: yaw, embedding: vector)) }
    for _ in 0..<4 { _ = next(0) }
    #expect(next(0).hint == .turnSide)
    // The first turn picks the side; the opposite turn is ignored until it is done.
    for _ in 0..<3 { _ = next(-0.3) }
    #expect(next(0.3).hint == .turnSide)
    let turned = next(-0.3)
    #expect(turned.hint == .turnOtherSide && abs((turned.progress ?? 0) - 8.0 / 12) < 1e-9)
    // A required hint keeps the progress already made.
    #expect({ enrolment.add(FaceSample(faceCount: 1, tooFar: true)) == FaceScanUpdate(hint: .closer, progress: 8.0 / 12) }())
    for _ in 0..<3 { _ = next(0.3) }
    let done = next(0.3)
    #expect(done.finished && done.progress == 1)
    #expect(enrolment.acceptedEmbeddings?.count == 12)
}

@Test func enrolmentDropsDisagreeingPosesAndAsksForOneFace() {
    var enrolment = FaceEnrolment()
    var time = 0.0
    var last = FaceScanUpdate(hint: .lookStraight)
    func add(_ yaw: Double, _ vector: [Float]) { time += 0.1; last = enrolment.add(face(time, yaw: yaw, embedding: vector)) }
    for _ in 0..<4 { add(0, [1, 0, 0, 0]) }
    for _ in 0..<4 { add(-0.3, [1, 0, 0, 0]) }
    // The other side belongs to someone else entirely: never counted, and the hint says why.
    for _ in 0..<6 { add(0.3, [-1, 0, 0, 0]) }
    #expect(!enrolment.isComplete && enrolment.sideB.isEmpty)
    #expect(enrolment.disagreed == 6 && last.hint == .oneFace && abs((last.progress ?? 0) - 8.0 / 12) < 1e-9)
    // The owner turning back finishes the enrolment with agreeing embeddings only.
    for _ in 0..<4 { add(0.3, [0.9, 0.44, 0, 0]) }
    #expect(last.finished)
    #expect(enrolment.acceptedEmbeddings?.count == 12)
}

@Test func enrolmentReplacesAStraightOutlier() {
    var enrolment = FaceEnrolment()
    var time = 0.0
    func add(_ yaw: Double, _ vector: [Float]) -> FaceScanUpdate { time += 0.1; return enrolment.add(face(time, yaw: yaw, embedding: vector)) }
    for _ in 0..<3 { _ = add(0, [1, 0, 0, 0]) }
    // A blurred or passing face in the fourth slot is dropped; the pose stays open until a good one arrives.
    #expect(add(0, [0, 1, 0, 0]).hint == .lookStraight)
    #expect(enrolment.straight.count == 3 && enrolment.disagreed == 1)
    #expect(add(0, [1, 0.05, 0, 0]).hint == .turnSide)
    #expect(enrolment.straight.count == 4)
}

@Test func enrolmentKeepsOnlyOnePersonWhenTwoTakeTurns() {
    var enrolment = FaceEnrolment()
    var time = 0.0
    let owner: [Float] = [1, 0, 0, 0], other: [Float] = [0, 1, 0, 0]
    // Two people take turns in front of the camera through every pose.
    for yaw in [0.0, -0.3, 0.3] {
        for step in 0..<12 {
            time += 0.1
            _ = enrolment.add(face(time, yaw: yaw, embedding: step.isMultiple(of: 2) ? owner : other))
        }
    }
    #expect(enrolment.isComplete)
    #expect(enrolment.acceptedEmbeddings?.allSatisfy { $0 == owner } == true)
    #expect(enrolment.disagreed > 0)
}

@Test func enrolmentIgnoresExtremeTurnsAndCountsQuality() {
    var enrolment = FaceEnrolment()
    var time = 0.0
    for _ in 0..<4 { time += 0.1; _ = enrolment.add(face(time, embedding: [1, 0, 0, 0])) }
    // Beyond the side range the face is too turned to measure well.
    for _ in 0..<4 { time += 0.1; _ = enrolment.add(face(time, yaw: 0.9, embedding: [1, 0, 0, 0])) }
    #expect(enrolment.sideA.isEmpty)
    var low = face(time + 0.1, yaw: 0.3)
    low.quality = 0.05
    _ = enrolment.add(low)
    #expect(enrolment.lowQuality == 1 && enrolment.medianQuality == 0.05 && enrolment.firstEmbedding == 0.1)
}

// MARK: - Model output

@Test func halfFloatOutputWidensExactly() {
    // 1, -2, 0.5, 65504 (largest half), smallest subnormal, -0, +inf.
    let bits: [UInt16] = [0x3C00, 0xC000, 0x3800, 0x7BFF, 0x0001, 0x8000, 0x7C00]
    let floats = bits.withUnsafeBytes { FaceVectorConversion.floats(fromHalfBits: $0) }
    #expect(floats.count == bits.count)
    #expect(Array(floats[0..<4]) == [1, -2, 0.5, 65504])
    #expect(floats[4] == Float(sign: .plus, exponent: -24, significand: 1))
    #expect(floats[5] == 0 && floats[5].sign == .minus)
    #expect(floats[6] == .infinity)
    // A 512-wide embedding round-trips through the matcher's normalisation.
    let wide = [UInt16](repeating: 0x3C00, count: 512)
    let vector = wide.withUnsafeBytes { FaceVectorConversion.floats(fromHalfBits: $0) }
    #expect(vector.count == 512 && FaceMatcher.normalized(vector) != nil)
    #expect([UInt16]().withUnsafeBytes { FaceVectorConversion.floats(fromHalfBits: $0) }.isEmpty)
}

@Test func multiArrayContiguityIsRowMajor() {
    #expect(FaceVectorConversion.isContiguous(shape: [512], strides: [1]))
    #expect(FaceVectorConversion.isContiguous(shape: [1, 512], strides: [512, 1]))
    #expect(FaceVectorConversion.isContiguous(shape: [1, 512], strides: [1024, 1]))   // a size-1 axis may have any stride
    #expect(!FaceVectorConversion.isContiguous(shape: [1, 512], strides: [512, 2]))
    #expect(!FaceVectorConversion.isContiguous(shape: [2, 512], strides: [520, 1]))     // padded rows
    #expect(!FaceVectorConversion.isContiguous(shape: [], strides: []))
}

// MARK: - Owner check race

@Test func ownerRaceFirstSuccessWins() {
    var race = OwnerCheckRace(face: true, system: true)
    #expect({ race.record(.face, success: true) == .granted(.face) }())
    // The cancelled prompt reporting back afterwards changes nothing.
    #expect({ race.record(.system, success: false, userEnded: true) == .granted(.face) }())

    var touch = OwnerCheckRace(face: true, system: true)
    #expect({ touch.record(.system, success: true) == .granted(.system) }())
    #expect({ touch.record(.face, success: true) == .granted(.system) }())
}

@Test func ownerRaceWaitsForTheSystemPromptAfterAFaceMiss() {
    var race = OwnerCheckRace(face: true, system: true)
    #expect({ race.record(.face, success: false) == .waiting }())
    #expect({ race.record(.system, success: true) == .granted(.system) }())

    var failed = OwnerCheckRace(face: true, system: true)
    // Too many wrong fingers: the face may still win.
    #expect({ failed.record(.system, success: false) == .waiting }())
    #expect({ failed.record(.face, success: false) == .denied }())
}

@Test func ownerRaceEndsWhenTheUserCancelsThePrompt() {
    var race = OwnerCheckRace(face: true, system: true)
    #expect({ race.record(.system, success: false, userEnded: true) == .denied }())
    #expect({ race.record(.face, success: true) == .denied }())

    var faceOnly = OwnerCheckRace(face: true, system: false)
    #expect({ faceOnly.record(.system, success: true) == .waiting }())   // never started, ignored
    #expect({ faceOnly.record(.face, success: false) == .denied }())
    #expect(OwnerCheckRace(face: false, system: false).decision == .denied)

    var relocked = OwnerCheckRace(face: true, system: true)
    relocked.abandon()
    #expect({ relocked.record(.face, success: true) == .denied }())
}

// MARK: - Model distribution

private let pinned = String(repeating: "ab", count: 32)

@Test func modelSourceNeedsHTTPSAndAValidDigest() {
    #expect(FaceModelSource(url: "", sha256: "", pinnedSHA256: pinned) == nil)
    #expect(FaceModelSource(url: nil, sha256: nil, pinnedSHA256: pinned) == nil)
    #expect(FaceModelSource(url: "http://example.com/m.zip", sha256: "", pinnedSHA256: pinned) == nil)
    #expect(FaceModelSource(url: "https://example.com/m.zip", sha256: "xyz", pinnedSHA256: pinned) == nil)
    let fallback = FaceModelSource(url: " https://example.com/m.zip ", sha256: "", pinnedSHA256: pinned)
    #expect(fallback?.sha256 == pinned && fallback?.url.host == "example.com")
    let given = String(repeating: "C", count: 64)
    #expect(FaceModelSource(url: "https://example.com/m.zip", sha256: given, pinnedSHA256: pinned)?.sha256 == given.lowercased())
    #expect(FaceModelSource.matches(pinned.uppercased(), expected: pinned))
    #expect(!FaceModelSource.matches("ab", expected: "ab"))
}

@Test func modelMachineRunsDownloadVerifyInstall() {
    var machine = FaceModelMachine()
    #expect({ machine.handle(.refreshed(installed: false, sourceAvailable: false)) && machine.phase == .unavailable }())
    #expect({ !machine.handle(.startDownload) }())
    machine.handle(.refreshed(installed: false, sourceAvailable: true))
    #expect(machine.phase == .missing)
    #expect({ machine.handle(.startDownload) && machine.phase == .downloading(0) }())
    #expect({ !machine.handle(.startDownload) }())                      // double tap
    #expect({ machine.handle(.progress(0.4)) && machine.phase == .downloading(0.4) }())
    #expect({ !machine.handle(.progress(0.4)) }())
    machine.handle(.progress(7))
    #expect(machine.phase == .downloading(1))
    #expect({ !machine.handle(.installed) }())                          // out of order
    #expect({ !machine.handle(.refreshed(installed: true, sourceAvailable: true)) }())  // busy
    #expect({ machine.handle(.downloaded) && machine.phase == .verifying }())
    #expect({ !machine.handle(.progress(0.5)) }())                      // late progress report
    #expect({ machine.handle(.verified) && machine.phase == .installing }())
    #expect({ machine.handle(.installed) && machine.phase == .ready }())
    #expect({ machine.handle(.removed(sourceAvailable: true)) && machine.phase == .missing }())
}

@Test func modelMachineFailsCancelsAndRetries() {
    var machine = FaceModelMachine(phase: .missing)
    machine.handle(.startDownload)
    #expect({ machine.handle(.cancelled) && machine.phase == .missing }())
    machine.handle(.startDownload)
    machine.handle(.downloaded)
    #expect({ machine.handle(.failed(.checksum)) && machine.phase == .failed(.checksum) }())
    // A refresh keeps the failure on screen; a retry starts over.
    #expect({ !machine.handle(.refreshed(installed: false, sourceAvailable: true)) }())
    #expect({ machine.handle(.startDownload) && machine.phase == .downloading(0) }())
    #expect({ machine.handle(.removed(sourceAvailable: false)) && machine.phase == .unavailable }())
    #expect({ !machine.handle(.failed(.network)) }())                   // nothing running
    // A local (debug) install verifies the same way.
    var local = FaceModelMachine(phase: .unavailable)
    #expect({ local.handle(.installLocal) && local.phase == .verifying }())
    #expect({ local.handle(.failed(.unpack)) && local.phase == .failed(.unpack) }())
}

@Test func modelRetryPolicyRetriesOnlyTransientFailures() {
    #expect(FaceModelRetryPolicy.delay(afterAttempt: 0, urlErrorCode: URLError.timedOut.rawValue, httpStatus: nil) == 1)
    #expect(FaceModelRetryPolicy.delay(afterAttempt: 1, urlErrorCode: nil, httpStatus: 503) == 3)
    #expect(FaceModelRetryPolicy.delay(afterAttempt: 2, urlErrorCode: URLError.timedOut.rawValue, httpStatus: nil) == nil)
    #expect(FaceModelRetryPolicy.delay(afterAttempt: 0, urlErrorCode: nil, httpStatus: 404) == nil)
    #expect(FaceModelRetryPolicy.delay(afterAttempt: 0, urlErrorCode: URLError.cancelled.rawValue, httpStatus: nil) == nil)
    #expect(FaceModelRetryPolicy.delay(afterAttempt: 0, urlErrorCode: nil, httpStatus: nil) == nil)
}
