import Foundation

enum MapperActionKind: String, CaseIterable, Identifiable, Codable {
  case keyboard
  case media
  case disabled
  case unsupported

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .keyboard: "키보드 단축키"
    case .media: "미디어 키"
    case .disabled: "사용 안 함"
    case .unsupported: "기존 고급 매핑"
    }
  }
}

struct EditableMapping: Equatable {
  var actionKind: MapperActionKind
  var modifiers: UInt8
  var keycode: UInt8
  var consumerUsage: UInt16

  static let disabled = EditableMapping(
    actionKind: .disabled,
    modifiers: 0,
    keycode: 0,
    consumerUsage: 0
  )

  static let editableActionKinds: [MapperActionKind] = [.keyboard, .media, .disabled]
}

struct MappingAddress: Hashable {
  let controlID: UInt8
  let layerID: UInt8
}

struct ControlChoice: Identifiable, Hashable {
  let id: UInt8
  let title: String
  let subtitle: String
  let symbol: String

  static let all: [ControlChoice] = [
    ControlChoice(
      id: 0x01, title: "왼쪽 버튼", subtitle: "버튼 1", symbol: "rectangle.leftthird.inset.filled"),
    ControlChoice(
      id: 0x02, title: "가운데 버튼", subtitle: "버튼 2", symbol: "rectangle.center.inset.filled"),
    ControlChoice(
      id: 0x03, title: "오른쪽 버튼", subtitle: "버튼 3", symbol: "rectangle.rightthird.inset.filled"),
    ControlChoice(id: 0x10, title: "조그 반시계", subtitle: "왼쪽으로 돌림", symbol: "rotate.left"),
    ControlChoice(id: 0x11, title: "조그 버튼", subtitle: "조그를 누름", symbol: "record.circle"),
    ControlChoice(id: 0x12, title: "조그 시계", subtitle: "오른쪽으로 돌림", symbol: "rotate.right"),
  ]
}

struct KeyboardChoice: Identifiable, Hashable {
  let id: UInt8
  let name: String

  static let common: [KeyboardChoice] = {
    var choices: [KeyboardChoice] = []
    choices += zip(UInt8(0x04)...UInt8(0x1D), "ABCDEFGHIJKLMNOPQRSTUVWXYZ").map {
      KeyboardChoice(id: $0.0, name: String($0.1))
    }
    choices += [
      KeyboardChoice(id: 0x1E, name: "1"),
      KeyboardChoice(id: 0x1F, name: "2"),
      KeyboardChoice(id: 0x20, name: "3"),
      KeyboardChoice(id: 0x21, name: "4"),
      KeyboardChoice(id: 0x22, name: "5"),
      KeyboardChoice(id: 0x23, name: "6"),
      KeyboardChoice(id: 0x24, name: "7"),
      KeyboardChoice(id: 0x25, name: "8"),
      KeyboardChoice(id: 0x26, name: "9"),
      KeyboardChoice(id: 0x27, name: "0"),
      KeyboardChoice(id: 0x28, name: "Return"),
      KeyboardChoice(id: 0x29, name: "Esc"),
      KeyboardChoice(id: 0x2A, name: "Delete (Backspace)"),
      KeyboardChoice(id: 0x2B, name: "Tab"),
      KeyboardChoice(id: 0x2C, name: "Space"),
      KeyboardChoice(id: 0x2D, name: "-"),
      KeyboardChoice(id: 0x2E, name: "="),
      KeyboardChoice(id: 0x2F, name: "["),
      KeyboardChoice(id: 0x30, name: "]"),
      KeyboardChoice(id: 0x31, name: "\\"),
      KeyboardChoice(id: 0x33, name: ";"),
      KeyboardChoice(id: 0x34, name: "'"),
      KeyboardChoice(id: 0x35, name: "`"),
      KeyboardChoice(id: 0x36, name: ","),
      KeyboardChoice(id: 0x37, name: "."),
      KeyboardChoice(id: 0x38, name: "/"),
      KeyboardChoice(id: 0x39, name: "Caps Lock"),
      KeyboardChoice(id: 0x3A, name: "F1"),
      KeyboardChoice(id: 0x3B, name: "F2"),
      KeyboardChoice(id: 0x3C, name: "F3"),
      KeyboardChoice(id: 0x3D, name: "F4"),
      KeyboardChoice(id: 0x3E, name: "F5"),
      KeyboardChoice(id: 0x3F, name: "F6"),
      KeyboardChoice(id: 0x40, name: "F7"),
      KeyboardChoice(id: 0x41, name: "F8"),
      KeyboardChoice(id: 0x42, name: "F9"),
      KeyboardChoice(id: 0x43, name: "F10"),
      KeyboardChoice(id: 0x44, name: "F11"),
      KeyboardChoice(id: 0x45, name: "F12"),
      KeyboardChoice(id: 0x49, name: "Insert"),
      KeyboardChoice(id: 0x4A, name: "Home"),
      KeyboardChoice(id: 0x4B, name: "Page Up"),
      KeyboardChoice(id: 0x4C, name: "Forward Delete"),
      KeyboardChoice(id: 0x4D, name: "End"),
      KeyboardChoice(id: 0x4E, name: "Page Down"),
      KeyboardChoice(id: 0x4F, name: "→"),
      KeyboardChoice(id: 0x50, name: "←"),
      KeyboardChoice(id: 0x51, name: "↓"),
      KeyboardChoice(id: 0x52, name: "↑"),
    ]
    return choices
  }()

  static func displayName(for keycode: UInt8) -> String {
    common.first(where: { $0.id == keycode })?.name
      ?? String(format: "HID 0x%02X", keycode)
  }
}

struct ConsumerChoice: Identifiable, Hashable {
  let id: UInt16
  let name: String
  let symbol: String

  static let common: [ConsumerChoice] = [
    ConsumerChoice(id: 0x00CD, name: "재생 / 일시정지", symbol: "playpause"),
    ConsumerChoice(id: 0x00B5, name: "다음 트랙", symbol: "forward.end"),
    ConsumerChoice(id: 0x00B6, name: "이전 트랙", symbol: "backward.end"),
    ConsumerChoice(id: 0x00B7, name: "정지", symbol: "stop"),
    ConsumerChoice(id: 0x00E2, name: "음소거", symbol: "speaker.slash"),
    ConsumerChoice(id: 0x00E9, name: "볼륨 올림", symbol: "speaker.plus"),
    ConsumerChoice(id: 0x00EA, name: "볼륨 내림", symbol: "speaker.minus"),
    ConsumerChoice(id: 0x006F, name: "화면 밝기 올림", symbol: "sun.max"),
    ConsumerChoice(id: 0x0070, name: "화면 밝기 내림", symbol: "sun.min"),
    ConsumerChoice(id: 0x0182, name: "즐겨찾기", symbol: "star"),
    ConsumerChoice(id: 0x0192, name: "계산기", symbol: "plus.forwardslash.minus"),
    ConsumerChoice(id: 0x019E, name: "화면 잠금", symbol: "lock"),
    ConsumerChoice(id: 0x0223, name: "웹 홈", symbol: "house"),
    ConsumerChoice(id: 0x0224, name: "웹 뒤로", symbol: "chevron.backward"),
    ConsumerChoice(id: 0x0225, name: "웹 앞으로", symbol: "chevron.forward"),
  ]

  static func displayName(for usage: UInt16) -> String {
    common.first(where: { $0.id == usage })?.name
      ?? String(format: "Consumer 0x%04X", usage)
  }
}

enum KeyboardModifier {
  static let control: UInt8 = 0x01
  static let shift: UInt8 = 0x02
  static let option: UInt8 = 0x04
  static let command: UInt8 = 0x08
}
