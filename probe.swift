import AppKit
import PDFKit
func pdf(_ s: CGSize) -> PDFDocument {
    let d = NSMutableData(); var b = CGRect(origin: .zero, size: s)
    let c = CGContext(consumer: CGDataConsumer(data: d)!, mediaBox: &b, nil)!
    c.beginPDFPage(nil); c.fill(b); c.endPDFPage(); c.closePDF(); return PDFDocument(data: d as Data)!
}
func box(_ p: PDFPage) -> String {
    let s = p.bounds(for: .mediaBox).size, w = Int(s.width), h = Int(s.height)
    var px = [UInt8](repeating: 255, count: w * h)
    px.withUnsafeMutableBytes { p.draw(with: .mediaBox, to: CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!) }
    let k = px.indices.filter { px[$0] < 128 }; guard !k.isEmpty else { return "空" }
    let x = k.map { $0 % w }, y = k.map { $0 / w }
    return "紙\(w)x\(h) 左\(x.min()!) 右\(w - 1 - x.max()!) 上\(y.min()!) 下\(h - 1 - y.max()!)"
}
_ = NSApplication.shared
let doc = PDFDocument(), src = [CGSize(width: 595, height: 842), CGSize(width: 842, height: 1191), CGSize(width: 842, height: 595)].map(pdf)
for s in src { doc.insert(s.page(at: 0)!.copy() as! PDFPage, at: doc.pageCount) }
for name in ["zero", "default", "imageable"] {
    let i = NSPrintInfo(); i.paperSize = CGSize(width: 595, height: 842)
    let b = i.imageablePageBounds
    if name == "zero" { i.topMargin = 0; i.bottomMargin = 0; i.leftMargin = 0; i.rightMargin = 0 }
    if name == "imageable" { i.leftMargin = b.minX; i.bottomMargin = b.minY; i.rightMargin = 595 - b.maxX; i.topMargin = 842 - b.maxY }
    let f = URL(filePath: "/tmp/\(name).pdf"); i.jobDisposition = .save; i.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = f
    let o = doc.printOperation(for: i, scalingMode: .pageScaleDownToFit, autoRotate: true)!
    o.showsPrintPanel = false; o.showsProgressPanel = false; _ = o.run()
    let r = PDFDocument(url: f)!
    print("PROBE", i.printer.name, name, b, (0..<r.pageCount).map { box(r.page(at: $0)!) })
}
