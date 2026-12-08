// Printable test sheet: one QR code per A4 page, 15 cm wide, with the artwork's name.
// Run: swift design/make-qr-pdf.swift design/qr-demo/qr-test-codes.pdf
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
let pdf = CGContext(out as CFURL, mediaBox: &page, nil)!
let ci = CIContext()
let cm: CGFloat = 72 / 2.54

func text(_ s: String, size: CGFloat, bold: Bool, y: CGFloat, gray: CGFloat = 0) {
    let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
    let attrs: [CFString: Any] = [
        kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: gray, alpha: 1),
    ]
    let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s as CFString, attrs as CFDictionary)!)
    let w = CTLineGetTypographicBounds(line, nil, nil, nil)
    pdf.textPosition = CGPoint(x: (page.width - CGFloat(w)) / 2, y: y)
    CTLineDraw(line, pdf)
}

for (i, c) in codes.enumerated() {
    pdf.beginPDFPage(nil)
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(c.payload.utf8)
    f.correctionLevel = "M"
    let img = ci.createCGImage(f.outputImage!, from: f.outputImage!.extent)!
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
