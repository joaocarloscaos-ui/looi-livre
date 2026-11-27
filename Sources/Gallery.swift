import SwiftUI
import UIKit
import Combine

/// Galeria do próprio Looi: as fotos ficam guardadas dentro do app.
final class Gallery: ObservableObject {
    @Published private(set) var files: [URL] = []

    private var folder: URL? {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let dir = docs.appendingPathComponent("Galeria", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    init() {
        reload()
    }

    func reload() {
        guard let dir = folder,
              let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            files = []
            return
        }
        files = list.filter { $0.pathExtension.lowercased() == "jpg" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    @discardableResult
    func save(_ image: UIImage) -> Bool {
        guard let dir = folder, let data = image.jpegData(compressionQuality: 0.88) else { return false }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let url = dir.appendingPathComponent("Looi-\(f.string(from: Date())).jpg")
        do {
            try data.write(to: url)
            reload()
            return true
        } catch {
            return false
        }
    }

    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reload()
    }
}

/// Tela da galeria do Looi.
struct GalleryView: View {
    @ObservedObject var gallery: Gallery
    @Environment(\.dismiss) private var dismiss
    @State private var selected: URL?

    private let columns = [GridItem(.adaptive(minimum: 130), spacing: 8)]

    var body: some View {
        NavigationStack {
            Group {
                if gallery.files.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle").font(.system(size: 40))
                        Text("Nenhuma foto ainda.")
                        Text("Faça 👌 com a mão para a câmera ou diga \"Hey Looi, tira uma foto minha\".")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundColor(.secondary)
                    }
                    .padding()
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(gallery.files, id: \.self) { url in
                                Thumb(url: url)
                                    .onTapGesture { selected = url }
                            }
                        }
                        .padding(8)
                    }
                }
            }
            .navigationTitle("Galeria do Looi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
            .sheet(item: Binding(get: { selected.map { PhotoItem(url: $0) } }, set: { selected = $0?.url })) { item in
                PhotoDetail(url: item.url, onDelete: {
                    gallery.delete(item.url)
                    selected = nil
                })
            }
        }
    }
}

struct PhotoItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

private struct Thumb: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.gray.opacity(0.2)
            if let img = image {
                Image(uiImage: img).resizable().scaledToFill()
            }
        }
        .frame(height: 130)
        .clipped()
        .cornerRadius(8)
        .onAppear {
            guard image == nil else { return }
            let path = url.path
            DispatchQueue.global(qos: .userInitiated).async {
                let thumb = UIImage(contentsOfFile: path)?.preparingThumbnail(of: CGSize(width: 300, height: 300))
                DispatchQueue.main.async { image = thumb }
            }
        }
    }
}

private struct PhotoDetail: View {
    let url: URL
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack {
                if let img = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: img).resizable().scaledToFit()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
        }
    }
}
