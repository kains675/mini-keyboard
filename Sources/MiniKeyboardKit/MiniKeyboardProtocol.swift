/// The six physical actions exposed by the three-key, one-jog MINI keyboard.
public enum MiniKeyboardControlPosition: UInt8, CaseIterable, Hashable, Sendable {
  case left = 0x01
  case center = 0x02
  case right = 0x03
  case jogCCW = 0x10
  case jogPress = 0x11
  case jogCW = 0x12
}

/// One of the MINI keyboard's three onboard mapping layers.
public enum MiniKeyboardLayer: UInt8, CaseIterable, Hashable, Sendable {
  case layer1 = 1
  case layer2 = 2
  case layer3 = 3
}

/// A single keyboard, consumer-control, or intentionally empty binding.
public enum MiniKeyboardAction: Hashable, Sendable {
  case keyboard(modifiers: UInt8, keycode: UInt8)
  case consumer(usage: UInt16)
  case disabled
}

/// Structural validation failures for 65-byte MINI keyboard reports.
public enum MiniKeyboardProtocolError: Error, Equatable, Sendable {
  case invalidReportLength(expected: Int, actual: Int)
  case invalidReportID(expected: UInt8, actual: UInt8)
  case invalidCommand(expected: UInt8, actual: UInt8)
  case invalidControlID(UInt8)
  case invalidLayer(UInt8)
  case invalidActionMode(UInt8)
  case invalidSequenceCount(mode: UInt8, count: UInt8)
}

/// Counts returned by the MINI keyboard identity query.
public struct MiniKeyboardIdentity: Hashable, Sendable {
  public var keyCount: UInt8
  public var knobCount: UInt8

  /// The original 65-byte response, retained so fields not understood by this
  /// implementation survive a decode/encode cycle.
  public private(set) var rawReport: [UInt8]?

  public init(keyCount: UInt8, knobCount: UInt8) {
    self.keyCount = keyCount
    self.knobCount = knobCount
    rawReport = nil
  }

  public init(decoding report: [UInt8]) throws {
    try MiniKeyboardProtocol.validateHeader(report, command: 0xFB)
    keyCount = report[2]
    knobCount = report[3]
    rawReport = report
  }

  public func encode() -> [UInt8] {
    var report = rawReport ?? MiniKeyboardProtocol.emptyReport()
    report[0] = MiniKeyboardProtocol.reportID
    report[1] = 0xFB
    report[2] = keyCount
    report[3] = knobCount
    return report
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.keyCount == rhs.keyCount && lhs.knobCount == rhs.knobCount
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(keyCount)
    hasher.combine(knobCount)
  }
}

/// One physical control's action on one onboard layer.
public struct MiniKeyboardMappingRecord: Hashable, Identifiable, Sendable {
  public var control: MiniKeyboardControlPosition
  public var layer: MiniKeyboardLayer
  public var action: MiniKeyboardAction

  /// The original 65-byte read response. `encode()` overlays all understood
  /// fields on this template and therefore preserves currently unknown bytes.
  public private(set) var rawReport: [UInt8]?

  /// Stable within one mapping document and convenient for SwiftUI lists.
  public var id: UInt16 {
    UInt16(layer.rawValue) << 8 | UInt16(control.rawValue)
  }

  public init(
    control: MiniKeyboardControlPosition,
    layer: MiniKeyboardLayer,
    action: MiniKeyboardAction
  ) {
    self.control = control
    self.layer = layer
    self.action = action
    rawReport = nil
  }

  public init(decoding report: [UInt8]) throws {
    try MiniKeyboardProtocol.validateHeader(report, command: 0xFA)

    guard let control = MiniKeyboardControlPosition(rawValue: report[2]) else {
      throw MiniKeyboardProtocolError.invalidControlID(report[2])
    }
    guard let layer = MiniKeyboardLayer(rawValue: report[3]) else {
      throw MiniKeyboardProtocolError.invalidLayer(report[3])
    }

    let mode = report[4]
    let sequenceCount = report[10]
    let action: MiniKeyboardAction
    switch mode {
    case 1:
      switch sequenceCount {
      case 0:
        if report[11] == 0, report[12] == 0 {
          action = .disabled
        } else {
          // The exact CH57x-1 writer uses count zero for a modifier-only
          // keyboard action even though its modifier/key pair follows.
          action = .keyboard(modifiers: report[11], keycode: report[12])
        }
      case 1:
        action = .keyboard(modifiers: report[11], keycode: report[12])
      default:
        throw MiniKeyboardProtocolError.invalidSequenceCount(
          mode: mode, count: sequenceCount)
      }
    case 2:
      // This exact keyboard has been observed returning 1 here, while its
      // tested CH57x-1 writer emits 0 because media usages are not sequences.
      guard sequenceCount == 0 || sequenceCount == 1 else {
        throw MiniKeyboardProtocolError.invalidSequenceCount(
          mode: mode, count: sequenceCount)
      }
      action = .consumer(
        usage: UInt16(report[11]) | UInt16(report[12]) << 8)
    default:
      throw MiniKeyboardProtocolError.invalidActionMode(mode)
    }

    self.control = control
    self.layer = layer
    self.action = action
    rawReport = report
  }

  /// Produces a 65-byte programming report for the 0x514C:0x8851 revision.
  ///
  /// Mapping reads use command 0xFA. This revision's programming command is
  /// 0xFE and must be followed by `MiniKeyboardProtocol.finishWriteReports()`.
  /// The revision-specific programming sequence is also independently tested
  /// by the MIT-licensed ch57x-keyboard-tool implementation:
  /// https://github.com/kriomant/ch57x-keyboard-tool/blob/master/src/keyboard/k884x.rs
  public func encode() -> [UInt8] {
    var report = rawReport ?? MiniKeyboardProtocol.emptyReport()
    report[0] = MiniKeyboardProtocol.reportID
    report[1] = 0xFE
    report[2] = control.rawValue
    report[3] = layer.rawValue

    switch action {
    case .keyboard(let modifiers, let keycode):
      report[4] = 1
      report[10] = keycode == 0 && modifiers != 0 ? 0 : 1
      report[11] = modifiers
      report[12] = keycode
    case .consumer(let usage):
      report[4] = 2
      // The device may return one here when reading, but the writer tested on
      // this exact VID/PID always uses zero for a Consumer action.
      report[10] = 0
      report[11] = UInt8(truncatingIfNeeded: usage)
      report[12] = UInt8(truncatingIfNeeded: usage >> 8)
    case .disabled:
      report[4] = 1
      // Do not preserve a previous macro's delay, sequence, or payload when
      // disabling a control. A zero-length keyboard sequence is the device's
      // empty binding representation.
      for index in 5..<MiniKeyboardProtocol.reportLength {
        report[index] = 0
      }
    }

    return report
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.control == rhs.control && lhs.layer == rhs.layer && lhs.action == rhs.action
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(control)
    hasher.combine(layer)
    hasher.combine(action)
  }
}

/// Encoder and decoder for the 0x514C:0x8851 MINI keyboard vendor protocol.
///
/// Every value returned here is a complete 65-byte report including report ID
/// 3. Callers using an API that transports the report ID separately must strip
/// byte zero at that boundary rather than changing this model representation.
public enum MiniKeyboardProtocol {
  public static let vendorID = 0x514C
  public static let productID = 0x8851
  public static let usagePage = 0xFF00
  public static let usage = 0x01
  public static let reportID: UInt8 = 0x03
  public static let reportLength = 65

  public static func identityQuery() -> [UInt8] {
    report(prefix: [reportID, 0xFB, 0xFB, 0xFB])
  }

  public static func decodeIdentity(_ report: [UInt8]) throws -> MiniKeyboardIdentity {
    try MiniKeyboardIdentity(decoding: report)
  }

  public static func encodeIdentity(_ identity: MiniKeyboardIdentity) -> [UInt8] {
    identity.encode()
  }

  public static func readMappingsQuery(
    keyCount: UInt8,
    knobCount: UInt8,
    layer: MiniKeyboardLayer
  ) -> [UInt8] {
    report(prefix: [reportID, 0xFA, keyCount, knobCount, layer.rawValue])
  }

  public static func readMappingsQuery(
    identity: MiniKeyboardIdentity,
    layer: MiniKeyboardLayer
  ) -> [UInt8] {
    readMappingsQuery(
      keyCount: identity.keyCount,
      knobCount: identity.knobCount,
      layer: layer
    )
  }

  public static func decodeMappingRecord(_ report: [UInt8]) throws
    -> MiniKeyboardMappingRecord
  {
    try MiniKeyboardMappingRecord(decoding: report)
  }

  public static func writeReport(for record: MiniKeyboardMappingRecord) -> [UInt8] {
    record.encode()
  }

  public static func finishReport() -> [UInt8] {
    report(prefix: [reportID, 0xAA, 0xAA])
  }

  public static func commitReport() -> [UInt8] {
    report(prefix: [reportID, 0xFD, 0xFE, 0xFF])
  }

  /// Required terminator sequence after programming a mapping on this exact
  /// revision: finish marker, flash commit, then finish marker again.
  public static func finishWriteReports() -> [[UInt8]] {
    [finishReport(), commitReport(), finishReport()]
  }

  static func emptyReport() -> [UInt8] {
    [UInt8](repeating: 0, count: reportLength)
  }

  static func validateHeader(_ report: [UInt8], command: UInt8) throws {
    guard report.count == reportLength else {
      throw MiniKeyboardProtocolError.invalidReportLength(
        expected: reportLength, actual: report.count)
    }
    guard report[0] == reportID else {
      throw MiniKeyboardProtocolError.invalidReportID(
        expected: reportID, actual: report[0])
    }
    guard report[1] == command else {
      throw MiniKeyboardProtocolError.invalidCommand(
        expected: command, actual: report[1])
    }
  }

  private static func report(prefix: [UInt8]) -> [UInt8] {
    precondition(prefix.count <= reportLength)
    var report = emptyReport()
    report.replaceSubrange(0..<prefix.count, with: prefix)
    return report
  }
}
