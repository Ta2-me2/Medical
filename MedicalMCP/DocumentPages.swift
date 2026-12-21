import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Pages of an original as pictures a model can read.
///
/// PDF pages are drawn with Core Graphics; photos and scans are scaled with
/// Image I/O, turned upright by their EXIF orientation. Every page comes out
/// as a JPEG no larger than `maxPixels` on its long side: large enough to read
/// small print on a lab form, small enough that a few pages fit in one reply.
/// Nothing is written to disk.
enum DocumentPages {

    /// About what vision models look at anyway; more is sent and then thrown
    /// away by the client.
    static let defaultMaxPixels = 1568
    static let maxPixelsRange = 512...2400

    struct Page {
        var number: Int
        var jpeg: Data
        var width: Int
        var height: Int
        /// The PDF's own text on this page, when it has a text layer.
        var text: String?
    }

    enum Failure: Error, CustomStringConvertible {
        case unreadable
        case notAPicture

        var description: String {
            switch self {
            case .unreadable: "The file could not be opened."
            case .notAPicture: "This kind of file has no pages to show."
            }
        }
    }

    /// How many pages the file has, counted from the file itself.
    static func pageCount(of url: URL, kind: StoredDocument.Kind) -> Int? {
        if isPDF(url, kind: kind) {
            return CGPDFDocument(url as CFURL)?.numberOfPages
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        return count > 0 ? count : nil
    }

    /// The pages asked for, in order. Pages past the end are skipped.
    static func render(
        _ url: URL,
        kind: StoredDocument.Kind,
        pages numbers: [Int],
        maxPixels: Int = defaultMaxPixels,
        textLimit: Int = 6000
    ) throws -> [Page] {
        let limit = min(max(maxPixels, maxPixelsRange.lowerBound), maxPixelsRange.upperBound)
        if isPDF(url, kind: kind) {
            guard let pdf = CGPDFDocument(url as CFURL) else { throw Failure.unreadable }
            let text = PDFDocument(url: url)
            return numbers.compactMap { number in
                guard number >= 1, number <= pdf.numberOfPages,
                      let page = pdf.page(at: number),
                      let image = drawPDFPage(page, maxPixels: limit),
                      let jpeg = jpegData(image)
                else { return nil }
                // Document numbers never leave the server as text (NumberMask).
                let pageText = text?.page(at: number - 1)?.string
                    .map(NumberMask.masked)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    .map { $0.count > textLimit ? String($0.prefix(textLimit)) + " …" : $0 }
                return Page(number: number, jpeg: jpeg, width: image.width, height: image.height, text: pageText)
            }
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Failure.unreadable }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw Failure.notAPicture }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
        ]
        return numbers.compactMap { number in
            guard number >= 1, number <= count,
                  let image = CGImageSourceCreateThumbnailAtIndex(source, number - 1, options as CFDictionary),
                  let jpeg = jpegData(image)
            else { return nil }
            return Page(number: number, jpeg: jpeg, width: image.width, height: image.height, text: nil)
        }
    }

    // MARK: - PDF

    private static func isPDF(_ url: URL, kind: StoredDocument.Kind) -> Bool {
        kind == .pdf || url.pathExtension.lowercased() == "pdf"
    }

    /// One page on white, upright as the page's rotation says, scaled so the
    /// long side is `maxPixels` (never more than four times the page size).
    static func drawPDFPage(_ page: CGPDFPage, maxPixels: Int) -> CGImage? {
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let angle = ((page.rotationAngle % 360) + 360) % 360
        let turned = angle == 90 || angle == 270
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size

        let scale = min(CGFloat(maxPixels) / max(size.width, size.height), 4)
        let width = max(1, Int((size.width * scale).rounded()))
        let height = max(1, Int((size.height * scale).rounded()))

        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }

        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)

        // A page's rotation turns it clockwise for display.
        switch angle {
        case 90:
            context.translateBy(x: 0, y: size.height)
            context.rotate(by: -.pi / 2)
        case 180:
            context.translateBy(x: size.width, y: size.height)
            context.rotate(by: .pi)
        case 270:
            context.translateBy(x: size.width, y: 0)
            context.rotate(by: .pi / 2)
        default:
            break
        }
        context.translateBy(x: -box.minX, y: -box.minY)
        context.clip(to: box)
        context.drawPDFPage(page)
        return context.makeImage()
    }

    // MARK: - JPEG

    static func jpegData(_ image: CGImage, quality: Double = 0.8) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(
            destination, image,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
