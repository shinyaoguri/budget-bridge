import BudgetBridgeCore
import PDFKit
import SwiftUI

/// 案件に入れる書類の一覧と、中身
struct DocumentPane: View {
    @Environment(\.amounts) private var amounts
    @Bindable var documents: DocumentImport

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $documents.shown) {
                ForEach(documents.included) { entry in
                    HStack {
                        icon(for: entry)
                        Text(amounts.hiding(in: entry.copyName)).lineLimit(1).truncationMode(.middle)
                            .help("案件に入れるときの名前")
                        Spacer()
                        if case .ready = entry.state, !entry.isKindInName { kindPicker(for: entry) }
                        if documents.included.count > 1 {
                            Button("「\(amounts.hiding(in: entry.name))」を外す", systemImage: "xmark.circle.fill")
                            {
                                documents.remove(entry.id)
                            }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                            .help("この書類は案件に入れない")
                        }
                    }
                }
            }
            .frame(height: min(CGFloat(documents.included.count) * 28 + 20, 132))
            Divider()
            preview.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func kindPicker(for entry: DocumentImport.Entry) -> some View {
        Picker(
            "「\(amounts.hiding(in: entry.name))」の種類",
            selection: Binding(get: { entry.kind }, set: { documents.choose(kind: $0, for: entry.id) })
        ) {
            Text("種類なし").tag(DocumentKind?.none)
            ForEach(DocumentKind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }
        .labelsHidden().controlSize(.small).fixedSize()
        .help("書類の種類。案件に入れるときの名前の始めに付く")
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
                Text(amounts.hiding(in: problem.message(for: documents.shownEntry?.diskName ?? "")))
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
