// SPDX-License-Identifier: GPL-3.0-only
// Copyright © 2026 Ryo (RyouDYFZ), RecognizeMe.
// Adapted for EdgePad 2026-12-29 from FaceAligner.swift and
// AntiSpoofCoreMLProvider.swift. Share Vision observations, require all
// five points, remove secondary detection and use scalar Rec.601.
import CoreImage
import Vision

enum FaceAligner {
    /// Standard InsightFace / ArcFace / AdaFace 5-point template in 112x112 top-left pixel coordinates.
    static let arcFaceTemplate112: [CGPoint] = [
        CGPoint(x: 38.2946, y: 51.6963), // left eye (viewer's left)
        CGPoint(x: 73.5318, y: 51.5014), // right eye (viewer's right)
        CGPoint(x: 56.0252, y: 71.7366), // nose tip
        CGPoint(x: 41.5493, y: 92.3655), // left mouth corner
        CGPoint(x: 70.7299, y: 92.2041), // right mouth corner
    ]

    static func extractFivePoints(
        from face: VNFaceObservation,
        imageWidth: Int,
        imageHeight: Int
    ) -> [CGPoint]? {
        guard let lm = face.landmarks, imageWidth > 0, imageHeight > 0 else { return nil }
        let box = face.boundingBox
        let imgW = Double(imageWidth)
        let imgH = Double(imageHeight)

        func toTopLeftPixel(_ normalizedInBox: CGPoint) -> CGPoint {
            let normX = Double(box.minX) + Double(normalizedInBox.x) * Double(box.width)
            let normYBottom = Double(box.minY) + Double(normalizedInBox.y) * Double(box.height)
            return CGPoint(x: normX * imgW, y: (1.0 - normYBottom) * imgH)
        }

        func centroid(of region: VNFaceLandmarkRegion2D?) -> CGPoint? {
            guard let region, region.pointCount > 0 else { return nil }
            let pts = region.normalizedPoints
            var sx = 0.0
            var sy = 0.0
            for p in pts {
                sx += Double(p.x)
                sy += Double(p.y)
            }
            let n = Double(pts.count)
            return toTopLeftPixel(CGPoint(x: sx / n, y: sy / n))
        }

        // Prefer pupil centers when available, falling back to eye contour centroids.
        guard let eyeA = centroid(of: lm.leftPupil) ?? centroid(of: lm.leftEye),
              let eyeB = centroid(of: lm.rightPupil) ?? centroid(of: lm.rightEye) else {
            return nil
        }
        // Order strictly as viewer's left eye (smaller x) and viewer's right eye (larger x).
        let leftEye = eyeA.x <= eyeB.x ? eyeA : eyeB
        let rightEye = eyeA.x <= eyeB.x ? eyeB : eyeA

        // Nose tip: prefer lowest / tip point of noseCrest, else centroid of nose region.
        let noseTip: CGPoint
        if let crest = lm.noseCrest, crest.pointCount > 0 {
            let pts = crest.normalizedPoints.map(toTopLeftPixel)
            noseTip = pts.max(by: { $0.y < $1.y }) ?? pts[pts.count - 1]
        } else if let noseCenter = centroid(of: lm.nose) {
            noseTip = noseCenter
        } else {
            return nil
        }

        // Mouth corners: leftmost and rightmost points of outerLips.
        guard let lips = lm.outerLips, lips.pointCount >= 4 else { return nil }
        let lipPts = lips.normalizedPoints.map(toTopLeftPixel)
        guard let leftMouth = lipPts.min(by: { $0.x < $1.x }),
              let rightMouth = lipPts.max(by: { $0.x < $1.x }) else {
            return nil
        }

        // Basic geometric sanity check (eyes separated horizontally, mouth below eyes).
        let interocular = hypot(rightEye.x - leftEye.x, rightEye.y - leftEye.y)
        guard interocular >= 6.0 else { return nil }
        let eyeMidY = (leftEye.y + rightEye.y) * 0.5
        let mouthMidY = (leftMouth.y + rightMouth.y) * 0.5
        guard mouthMidY > eyeMidY else { return nil }

        return [leftEye, rightEye, noseTip, leftMouth, rightMouth]
    }

    /// Solves the exact 2D similarity transform (`x' = a*x - b*y + tx`, `y' = b*x + a*y + ty`)
    /// minimizing `sum ||T(src_i) - dst_i||^2` (closed-form 2D Umeyama Procrustes).
    static func estimateSimilarityTransform(
        source: [CGPoint],
        destination: [CGPoint]
    ) -> CGAffineTransform? {
        guard source.count == destination.count, source.count >= 2 else { return nil }
        let n = Double(source.count)

        var srcMeanX = 0.0, srcMeanY = 0.0
        var dstMeanX = 0.0, dstMeanY = 0.0
        for i in 0..<source.count {
            srcMeanX += Double(source[i].x)
            srcMeanY += Double(source[i].y)
            dstMeanX += Double(destination[i].x)
            dstMeanY += Double(destination[i].y)
        }
        srcMeanX /= n; srcMeanY /= n
        dstMeanX /= n; dstMeanY /= n

        var denom = 0.0
        var numA = 0.0
        var numB = 0.0
        for i in 0..<source.count {
            let sx = Double(source[i].x) - srcMeanX
            let sy = Double(source[i].y) - srcMeanY
            let dx = Double(destination[i].x) - dstMeanX
            let dy = Double(destination[i].y) - dstMeanY
            denom += sx * sx + sy * sy
            numA += sx * dx + sy * dy
            numB += sx * dy - sy * dx
        }
        guard denom.isFinite, denom > 1e-6, numA.isFinite, numB.isFinite, hypot(numA, numB) > 1e-6 else { return nil }

        let a = numA / denom
        let b = numB / denom
        let tx = dstMeanX - (a * srcMeanX - b * srcMeanY)
        let ty = dstMeanY - (b * srcMeanX + a * srcMeanY)

        // CoreGraphics CGAffineTransform uses row-vector `[x y 1] * [a b; c d; tx ty]`:
        // x' = a*x + c*y + tx, y' = b*x + d*y + ty -> c = -b, d = a.
        return CGAffineTransform(a: a, b: b, c: -b, d: a, tx: tx, ty: ty)
    }
    static func aligned(_ image: CGImage, points: [CGPoint]) -> [UInt8]? {
        let side = 112
        let src = points.map { CGPoint(x: $0.x, y: CGFloat(image.height) - $0.y) }
        let dst = arcFaceTemplate112.map { CGPoint(x: $0.x, y: 112 - $0.y) }
        guard let transform = estimateSimilarityTransform(source: src, destination: dst) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side)
        let rendered = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side,
                                      bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.concatenate(transform)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return rendered ? pixels : nil
    }
}

enum AntiSpoofCropSpec {
    static let expansion: CGFloat = 2.00     // Locked Apple Vision -> CelebA deployment multiplier
    static let dyRatio: CGFloat = -0.15      // Shift center upward by 0.15 * bh to include forehead/hair
    static let targetSize: Int = 384         // CoreML `facecrop` input: Float32 [1, 1, 384, 384] in [0, 255]
    static let minFaceWidthPx: CGFloat = 60  // Reject tiny/far faces before anti-spoof inference

    /// Convert a Vision `VNFaceObservation.boundingBox` (normalized bottom-left) into a
    /// strictly in-bounds top-left pixel CGRect (zero padding) matching training & Mac OOD validation.
    static func cropRect(visionBoundingBox b: CGRect, imageWidth W: CGFloat, imageHeight H: CGFloat) -> CGRect? {
        let x = b.origin.x * W
        let y = (1.0 - b.origin.y - b.size.height) * H
        let bw = b.size.width * W
        let bh = b.size.height * H
        guard bw >= minFaceWidthPx, bh >= minFaceWidthPx else { return nil }

        let cx = x + bw * 0.5
        let cy = y + bh * (0.5 + dyRatio)
        let side = max(8.0, min(expansion * max(bw, bh), W, H))
        let x1 = min(max(0.0, cx - side * 0.5), W - side)
        let y1 = min(max(0.0, cy - side * 0.5), H - side)
        let ix1 = max(0, Int(x1.rounded()))
        let iy1 = max(0, Int(y1.rounded()))
        let ix2 = min(Int(W), Int((x1 + side).rounded()))
        let iy2 = min(Int(H), Int((y1 + side).rounded()))
        guard ix2 > ix1, iy2 > iy1 else { return nil }
        return CGRect(x: ix1, y: iy1, width: ix2 - ix1, height: iy2 - iy1)
    }
}

enum AntiSpoofCropExtractor {
    private static let srgbColorSpace: CGColorSpace =
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    static func extractGrayscaleCrop(
        from image: CGImage,
        cropRectTopLeft: CGRect,
        targetSideLength: Int = AntiSpoofCropSpec.targetSize
    ) -> [UInt8]? {
        guard targetSideLength > 0,
              cropRectTopLeft.width >= 1,
              cropRectTopLeft.height >= 1,
              let cropped = image.cropping(to: cropRectTopLeft) else {
            return nil
        }

        let side = targetSideLength
        let bytesPerRow = side * 4
        var rgbx = [UInt8](repeating: 0, count: side * bytesPerRow)

        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn: Bool = rgbx.withUnsafeMutableBytes { rawBuf in
            guard let ptr = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: side,
                      height: side,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: srgbColorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.interpolationQuality = .high
            ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        return rec601LumaScalar(rgbx: rgbx, side: side, bytesPerRow: bytesPerRow)
    }
    static func rec601LumaScalar(rgbx: [UInt8], side: Int, bytesPerRow: Int) -> [UInt8] {
        var gray = [UInt8](repeating: 0, count: side * side)
        rgbx.withUnsafeBufferPointer { (src: UnsafeBufferPointer<UInt8>) -> Void in
            gray.withUnsafeMutableBufferPointer { (dst: inout UnsafeMutableBufferPointer<UInt8>) -> Void in
                guard let s = src.baseAddress, let d = dst.baseAddress else { return }
                for y in 0..<side {
                    let rowStart = y * bytesPerRow
                    let dstRowStart = y * side
                    for x in 0..<side {
                        let srcIdx = rowStart + x * 4
                        let r = Int(s[srcIdx])
                        let g = Int(s[srcIdx + 1])
                        let b = Int(s[srcIdx + 2])
                        let red: Int = 9798 * r
                        let green: Int = 19235 * g
                        let blue: Int = 3735 * b
                        let weighted: Int = red + green + blue + 16384
                        let luma: UInt8 = UInt8(weighted >> 15)
                        d[dstRowStart + x] = luma
                    }
                }
            }
        }
        return gray
    }
}
