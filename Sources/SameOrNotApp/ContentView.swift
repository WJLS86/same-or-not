import AppKit
import QuickLook
import SameOrNotCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var showTrashConfirmation = false
    @State var showSettings = false
    @State var showHistory = false
    @State var showIssueDetails = false

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 340)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    ZStack {
                        Color(nsColor: .windowBackgroundColor)
                        RadialGradient(
                            colors: [Color.accentColor.opacity(0.045), .clear],
                            center: .topLeading,
                            startRadius: 20,
                            endRadius: 720
                        )
                    }
                    .ignoresSafeArea()
                }
        }
        .quickLookPreview($model.previewURL)
        .alert(item: $model.notice) { notice in
            Alert(
                title: Text(notice.title),
                message: Text(notice.message),
                dismissButton: .default(Text("好"))
            )
        }
        .confirmationDialog(
            "将所选项目移入废纸篓？",
            isPresented: $showTrashConfirmation,
            titleVisibility: .visible
        ) {
            Button("移入废纸篓", role: .destructive) {
                model.moveSelectedToTrash()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(model.trashConfirmationMessage)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(model)
        }
        .sheet(isPresented: $showHistory) {
            HistoryView()
                .environmentObject(model)
        }
        .sheet(isPresented: $showIssueDetails) {
            IssueDetailsView(issues: activeIssues)
        }
    }

    private var activeIssues: [ScanIssue] {
        switch model.workMode {
        case .duplicateScan:
            return model.result?.issues ?? []
        case .folderComparison:
            return model.folderComparisonResult?.issues ?? []
        }
    }
}
