import DaybreakCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

private extension WallpaperOccurrence {
    var sharedPhotoURL: URL? {
        DaybreakWidgetLink.photo(key: id, wallpaperID: wallpaperID, from: .shared)
    }
}

#if os(macOS)
struct PhotoMoreMenu: View {
    let occurrence: WallpaperOccurrence

    var body: some View {
        if occurrence.sharedPhotoURL != nil {
            Menu {
                CopyDaybreakLinkButton(occurrence: occurrence)
            } label: {
                Label("更多", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("复制 Daybreak 链接。另一台设备的 Daybreak 需要已有这条记录。")
        }
    }
}
#endif

struct CopyDaybreakLinkButton: View {
    let occurrence: WallpaperOccurrence

    var body: some View {
        if let url = occurrence.sharedPhotoURL {
            Button {
                #if os(macOS)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                #else
                UIPasteboard.general.string = url.absoluteString
                #endif
            } label: {
                Label("复制 Daybreak 链接", systemImage: "link")
            }
            .help("另一台设备的 Daybreak 需要已有这条记录。")
            .accessibilityHint("另一台设备的 Daybreak 需要已有这条记录。")
        }
    }
}

struct OpenDaybreakLinkSheet: View {
    let onOpen: (DaybreakWidgetDestination) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @FocusState private var focused: Bool

    private var destination: DaybreakWidgetDestination? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 2048, let url = URL(string: text, encodingInvalidCharacters: false) else { return nil }
        return DaybreakWidgetLink.destination(for: url)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("粘贴 Daybreak 链接", text: $input, axis: .vertical)
                        .focused($focused)
                        .lineLimit(2...5)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                } footer: {
                    if !input.isEmpty && destination == nil {
                        Text("链接无效，请检查是否复制了完整的 Daybreak 链接。")
                    } else {
                        Text("链接只用于查找本机记录，不会传输照片。")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("打开 Daybreak 链接")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("打开") {
                        guard let destination else { return }
                        dismiss()
                        onOpen(destination)
                    }
                    .disabled(destination == nil)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 230)
        #endif
        .onAppear { focused = true }
    }
}

extension EnvironmentValues {
    @Entry var daybreakActivitySuppressed = false
}

private struct PhotoActivityModifier: ViewModifier {
    let occurrence: WallpaperOccurrence?
    let active: Bool
    let fullPhoto: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.daybreakActivitySuppressed) private var suppressed

    func body(content: Content) -> some View {
        let url = active && !suppressed && phase == .active ? occurrence?.sharedPhotoURL : nil
        content.userActivity(DaybreakPhotoActivity.type, element: url) { url, activity in
            DaybreakPhotoActivity.update(activity, url: url, fullPhoto: fullPhoto)
        }
    }
}

extension View {
    func daybreakActivity(occurrence: WallpaperOccurrence?, active: Bool, fullPhoto: Bool = false) -> some View {
        modifier(PhotoActivityModifier(occurrence: occurrence, active: active, fullPhoto: fullPhoto))
    }

    func receiveDaybreakActivity(_ open: @escaping (DaybreakWidgetDestination, Bool) -> Void) -> some View {
        onContinueUserActivity(DaybreakPhotoActivity.type) { activity in
            guard let request = DaybreakPhotoActivity.read(activity) else { return }
            open(request.destination, request.fullPhoto)
        }
    }
}
