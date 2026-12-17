import SwiftUI
import UniformTypeIdentifiers

/// Otomatik yedek ayarları: aç/kapa, yedek yeri, durum, bulunan yedekler ve geri yükleme.
struct AutoBackupSheet: View {
    /// Pencere açılır açılmaz geri yüklenecek yedek (kütüphane ekranındaki tekliften gelindiyse)
    var restoreOnAppear: AutoBackup.Found?

    @Environment(AutoBackup.self) private var backup
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var showFolderPicker = false
    @State private var message: (title: String, text: String)?
    @State private var toDelete: AutoBackup.Found?
    /// Defterleri tek tek gösterilen yedek
    @State private var browsing: AutoBackup.Found?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: Binding(get: { backup.enabled }, set: { on in
                        if on && backup.destination == .folder { whenFolderAllowed { backup.setEnabled(true) } }
                        else { backup.setEnabled(on) }
                    })) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Otomatik yedekle").font(.body.weight(.semibold))
                            statusLine
                        }
                    }
                    .tint(Y.accent)
                    if backup.enabled {
                        Button("Şimdi yedekle") { backup.backUpNow() }
                            .disabled(backup.status == .running || !backup.isAvailable)
                    }
                } footer: {
                    Text("Defterlerin sen bir şey yapmadan yedeklenir: uygulamayı açınca, kapatınca ve yazmaya ara verince. iPad'in bozulsa ya da uygulama silinse bile notların geri gelir.")
                }

                Section {
                    placeRow(title: String(localized: "iCloud"),
                             detail: backup.iCloudAvailable ? String(localized: "Kendi iCloud hesabın")
                                                            : String(localized: "Bu iPad'de iCloud oturumu açık değil"),
                             icon: "icloud", selected: backup.destination == .icloud) {
                        backup.useICloud()
                    }
                    .disabled(!backup.iCloudAvailable && backup.destination != .icloud)

                    HStack(spacing: 12) {
                        placeRow(title: String(localized: "Klasör"),
                                 detail: backup.folderName ?? String(localized: "Google Drive, Dropbox, OneDrive, Nextcloud, USB bellek…"),
                                 icon: "folder", selected: backup.destination == .folder) {
                            whenFolderAllowed {
                                if backup.folderName == nil { showFolderPicker = true } else { backup.useSavedFolder() }
                            }
                        }
                        Button(backup.folderName == nil ? String(localized: "Seç…") : String(localized: "Değiştir")) {
                            whenFolderAllowed { showFolderPicker = true }
                        }
                        .buttonStyle(.bordered)
                        .font(.subheadline)
                    }
                } header: {
                    Text("Yedek yeri")
                } footer: {
                    Text(backup.destination == .icloud
                         ? String(localized: "Notların yalnızca senin iCloud hesabına gider. Biz göremeyiz; OpenLeaf hiçbir veri toplamaz.")
                         : String(localized: "Notların yalnızca seçtiğin klasöre yazılır. Biz göremeyiz; OpenLeaf hiçbir veri toplamaz. Klasörü Dosyalar penceresinden seçersin; Google Drive, Dropbox ya da OneDrive uygulaması kuruluysa orada görünür."))
                }

                Section {
                    if let progress = backup.restoreProgress {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Geri yükleniyor…").font(.subheadline)
                            ProgressView(value: progress).tint(Y.accent)
                        }
                        .padding(.vertical, 4)
                    }
                    if backup.found.isEmpty {
                        Text(backup.searched ? String(localized: "Bu yerde yedek yok.") : String(localized: "Yedekler aranıyor…"))
                            .font(.subheadline).foregroundStyle(Y.ink3)
                    }
                    ForEach(backup.found) { item in
                        foundRow(item)
                    }
                } header: {
                    Text("Bulunan yedekler")
                } footer: {
                    Text("Geri yükleme yalnızca bu iPad'de olmayan defterleri ekler. Var olan defterlerine dokunmaz, hiçbir şeyi silmez. Bir defterin yedekteki hâlini istiyorsan “Defterler”den kopyasını al; defteri silmen gerekmez.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Y.surface2)
            .navigationTitle("Otomatik yedek")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $browsing) { item in BackupNotebooksView(backup: item) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Bitti") { dismiss() }.disabled(backup.restoreProgress != nil)
                }
            }
        }
        .interactiveDismissDisabled(backup.restoreProgress != nil)
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            if !backup.useFolder(url) {
                message = (String(localized: "Bu klasör kullanılamıyor"),
                           String(localized: "Bu klasöre kalıcı erişim alınamadı. Başka bir klasör seçmeyi dene."))
            }
        }
        .alert(message?.title ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(message?.text ?? "")
        }
        .confirmationDialog("Bu yedek silinsin mi?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            titleVisibility: .visible, presenting: toDelete) { item in
            // Başka cihazın yedeği kilitli defterlerin tek kopyası olabilir: kilitli defter varsa silmek kilidi açmayı ister
            Button("Yedeği sil", role: .destructive) {
                whenLocksAllow(String(localized: "Yedeği silmek için")) {
                    Task {
                        do { try await backup.delete(item) } catch {
                            message = (String(localized: "Yedek silinemedi"), error.localizedDescription)
                        }
                    }
                }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: { _ in
            Text("Bu yedek kalıcı olarak silinir. Bu iPad'deki defterlerine bir şey olmaz.")
        }
        .task {
            backup.refresh()
            if let item = restoreOnAppear { restore(item) }
        }
    }

    /// Klasöre yedek, kilitli defterleri de dosya olarak o klasöre yazar (Dosyalar'da, USB bellekte, başka bir
    /// bulut uygulamasında açılabilir). Kilitli defter varsa yedeği bir klasöre yöneltmek önce kilidi açmayı ister.
    /// iCloud yedeği uygulamanın kendi iCloud alanında durur, Dosyalar'da görünmez; ona doğrulama gerekmez.
    private func whenFolderAllowed(_ work: @escaping @MainActor () -> Void) {
        whenLocksAllow(String(localized: "Kilitli defterleri klasöre yedeklemek için"), work)
    }

    /// Kilitli defter varsa önce kilidi açmayı ister
    private func whenLocksAllow(_ reason: String, _ work: @escaping @MainActor () -> Void) {
        if library.notebooks.contains(where: \.locked) { NotebookLock.authenticate(reason, work) } else { work() }
    }

    // MARK: Parçalar

    @ViewBuilder
    private var statusLine: some View {
        switch backup.status {
        case .off:
            Text("Yedekleme kapalı").font(.footnote).foregroundStyle(Y.ink3)
        case .unavailable:
            Label(backup.destination == .icloud ? String(localized: "iCloud'a ulaşılamıyor")
                                                : String(localized: "Klasöre ulaşılamıyor"),
                  systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(Y.danger)
        case .running:
            Text("Yedekleniyor…").font(.footnote).foregroundStyle(Y.ink3)
        case .failed(let reason):
            Label(String(localized: "Yedeklenemedi: \(reason)"), systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(Y.danger)
        case .idle:
            if backup.uploading {
                Text("iCloud'a yükleniyor…").font(.footnote).foregroundStyle(Y.ink3)
            } else if let date = backup.lastBackup {
                Text("Son yedek: \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote).foregroundStyle(Y.ink3)
            } else {
                Text("Henüz yedeklenmedi").font(.footnote).foregroundStyle(Y.ink3)
            }
        }
    }

    private func placeRow(title: String, detail: String, icon: String, selected: Bool,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 17)).foregroundStyle(Y.accent).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Y.ink)
                    Text(detail).font(.footnote).foregroundStyle(Y.ink3).lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selected ? Y.accent : Y.line)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func foundRow(_ item: AutoBackup.Found) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "ipad").font(.system(size: 17)).foregroundStyle(Y.ink3).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.isThisDevice ? String(localized: "\(item.info.name) (bu iPad)") : item.info.name)
                    .foregroundStyle(Y.ink)
                Text(verbatim: item.summary).font(.footnote).foregroundStyle(Y.ink3)
            }
            Spacer(minLength: 8)
            if !item.isThisDevice {
                Button(role: .destructive) { toDelete = item } label: {
                    Image(systemName: "trash").frame(width: 32, height: 32)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Yedeği sil")
            }
            Button("Defterler") { browsing = item }
                .buttonStyle(.bordered)
                .font(.subheadline)
            Button("Geri yükle") { restore(item) }
                .buttonStyle(.bordered)
                .font(.subheadline)
        }
        .disabled(backup.restoreProgress != nil)
    }

    private func restore(_ item: AutoBackup.Found) {
        Task {
            do {
                let r = try await backup.restore(item)
                var text = r.added == 0 ? String(localized: "Yedekteki defterlerin hepsi zaten bu iPad'de var.")
                                        : String(localized: "\(r.added) defter geri yüklendi.")
                if r.added > 0, r.skipped > 0 { text += " " + String(localized: "\(r.skipped) defter zaten vardı, dokunulmadı.") }
                if r.failed > 0 { text += " " + String(localized: "\(r.failed) defter indirilemedi; internet bağlantını kontrol edip yeniden dene.") }
                message = (String(localized: "Geri yükleme tamam"), text)
            } catch {
                message = (String(localized: "Geri yüklenemedi"), error.localizedDescription)
            }
        }
    }
}

/// Bir yedekteki defterler: her biri yeni bir defter olarak (kopya) geri alınabilir. Bu iPad'deki defter de yedek de
/// olduğu gibi kalır; bozulan bir defterin yedekteki hâline dönmek için hiçbir şeyi silmek gerekmez.
struct BackupNotebooksView: View {
    var backup: AutoBackup.Found

    @Environment(AutoBackup.self) private var autoBackup
    @Environment(Library.self) private var library
    @State private var list: [Notebook]?
    @State private var failed: String?
    @State private var message: (title: String, text: String)?
    @State private var working: UUID?

    var body: some View {
        Form {
            Section {
                if let failed {
                    Text(failed).font(.subheadline).foregroundStyle(Y.danger)
                } else if let list {
                    if list.isEmpty {
                        Text("Bu yedekte defter yok.").font(.subheadline).foregroundStyle(Y.ink3)
                    }
                    ForEach(list) { nb in row(nb) }
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Yedek okunuyor…").font(.subheadline).foregroundStyle(Y.ink3)
                    }
                }
            } footer: {
                Text("“Kopya al” defteri yedekteki hâliyle yeni bir defter olarak ekler. Bu iPad'deki defterine ve yedeğe dokunmaz.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Y.surface2)
        .navigationTitle(Text(verbatim: backup.info.name))
        .navigationBarTitleDisplayMode(.inline)
        .alert(message?.title ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(message?.text ?? "")
        }
        .task {
            do { list = try await autoBackup.notebooks(in: backup) } catch { failed = error.localizedDescription }
        }
    }

    private func row(_ nb: Notebook) -> some View {
        HStack(spacing: 12) {
            Image(systemName: nb.locked ? "lock" : "book.closed").font(.system(size: 16)).foregroundStyle(Y.ink3).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: nb.title).foregroundStyle(Y.ink).lineLimit(2)
                Text(String(localized: "\(nb.pages.count) sayfa") + " · " + nb.modified.formatted(date: .abbreviated, time: .shortened))
                    .font(.footnote).foregroundStyle(Y.ink3)
            }
            Spacer(minLength: 8)
            if working == nb.id {
                ProgressView()
            } else {
                Button("Kopya al") { copy(nb) }
                    .buttonStyle(.bordered)
                    .font(.subheadline)
                    .disabled(working != nil || autoBackup.restoreProgress != nil)
            }
        }
    }

    /// Kilitli defterin içeriği kopya yoluyla kilitsiz açılmasın: yedekte ya da bu iPad'de kilitliyse önce kilidi aç
    private func copy(_ nb: Notebook) {
        if nb.locked || autoBackup.isLockedHere(nb.id) {
            NotebookLock.authenticate(String(localized: "Kilitli defterin kopyasını almak için")) { startCopy(nb) }
        } else {
            startCopy(nb)
        }
    }

    private func startCopy(_ nb: Notebook) {
        working = nb.id
        Task {
            defer { working = nil }
            do {
                let added = try await autoBackup.restoreCopy(nb, from: backup)
                message = (String(localized: "Kopya eklendi"),
                           String(localized: "“\(added.title)” kütüphanene eklendi."))
            } catch {
                message = (String(localized: "Kopya alınamadı"), error.localizedDescription)
            }
        }
    }
}
