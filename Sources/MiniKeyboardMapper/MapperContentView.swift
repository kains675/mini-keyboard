import AppKit
import SwiftUI

struct MapperContentView: View {
  @ObservedObject var viewModel: MapperViewModel
  @State private var confirmsSave = false

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      content
      Divider()
      footer
    }
    .background(Color(nsColor: .windowBackgroundColor))
    .alert("장치에 매핑을 저장할까요?", isPresented: $confirmsSave) {
      Button("취소", role: .cancel) {}
      Button("저장") { viewModel.save() }
    } message: {
      Text("선택한 매핑이 미니 키보드의 비휘발성 메모리에 기록됩니다. 현재 설정은 먼저 자동으로 백업합니다.")
    }
  }

  private var header: some View {
    HStack(spacing: 14) {
      Image(systemName: "keyboard.badge.ellipsis")
        .font(.system(size: 27, weight: .medium))
        .foregroundStyle(.tint)
        .frame(width: 44, height: 44)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))

      VStack(alignment: .leading, spacing: 3) {
        Text("Mini Keyboard Mapper")
          .font(.title2.weight(.semibold))
        HStack(spacing: 6) {
          Circle()
            .fill(viewModel.isConnected ? Color.green : Color.secondary)
            .frame(width: 7, height: 7)
          Text(viewModel.connectionTitle)
            .foregroundStyle(viewModel.isConnected ? Color.green : Color.secondary)
          if let detail = viewModel.deviceDetail {
            Text("· \(detail)")
              .foregroundStyle(.secondary)
          }
        }
        .font(.caption)
      }

      Spacer()

      if viewModel.isBusy {
        ProgressView()
          .controlSize(.small)
      }

      Button {
        viewModel.reload()
      } label: {
        Label("다시 읽기", systemImage: "arrow.clockwise")
      }
      .disabled(!viewModel.canReload)

      Button {
        confirmsSave = true
      } label: {
        Label("장치에 저장", systemImage: "square.and.arrow.down")
      }
      .buttonStyle(.borderedProminent)
      .disabled(!viewModel.canSave)
    }
    .padding(.horizontal, 22)
    .padding(.vertical, 16)
  }

  @ViewBuilder
  private var content: some View {
    if viewModel.hasLoadedMappings {
      VStack(spacing: 0) {
        HStack {
          Picker("레이어", selection: $viewModel.selectedLayer) {
            Text("레이어 1").tag(UInt8(1))
            Text("레이어 2").tag(UInt8(2))
            Text("레이어 3").tag(UInt8(3))
          }
          .pickerStyle(.segmented)
          .frame(maxWidth: 410)

          Spacer()

          if viewModel.hasUnsavedChanges {
            Label("저장하지 않은 변경 사항", systemImage: "circle.fill")
              .labelStyle(.titleAndIcon)
              .font(.caption)
              .foregroundStyle(.orange)
          }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)

        ScrollView {
          LazyVStack(spacing: 10) {
            ForEach(ControlChoice.all) { control in
              MappingRow(
                control: control,
                mapping: Binding(
                  get: { viewModel.mapping(for: control) },
                  set: { viewModel.setMapping($0, for: control) }
                ),
                isModified: viewModel.isModified(control)
              )
            }
          }
          .padding(.horizontal, 22)
          .padding(.bottom, 18)
        }
      }
      .disabled(viewModel.isBusy)
    } else {
      VStack(spacing: 12) {
        Spacer()
        Image(systemName: viewModel.isConnected ? "arrow.down.doc" : "cable.connector")
          .font(.system(size: 38, weight: .light))
          .foregroundStyle(.secondary)
        Text(viewModel.isConnected ? "매핑을 읽는 중" : "미니 키보드를 연결해 주세요")
          .font(.title3.weight(.semibold))
        Text(
          viewModel.isConnected
            ? "3개 레이어의 설정을 장치에서 안전하게 읽고 있습니다."
            : "USB 장치 514C:8851의 설정 인터페이스를 기다리고 있습니다."
        )
        .foregroundStyle(.secondary)
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(alignment: .top, spacing: 8) {
        Image(
          systemName: viewModel.statusIsError ? "exclamationmark.triangle.fill" : "info.circle.fill"
        )
        .foregroundStyle(viewModel.statusIsError ? Color.red : Color.accentColor)
        Text(viewModel.statusMessage)
          .textSelection(.enabled)
        Spacer(minLength: 12)
      }

      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(systemName: "shield.checkered")
          .foregroundStyle(.secondary)
        Text("이 앱은 키 매핑만 읽고 씁니다. 펌웨어 플래싱이나 업그레이드 모드 명령은 사용하지 않습니다.")
          .foregroundStyle(.secondary)
      }

      if let backupURL = viewModel.lastBackupURL {
        HStack(spacing: 6) {
          Image(systemName: "externaldrive.badge.checkmark")
            .foregroundStyle(.secondary)
          Text("자동 백업: \(backupURL.path)")
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
          Button("Finder에서 보기") {
            NSWorkspace.shared.activateFileViewerSelecting([backupURL])
          }
          .buttonStyle(.link)
        }
      }
    }
    .font(.caption)
    .padding(.horizontal, 22)
    .padding(.vertical, 12)
    .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
  }
}

private struct MappingRow: View {
  let control: ControlChoice
  @Binding var mapping: EditableMapping
  let isModified: Bool

  var body: some View {
    HStack(alignment: .center, spacing: 14) {
      Image(systemName: control.symbol)
        .font(.system(size: 19, weight: .medium))
        .foregroundStyle(.tint)
        .frame(width: 36, height: 36)
        .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))

      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 5) {
          Text(control.title)
            .fontWeight(.medium)
          if isModified {
            Circle()
              .fill(.orange)
              .frame(width: 6, height: 6)
              .accessibilityLabel("변경됨")
          }
        }
        Text(control.subtitle)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      .frame(width: 118, alignment: .leading)

      Picker("동작", selection: $mapping.actionKind) {
        if mapping.actionKind == .unsupported {
          Text(MapperActionKind.unsupported.displayName).tag(MapperActionKind.unsupported)
        }
        ForEach(EditableMapping.editableActionKinds) { kind in
          Text(kind.displayName).tag(kind)
        }
      }
      .labelsHidden()
      .frame(width: 138)

      Divider()
        .frame(height: 30)

      editor
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    .overlay {
      RoundedRectangle(cornerRadius: 12)
        .stroke(isModified ? Color.orange.opacity(0.45) : Color.secondary.opacity(0.13))
    }
  }

  @ViewBuilder
  private var editor: some View {
    switch mapping.actionKind {
    case .keyboard:
      HStack(spacing: 10) {
        modifierButton("⌃", name: "Control", bit: KeyboardModifier.control)
        modifierButton("⇧", name: "Shift", bit: KeyboardModifier.shift)
        modifierButton("⌥", name: "Option", bit: KeyboardModifier.option)
        modifierButton("⌘", name: "Command", bit: KeyboardModifier.command)

        Picker("키", selection: $mapping.keycode) {
          if !KeyboardChoice.common.contains(where: { $0.id == mapping.keycode }) {
            Text(KeyboardChoice.displayName(for: mapping.keycode)).tag(mapping.keycode)
          }
          ForEach(KeyboardChoice.common) { key in
            Text(key.name).tag(key.id)
          }
        }
        .labelsHidden()
        .frame(minWidth: 145)
      }

    case .media:
      Picker("미디어 동작", selection: $mapping.consumerUsage) {
        if !ConsumerChoice.common.contains(where: { $0.id == mapping.consumerUsage }) {
          Text(ConsumerChoice.displayName(for: mapping.consumerUsage)).tag(mapping.consumerUsage)
        }
        ForEach(ConsumerChoice.common) { action in
          Label(action.name, systemImage: action.symbol).tag(action.id)
        }
      }
      .labelsHidden()
      .frame(maxWidth: 260)

    case .disabled:
      Label("이 조작은 아무 입력도 보내지 않습니다.", systemImage: "nosign")
        .foregroundStyle(.secondary)
    case .unsupported:
      Label("기존 매크로를 보존 중입니다. 다른 동작을 고르면 교체됩니다.", systemImage: "lock.shield")
        .foregroundStyle(.secondary)
    }
  }

  private func modifierButton(_ title: String, name: String, bit: UInt8) -> some View {
    let isOn = mapping.modifiers & bit != 0
    return Button {
      if isOn {
        mapping.modifiers &= ~bit
      } else {
        mapping.modifiers |= bit
      }
    } label: {
      Text(title)
        .font(.system(size: 15, weight: .semibold, design: .rounded))
        .frame(width: 26, height: 22)
    }
    .buttonStyle(.bordered)
    .tint(isOn ? .accentColor : .secondary)
    .help(name)
    .accessibilityLabel(name)
    .accessibilityValue(isOn ? "선택됨" : "선택 안 됨")
  }
}
