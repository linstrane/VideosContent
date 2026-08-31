import AVFoundation
import CoreGraphics
import CoreImage
import Foundation

struct DuplicateMatch: Identifiable, Hashable {
    let id = UUID()
    let first: ScannedVideo
    let second: ScannedVideo
    let score: Double

    var scoreText: String {
        String(format: "%.0f%%", score * 100)
    }
}

struct ClipContainmentMatch: Identifiable, Hashable {
    let id = UUID()
    let clip: ScannedVideo
    let container: ScannedVideo
    let score: Double
    let startTime: Double

    var scoreText: String {
        String(format: "%.0f%%", score * 100)
    }

    var startTimeText: String {
        let hours = Int(startTime) / 3600
        let minutes = Int(startTime) / 60 % 60
        let seconds = Int(startTime) % 60
        return String(format: "%02i:%02i:%02i", hours, minutes, seconds)
    }
}

struct SimilarVideoAnalysis {
    let duplicates: [DuplicateMatch]
    let containedClips: [ClipContainmentMatch]
}

private struct FrameFingerprint: Hashable {
    let averageHash: UInt64
    let differenceHash: UInt64

    func distance(to other: FrameFingerprint) -> Int {
        (averageHash ^ other.averageHash).nonzeroBitCount + (differenceHash ^ other.differenceHash).nonzeroBitCount
    }
}

struct DuplicateDetector {
    private let ciContext = CIContext(options: nil)
    private let hashSize = 8
    private let fingerprintDimension = 32
    private let windowRadius = 2

    func detectSimilarVideos(in videos: [ScannedVideo], strictness: Double) async -> SimilarVideoAnalysis {
        guard videos.count > 1 else {
            return SimilarVideoAnalysis(duplicates: [], containedClips: [])
        }

        let profile = DetectionProfile(strictness: strictness)
        let fingerprints = await buildFingerprints(for: videos)
        let duplicates = detectDuplicates(in: videos, fingerprints: fingerprints, profile: profile)
        let containedClips = detectContainedClips(in: videos, fingerprints: fingerprints, profile: profile)

        return SimilarVideoAnalysis(
            duplicates: duplicates,
            containedClips: containedClips
        )
    }

    func detectSimilarVideos(
        for referenceVideo: ScannedVideo,
        in videos: [ScannedVideo],
        strictness: Double
    ) async -> SimilarVideoAnalysis {
        let candidateVideos = videos.filter { $0.id != referenceVideo.id }
        guard !candidateVideos.isEmpty else {
            return SimilarVideoAnalysis(duplicates: [], containedClips: [])
        }

        let profile = DetectionProfile(strictness: strictness)
        let allVideos = [referenceVideo] + candidateVideos
        let fingerprints = await buildFingerprints(for: allVideos)

        var duplicates: [DuplicateMatch] = []
        var containedClips: [ClipContainmentMatch] = []
        let referenceFingerprints = fingerprints[referenceVideo.id] ?? []

        for candidate in candidateVideos {
            let candidateFingerprints = fingerprints[candidate.id] ?? []
            let duplicateScore = duplicateScore(
                firstVideo: referenceVideo,
                secondVideo: candidate,
                firstFingerprints: referenceFingerprints,
                secondFingerprints: candidateFingerprints,
                profile: profile
            )

            if duplicateScore >= profile.duplicateThreshold {
                duplicates.append(
                    DuplicateMatch(
                        first: referenceVideo,
                        second: candidate,
                        score: duplicateScore
                    )
                )
            }

            if referenceVideo.duration < candidate.duration,
               let containment = containmentScore(
                clip: referenceVideo,
                container: candidate,
                clipFingerprints: referenceFingerprints,
                containerFingerprints: candidateFingerprints,
                profile: profile
               ) {
                containedClips.append(
                    ClipContainmentMatch(
                        clip: referenceVideo,
                        container: candidate,
                        score: containment.score,
                        startTime: containment.startTime
                    )
                )
            }

            if candidate.duration < referenceVideo.duration,
               let containment = containmentScore(
                clip: candidate,
                container: referenceVideo,
                clipFingerprints: candidateFingerprints,
                containerFingerprints: referenceFingerprints,
                profile: profile
               ) {
                containedClips.append(
                    ClipContainmentMatch(
                        clip: candidate,
                        container: referenceVideo,
                        score: containment.score,
                        startTime: containment.startTime
                    )
                )
            }
        }

        return SimilarVideoAnalysis(
            duplicates: duplicates.sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.second.name.localizedCaseInsensitiveCompare(rhs.second.name) == .orderedAscending
                }
                return lhs.score > rhs.score
            },
            containedClips: containedClips.sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.clip.name.localizedCaseInsensitiveCompare(rhs.clip.name) == .orderedAscending
                }
                return lhs.score > rhs.score
            }
        )
    }

    private func detectDuplicates(
        in videos: [ScannedVideo],
        fingerprints: [ScannedVideo.ID: [FrameFingerprint]],
        profile: DetectionProfile
    ) -> [DuplicateMatch] {
        var matches: [DuplicateMatch] = []

        for firstIndex in 0 ..< videos.count {
            for secondIndex in (firstIndex + 1) ..< videos.count {
                let first = videos[firstIndex]
                let second = videos[secondIndex]

                let firstFingerprints = fingerprints[first.id] ?? []
                let secondFingerprints = fingerprints[second.id] ?? []

                let score = duplicateScore(
                    firstVideo: first,
                    secondVideo: second,
                    firstFingerprints: firstFingerprints,
                    secondFingerprints: secondFingerprints,
                    profile: profile
                )

                if score >= profile.duplicateThreshold {
                    matches.append(
                        DuplicateMatch(
                            first: first,
                            second: second,
                            score: score
                        )
                    )
                }
            }
        }

        return matches.sorted { lhs, rhs in
            if lhs.score == rhs.score {
                return lhs.first.name.localizedCaseInsensitiveCompare(rhs.first.name) == .orderedAscending
            }
            return lhs.score > rhs.score
        }
    }

    private func detectContainedClips(
        in videos: [ScannedVideo],
        fingerprints: [ScannedVideo.ID: [FrameFingerprint]],
        profile: DetectionProfile
    ) -> [ClipContainmentMatch] {
        var matches: [ClipContainmentMatch] = []

        for clip in videos {
            for container in videos where clip.id != container.id {
                guard clip.duration < container.duration else {
                    continue
                }

                let clipFingerprints = fingerprints[clip.id] ?? []
                let containerFingerprints = fingerprints[container.id] ?? []

                guard let containment = containmentScore(
                    clip: clip,
                    container: container,
                    clipFingerprints: clipFingerprints,
                    containerFingerprints: containerFingerprints,
                    profile: profile
                ) else {
                    continue
                }

                matches.append(
                    ClipContainmentMatch(
                        clip: clip,
                        container: container,
                        score: containment.score,
                        startTime: containment.startTime
                    )
                )
            }
        }

        return matches.sorted { lhs, rhs in
            if lhs.score == rhs.score {
                return lhs.clip.name.localizedCaseInsensitiveCompare(rhs.clip.name) == .orderedAscending
            }
            return lhs.score > rhs.score
        }
    }

    private func duplicateScore(
        firstVideo: ScannedVideo,
        secondVideo: ScannedVideo,
        firstFingerprints: [FrameFingerprint],
        secondFingerprints: [FrameFingerprint],
        profile: DetectionProfile
    ) -> Double {
        guard !firstFingerprints.isEmpty, !secondFingerprints.isEmpty else {
            return 0
        }

        guard durationDifferenceRatio(firstVideo.duration, secondVideo.duration) <= profile.maximumRelativeDurationDifference else {
            return 0
        }

        let comparedCount = min(firstFingerprints.count, secondFingerprints.count)
        var matchCount = 0
        var totalDistance = 0

        for index in 0 ..< comparedCount {
            let bestDistance = bestDistanceNearIndex(
                index,
                firstFingerprints: firstFingerprints,
                secondFingerprints: secondFingerprints
            )

            totalDistance += bestDistance
            if bestDistance <= profile.maximumPerFrameDistance {
                matchCount += 1
            }
        }

        guard matchCount >= profile.minimumDuplicateMatches else {
            return 0
        }

        let averageDistance = Double(totalDistance) / Double(comparedCount)
        guard averageDistance <= Double(profile.maximumPerFrameDistance) else {
            return 0
        }

        return Double(matchCount) / Double(comparedCount)
    }

    private func containmentScore(
        clip: ScannedVideo,
        container: ScannedVideo,
        clipFingerprints: [FrameFingerprint],
        containerFingerprints: [FrameFingerprint],
        profile: DetectionProfile
    ) -> (score: Double, startTime: Double)? {
        guard !clipFingerprints.isEmpty, !containerFingerprints.isEmpty else {
            return nil
        }

        guard clipFingerprints.count <= containerFingerprints.count else {
            return nil
        }

        var bestScore = 0.0
        var bestOffset = 0

        for offset in 0 ... (containerFingerprints.count - clipFingerprints.count) {
            var matchCount = 0
            var totalDistance = 0

            for index in 0 ..< clipFingerprints.count {
                let distance = bestDistanceNearOffset(
                    clipIndex: index,
                    containerOffset: offset,
                    clipFingerprints: clipFingerprints,
                    containerFingerprints: containerFingerprints
                )

                totalDistance += distance
                if distance <= profile.maximumPerFrameDistance {
                    matchCount += 1
                }
            }

            guard matchCount >= profile.minimumContainmentMatches else {
                continue
            }

            let averageDistance = Double(totalDistance) / Double(clipFingerprints.count)
            guard averageDistance <= Double(profile.maximumPerFrameDistance) else {
                continue
            }

            let score = Double(matchCount) / Double(clipFingerprints.count)
            if score > bestScore {
                bestScore = score
                bestOffset = offset
            }
        }

        guard bestScore >= profile.containmentThreshold else {
            return nil
        }

        let sampleSpacing = max(container.duration - 0.5, 0.1) / Double(containerFingerprints.count + 1)
        let startTime = Double(bestOffset + 1) * sampleSpacing
        return (bestScore, startTime)
    }

    private func buildFingerprints(for videos: [ScannedVideo]) async -> [ScannedVideo.ID: [FrameFingerprint]] {
        await withTaskGroup(of: (ScannedVideo.ID, [FrameFingerprint]).self) { group in
            for video in videos {
                group.addTask {
                    (video.id, self.makeFingerprint(for: video))
                }
            }

            var fingerprintsByID: [ScannedVideo.ID: [FrameFingerprint]] = [:]
            for await (videoID, hashes) in group {
                fingerprintsByID[videoID] = hashes
            }
            return fingerprintsByID
        }
    }

    private func makeFingerprint(for video: ScannedVideo) -> [FrameFingerprint] {
        let asset = AVURLAsset(url: video.fileURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)

        let sampleTimes = makeSampleTimes(duration: max(video.duration, 0))
        var hashes: [FrameFingerprint] = []

        for time in sampleTimes {
            do {
                let cgImage = try generator.copyCGImage(at: time, actualTime: nil)
                if let fingerprint = frameFingerprint(for: cgImage) {
                    hashes.append(fingerprint)
                }
            } catch {
                continue
            }
        }

        return hashes
    }

    private func makeSampleTimes(duration: Double) -> [CMTime] {
        guard duration > 0 else {
            return [CMTime(seconds: 0, preferredTimescale: 600)]
        }

        let sampleCount = min(max(Int(duration / 6.0), 18), 48)
        let effectiveDuration = max(duration - 0.3, 0.1)

        return (0 ..< sampleCount).map { index in
            let progress = Double(index + 1) / Double(sampleCount + 1)
            return CMTime(seconds: progress * effectiveDuration, preferredTimescale: 600)
        }
    }

    private func frameFingerprint(for image: CGImage) -> FrameFingerprint? {
        let ciImage = CIImage(cgImage: image)
        guard let croppedImage = cropLetterboxing(from: ciImage),
              let grayscalePixels = grayscalePixels(for: croppedImage, dimension: fingerprintDimension) else {
            return nil
        }

        return FrameFingerprint(
            averageHash: averageHash(from: grayscalePixels),
            differenceHash: differenceHash(from: grayscalePixels, dimension: fingerprintDimension)
        )
    }

    private func cropLetterboxing(from image: CIImage) -> CIImage? {
        guard let pixels = grayscalePixels(for: image, dimension: fingerprintDimension) else {
            return nil
        }

        let rows = rowBrightnesses(from: pixels, dimension: fingerprintDimension)
        let columns = columnBrightnesses(from: pixels, dimension: fingerprintDimension)
        let threshold = 24

        let top = firstNonDarkIndex(in: rows, threshold: threshold)
        let bottom = lastNonDarkIndex(in: rows, threshold: threshold)
        let left = firstNonDarkIndex(in: columns, threshold: threshold)
        let right = lastNonDarkIndex(in: columns, threshold: threshold)

        guard top <= bottom, left <= right else {
            return image
        }

        let widthScale = image.extent.width / CGFloat(fingerprintDimension)
        let heightScale = image.extent.height / CGFloat(fingerprintDimension)
        let cropRect = CGRect(
            x: image.extent.minX + CGFloat(left) * widthScale,
            y: image.extent.minY + CGFloat(top) * heightScale,
            width: max(CGFloat(right - left + 1) * widthScale, 1),
            height: max(CGFloat(bottom - top + 1) * heightScale, 1)
        )

        return image.cropped(to: cropRect)
    }

    private func grayscalePixels(for image: CIImage, dimension: Int) -> [UInt8]? {
        let extent = CGRect(x: 0, y: 0, width: dimension, height: dimension)

        guard let filter = CIFilter(name: "CILanczosScaleTransform") else {
            return nil
        }

        filter.setValue(image, forKey: kCIInputImageKey)
        let scale = CGFloat(dimension) / max(image.extent.width, image.extent.height)
        filter.setValue(scale, forKey: kCIInputScaleKey)
        filter.setValue(1.0, forKey: kCIInputAspectRatioKey)

        guard let scaledImage = filter.outputImage?.cropped(to: extent),
              let grayFilter = CIFilter(name: "CIPhotoEffectMono") else {
            return nil
        }

        grayFilter.setValue(scaledImage, forKey: kCIInputImageKey)
        guard let grayscaleImage = grayFilter.outputImage else {
            return nil
        }

        var pixels = [UInt8](repeating: 0, count: dimension * dimension)
        ciContext.render(
            grayscaleImage,
            toBitmap: &pixels,
            rowBytes: dimension,
            bounds: extent,
            format: .L8,
            colorSpace: CGColorSpaceCreateDeviceGray()
        )

        return pixels
    }

    private func averageHash(from pixels: [UInt8]) -> UInt64 {
        let resized = downsample(pixels, from: fingerprintDimension, to: hashSize)
        let average = resized.reduce(0, { $0 + Int($1) }) / resized.count
        var hash: UInt64 = 0

        for (index, pixel) in resized.enumerated() where Int(pixel) >= average {
            hash |= UInt64(1) << UInt64(index)
        }

        return hash
    }

    private func differenceHash(from pixels: [UInt8], dimension: Int) -> UInt64 {
        let resized = downsample(pixels, from: dimension, to: hashSize + 1)
        var hash: UInt64 = 0
        var bitIndex: UInt64 = 0

        for row in 0 ..< hashSize {
            for column in 0 ..< hashSize {
                let left = resized[(row * (hashSize + 1)) + column]
                let right = resized[(row * (hashSize + 1)) + column + 1]
                if left >= right {
                    hash |= UInt64(1) << bitIndex
                }
                bitIndex += 1
            }
        }

        return hash
    }

    private func downsample(_ pixels: [UInt8], from sourceDimension: Int, to targetDimension: Int) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: targetDimension * targetDimension)

        for row in 0 ..< targetDimension {
            for column in 0 ..< targetDimension {
                let sourceX = min(Int(Double(column) / Double(targetDimension) * Double(sourceDimension)), sourceDimension - 1)
                let sourceY = min(Int(Double(row) / Double(targetDimension) * Double(sourceDimension)), sourceDimension - 1)
                output[(row * targetDimension) + column] = pixels[(sourceY * sourceDimension) + sourceX]
            }
        }

        return output
    }

    private func rowBrightnesses(from pixels: [UInt8], dimension: Int) -> [Int] {
        (0 ..< dimension).map { row in
            let start = row * dimension
            let end = start + dimension
            let slice = pixels[start ..< end]
            return slice.reduce(0, { $0 + Int($1) }) / dimension
        }
    }

    private func columnBrightnesses(from pixels: [UInt8], dimension: Int) -> [Int] {
        (0 ..< dimension).map { column in
            var total = 0
            for row in 0 ..< dimension {
                total += Int(pixels[(row * dimension) + column])
            }
            return total / dimension
        }
    }

    private func firstNonDarkIndex(in values: [Int], threshold: Int) -> Int {
        values.firstIndex(where: { $0 > threshold }) ?? 0
    }

    private func lastNonDarkIndex(in values: [Int], threshold: Int) -> Int {
        values.lastIndex(where: { $0 > threshold }) ?? (values.count - 1)
    }

    private func bestDistanceNearIndex(
        _ index: Int,
        firstFingerprints: [FrameFingerprint],
        secondFingerprints: [FrameFingerprint]
    ) -> Int {
        let candidateIndexes = stride(from: -windowRadius, through: windowRadius, by: 1)
            .map { index + $0 }
            .filter { $0 >= 0 && $0 < secondFingerprints.count }

        return candidateIndexes
            .map { candidateIndex in
                firstFingerprints[index].distance(to: secondFingerprints[candidateIndex])
            }
            .min() ?? Int.max
    }

    private func bestDistanceNearOffset(
        clipIndex: Int,
        containerOffset: Int,
        clipFingerprints: [FrameFingerprint],
        containerFingerprints: [FrameFingerprint]
    ) -> Int {
        let baseIndex = containerOffset + clipIndex
        let candidateIndexes = stride(from: -windowRadius, through: windowRadius, by: 1)
            .map { baseIndex + $0 }
            .filter { $0 >= 0 && $0 < containerFingerprints.count }

        return candidateIndexes
            .map { candidateIndex in
                clipFingerprints[clipIndex].distance(to: containerFingerprints[candidateIndex])
            }
            .min() ?? Int.max
    }

    private func durationDifferenceRatio(_ lhs: Double, _ rhs: Double) -> Double {
        let baseline = max(lhs, rhs, 1)
        return abs(lhs - rhs) / baseline
    }
}
private struct DetectionProfile {
    let duplicateThreshold: Double
    let containmentThreshold: Double
    let maximumRelativeDurationDifference: Double
    let maximumPerFrameDistance: Int
    let minimumDuplicateMatches: Int
    let minimumContainmentMatches: Int

    init(strictness: Double) {
        let clamped = min(max(strictness, 0), 1)
        duplicateThreshold = 0.80 + (0.18 * clamped)
        containmentThreshold = 0.72 + (0.20 * clamped)
        maximumRelativeDurationDifference = 0.10 - (0.07 * clamped)
        maximumPerFrameDistance = max(6, Int(round(16 - (6 * clamped))))
        minimumDuplicateMatches = 8 + Int(round(8 * clamped))
        minimumContainmentMatches = 6 + Int(round(8 * clamped))
    }
}
