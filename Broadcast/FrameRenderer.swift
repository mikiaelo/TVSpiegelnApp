import CoreImage
import CoreVideo
import ImageIO

/// Dreht das Bildschirmbild richtig herum und skaliert es (mit schwarzen Rändern)
/// in ein festes 16:9-Bild für den Fernseher.
final class FrameRenderer {
    let width: Int
    let height: Int
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    private let background: CIImage

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        background = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))

        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]
        let poolAttrs: [String: Any] = [kCVPixelBufferPoolMinimumBufferCountKey as String: 3]
        CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, attrs as CFDictionary, &pool)
    }

    func render(_ source: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> CVPixelBuffer? {
        guard let pool else { return nil }
        var image = CIImage(cvPixelBuffer: source)
        // ReplayKit meldet bei Querformat die Drehrichtung aus Sicht des Bildschirms;
        // zum Aufrichten muss in die Gegenrichtung gedreht werden (sonst steht das Bild auf dem Kopf).
        let upright: CGImagePropertyOrientation
        switch orientation {
        case .left: upright = .right
        case .right: upright = .left
        case .leftMirrored: upright = .rightMirrored
        case .rightMirrored: upright = .leftMirrored
        default: upright = orientation
        }
        if upright != .up { image = image.oriented(upright) }

        let extent = image.extent
        let scale = min(CGFloat(width) / extent.width, CGFloat(height) / extent.height)
        image = image.samplingLinear().transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let scaled = image.extent
        let dx = (CGFloat(width) - scaled.width) / 2 - scaled.origin.x
        let dy = (CGFloat(height) - scaled.height) / 2 - scaled.origin.y
        image = image.transformed(by: CGAffineTransform(translationX: dx.rounded(), y: dy.rounded()))
            .composited(over: background)

        var output: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &output) == kCVReturnSuccess,
              let output else { return nil }
        CVBufferSetAttachment(output, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)

        context.render(image, to: output,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return output
    }
}
