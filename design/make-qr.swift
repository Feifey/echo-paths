// Makes printable demo QR codes for the museum-label demo. Run: swift design/make-qr.swift design/qr-demo
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers

let codes = [
    ("artwork-text", "Untitled (Echo), 2026. A large wall piece of folded paper strips, painted deep blue. Run your hand along the bottom edge: the strips get closer together toward the right."),
    ("artwork-2-text", "Low Tide, 2025. Six ceramic bowls on a long table, each holding a little water. Listen closely: a speaker under the table plays waves."),
    ("artwork-3-text", "Night Shift, 2024. A sound piece in the corner: city recordings from 2 to 5 in the morning, about 8 minutes long."),
    ("link-page", "https://www.apple.com/accessibility/"),
]
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let ctx = CIContext()
for (name, payload) in codes {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(payload.utf8)
    f.correctionLevel = "M"
    let img = f.outputImage!.transformed(by: CGAffineTransform(scaleX: 24, y: 24))   // crisp pixels for printing
    let cg = ctx.createCGImage(img, from: img.extent)!
    let url = URL(fileURLWithPath: "\(out)/\(name).png")
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, nil)
    CGImageDestinationFinalize(dest)
    print(url.path)
}
