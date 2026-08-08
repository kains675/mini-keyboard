import SwiftUI

@main
struct MiniKeyboardMapperApp: App {
  @StateObject private var viewModel = MapperViewModel()

  var body: some Scene {
    WindowGroup {
      MapperContentView(viewModel: viewModel)
        .frame(minWidth: 760, idealWidth: 820, minHeight: 650, idealHeight: 720)
    }
    .windowStyle(.hiddenTitleBar)
    .commands {
      CommandGroup(replacing: .newItem) {}
      CommandGroup(after: .toolbar) {
        Button("장치에서 다시 읽기") {
          viewModel.reload()
        }
        .keyboardShortcut("r", modifiers: [.command])
        .disabled(!viewModel.canReload)
      }
    }
  }
}
