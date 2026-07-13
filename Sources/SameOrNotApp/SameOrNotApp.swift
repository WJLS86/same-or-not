import SwiftUI

@main
struct SameOrNotApp: App {
    @StateObject private var model = AppViewModel()

    var body: some Scene {
        WindowGroup("是否一样") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 920, minHeight: 620)
        }
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("添加扫描位置…") {
                    model.chooseFolders()
                }
                .keyboardShortcut("o", modifiers: [.command])
            }
        }
    }
}
