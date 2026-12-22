import SwiftUI

/// The single compact confirmation for every user-initiated wallpaper action.
///
/// The confirmation names the target display and the exact effect before any
/// write. The internal preflight token is created only by the confirm button;
/// there are no secondary checkboxes. A Space or wallpaper change between
/// opening this dialog and confirming still invalidates the token and fails
/// closed inside the integration.
struct WallpaperConfirmationDialog: ViewModifier {
    let model: AppModel
    let inSettings: Bool

    private var request: WallpaperConfirmation? {
        guard let confirmation = model.pendingWallpaperConfirmation,
              (confirmation.action == .automaticOverwrite) == inSettings else { return nil }
        return confirmation
    }

    func body(content: Content) -> some View {
        content.confirmationDialog(
            request?.title ?? "",
            isPresented: presentationBinding,
            titleVisibility: .visible,
            presenting: request
        ) { confirmation in
            Button("取消", role: .cancel) {
                model.cancelPendingWallpaperConfirmation()
            }
            // Pass the captured value. SwiftUI may set `isPresented` false
            // before running this action; clearing the model first must never
            // turn the user's confirmation into a no-op.
            Button(confirmation.confirmLabel) {
                model.confirmWallpaperAction(confirmation)
            }
        } message: { confirmation in
            Text(confirmation.message)
        }
    }

    private var presentationBinding: Binding<Bool> {
        let id = request?.id
        return Binding(
            get: { request != nil },
            set: { presented in
                if !presented, let id {
                    model.schedulePendingWallpaperConfirmationDismissal(id: id)
                }
            }
        )
    }
}

extension View {
    func wallpaperConfirmationDialog(model: AppModel, inSettings: Bool = false) -> some View {
        modifier(WallpaperConfirmationDialog(model: model, inSettings: inSettings))
    }
}
