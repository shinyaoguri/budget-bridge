import AppKit
func make(_ path: String, _ title: String, _ lines: [String], size: CGSize = CGSize(width: 595, height: 842), pages: Int = 1, password: String? = nil) {
    var box = CGRect(origin: .zero, size: size)
    let o = password.map { [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0] as CFDictionary }
    let c = CGContext(URL(filePath: path) as CFURL, mediaBox: &box, o)!
    for p in 1...pages {
        c.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        (title as NSString).draw(at: CGPoint(x: 60, y: size.height - 110), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 34)])
        for (i, l) in (lines + ["\(p) / \(pages) ページ"]).enumerated() {
            (l as NSString).draw(at: CGPoint(x: 60, y: size.height - 180 - CGFloat(i) * 36), withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
        }
        c.stroke(CGRect(x: 40, y: 40, width: size.width - 80, height: size.height - 80), width: 2)
        c.endPDFPage()
    }
    c.closePDF()
}
let a = "/tmp/研究費/2026年度/科研費A_120万円/20_発注済/2026-12-01_見本のノートPC_248000円"
make(a + "/1_見積書.pdf", "見積書", ["見本商店", "ノートPC 1 台", "248,000円"])
make(a + "/2_請求書.pdf", "請求書", ["見本商店", "ご請求金額 248,000円"], pages: 2)
make(a + "/3_仕様の図面 (A3 横).pdf", "図面", ["A3 横"], size: CGSize(width: 1191, height: 842))
let b = "/tmp/研究費/2026年度/科研費A_120万円/20_発注済/2026-11-02_見本の部品_86000円"
make(b + "/1_納品書.pdf", "納品書", ["見本商店"])
make(b + "/2_カード明細.pdf", "明細", ["見本"], password: "x")
try! Data("x".utf8).write(to: URL(filePath: b + "/3_領収書.pdf"))
