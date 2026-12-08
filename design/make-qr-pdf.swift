// Printable test sheets, with each artwork's name:
// - one QR code per A4 page, 15 cm wide (found from about 1.5 m)
// - all four on one A4 page, 9 cm wide, with dashed lines to cut along (found from about 90 cm)
// Run: swift design/make-qr-pdf.swift design/qr-demo/qr-test-codes.pdf design/qr-demo/qr-test-codes-4up.pdf
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation

let codes: [(title: String, kind: String, payload: String)] = [
    ("Untitled (Echo)", "Text: read aloud",
     "Untitled (Echo), 2026. A large wall piece of folded paper strips, painted deep blue. Run your hand along the bottom edge: the strips get closer together toward the right."),
    ("Low Tide", "Text: read aloud",
     "Low Tide, 2025. Six ceramic bowls on a long table, each holding a little water. Listen closely: a speaker under the table plays waves."),
    ("Night Shift", "Text: read aloud",
     "Night Shift, 2024. A sound piece in the corner: city recordings from 2 to 5 in the morning, about 8 minutes long."),
    ("Accessibility", "Link: named after the web page's title, opens with Open page",
     "https://www.apple.com/accessibility/"),
]

let out = URL(fileURLWithPath: CommandLine.arguments[1])
var page = CGRect(x: 0, y: 0, width: 595, height: 842)   // A4 in points
var pdf = CGContext(out as CFURL, mediaBox: &page, nil)!
let ci = CIContext()

func qrImage(_ payload: String) -> CGImage {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(payload.utf8)
    f.correctionLevel = "M"
    return ci.createCGImage(f.outputImage!, from: f.outputImage!.extent)!
}
let cm: CGFloat = 72 / 2.54

func text(_ s: String, size: CGFloat, bold: Bool, y: CGFloat, gray: CGFloat = 0, centerX: CGFloat? = nil) {
    let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
    let attrs: [CFString: Any] = [
        kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: gray, alpha: 1),
    ]
    let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s as CFString, attrs as CFDictionary)!)
    let w = CTLineGetTypographicBounds(line, nil, nil, nil)
    pdf.textPosition = CGPoint(x: (centerX ?? page.width / 2) - CGFloat(w) / 2, y: y)
    CTLineDraw(line, pdf)
}

for (i, c) in codes.enumerated() {
    pdf.beginPDFPage(nil)
    let img = qrImage(c.payload)
    let side = 15 * cm
    pdf.interpolationQuality = .none   // sharp squares
    pdf.draw(img, in: CGRect(x: (page.width - side) / 2, y: 230, width: side, height: side))
    text(c.title, size: 34, bold: true, y: 720)
    text("Echo Paths test code \(i + 1) of \(codes.count)", size: 14, bold: false, y: 690, gray: 0.35)
    text(c.kind, size: 14, bold: false, y: 190, gray: 0.35)
    text("Print at 100% (actual size). Found from about 1.5 m.", size: 12, bold: false, y: 120, gray: 0.5)
    pdf.endPDFPage()
}
pdf.closePDF()
print(out.path)

// Four on one page: a 2 × 2 grid, each cell 10.5 × 14.85 cm.
if CommandLine.arguments.count > 2 {
    let out4 = URL(fileURLWithPath: CommandLine.arguments[2])
    pdf = CGContext(out4 as CFURL, mediaBox: &page, nil)!
    pdf.beginPDFPage(nil)
    let side = 9 * cm
    let cellW = page.width / 2, cellH = page.height / 2
    for (i, c) in codes.enumerated() {
        let col = CGFloat(i % 2), row = CGFloat(1 - i / 2)          // first two on top
        let cx = cellW * col + cellW / 2, bottom = cellH * row
        pdf.interpolationQuality = .none
        pdf.draw(qrImage(c.payload), in: CGRect(x: cx - side / 2, y: bottom + 70, width: side, height: side))
        text(c.title, size: 22, bold: true, y: bottom + 70 + side + 22, centerX: cx)
        text("Test code \(i + 1) · " + (c.payload.hasPrefix("http") ? "Link" : "Text"), size: 11, bold: false,
             y: bottom + 48, gray: 0.4, centerX: cx)
    }
    // Dashed cut lines.
    pdf.setStrokeColor(gray: 0.6, alpha: 1)
    pdf.setLineWidth(0.75)
    pdf.setLineDash(phase: 0, lengths: [6, 4])
    pdf.strokeLineSegments(between: [CGPoint(x: cellW, y: 30), CGPoint(x: cellW, y: page.height),
                                     CGPoint(x: 0, y: cellH), CGPoint(x: page.width, y: cellH)])
    text("Print at 100% (actual size). Cut along the dashed lines. Each code is found from about 90 cm.",
         size: 9, bold: false, y: 16, gray: 0.5)
    pdf.endPDFPage()
    pdf.closePDF()
    print(out4.path)
}
