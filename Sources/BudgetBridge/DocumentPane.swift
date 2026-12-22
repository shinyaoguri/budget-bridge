import PDFKit
import SwiftUI

/// 案件に入れる書類の一覧と、中身
struct DocumentPane: View {
    @Bindable var documents: DocumentImport

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $documents.shown) {
                ForEach(documents.entries) { entry in
                    HStack {
                        icon(for: entry)
                        Text(entry.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if documents.entries.count > 1 {
                            Button("「\(entry.name)」を外す", systemImage: "xmark.circle.fill") {
                                documents.remove(entry.id)
                            }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                            .help("この書類は案件に入れない")
                        }
                    }
                }
            }
            .frame(height: min(CGFloat(documents.entries.count) * 28 + 20, 132))
            Divider()
            preview.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func icon(for entry: DocumentImport.Entry) -> some View {
        switch entry.state {
        case .loading: ProgressView().controlSize(.mini)
        case .ready: Image(systemName: "doc").foregroundStyle(.secondary)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    @ViewBuilder private var preview: some View {
        switch documents.shownEntry?.state {
        case nil: Color.clear
        case .loading: ProgressView("読んでいます…")
        case .failed(let problem):
            ContentUnavailableView {
                Label("この書類は入れられません", systemImage: "exclamationmark.triangle")
            } description: {
                Text(problem.message(for: documents.shownEntry?.diskName ?? ""))
            }
        case .ready(_, .pdf(let document)): PDFContent(document: document)
        case .ready(_, .image(let image)): Image(nsImage: image).resizable().scaledToFit().padding(8)
        case .ready(_, .none):
            ContentUnavailableView(
                "ここでは中身を表示できません", systemImage: "doc", description: Text("書類は、そのまま案件に入ります"))
        }
    }
}

private struct PDFContent: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
