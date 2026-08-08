import XCTest

@testable import MiniKeyboardKit

final class MiniKeyboardProtocolTests: XCTestCase {
  func testDeviceIdentityAndControlIDs() {
    XCTAssertEqual(MiniKeyboardProtocol.vendorID, 0x514C)
    XCTAssertEqual(MiniKeyboardProtocol.productID, 0x8851)
    XCTAssertEqual(MiniKeyboardProtocol.usagePage, 0xFF00)
    XCTAssertEqual(MiniKeyboardProtocol.usage, 0x01)
    XCTAssertEqual(MiniKeyboardProtocol.reportID, 0x03)
    XCTAssertEqual(MiniKeyboardProtocol.reportLength, 65)

    XCTAssertEqual(MiniKeyboardControlPosition.left.rawValue, 0x01)
    XCTAssertEqual(MiniKeyboardControlPosition.center.rawValue, 0x02)
    XCTAssertEqual(MiniKeyboardControlPosition.right.rawValue, 0x03)
    XCTAssertEqual(MiniKeyboardControlPosition.jogCCW.rawValue, 0x10)
    XCTAssertEqual(MiniKeyboardControlPosition.jogPress.rawValue, 0x11)
    XCTAssertEqual(MiniKeyboardControlPosition.jogCW.rawValue, 0x12)
    XCTAssertEqual(MiniKeyboardLayer.allCases.map(\.rawValue), [1, 2, 3])
  }

  func testIdentityQueryAndResponseRoundTrip() throws {
    let query = MiniKeyboardProtocol.identityQuery()
    XCTAssertEqual(query.count, 65)
    XCTAssertEqual(Array(query.prefix(4)), [0x03, 0xFB, 0xFB, 0xFB])
    XCTAssertTrue(query.dropFirst(4).allSatisfy { $0 == 0 })

    var response = padded([0x03, 0xFB, 0x03, 0x01])
    response[20] = 0xA7
    let identity = try MiniKeyboardProtocol.decodeIdentity(response)

    XCTAssertEqual(identity.keyCount, 3)
    XCTAssertEqual(identity.knobCount, 1)
    XCTAssertEqual(identity.rawReport, response)
    XCTAssertEqual(MiniKeyboardProtocol.encodeIdentity(identity), response)
  }

  func testIdentityEncodeOverlaysKnownFieldsAndPreservesUnknownBytes() throws {
    var response = padded([0x03, 0xFB, 0x03, 0x01])
    response[32] = 0xCC
    var identity = try MiniKeyboardIdentity(decoding: response)
    identity.keyCount = 4
    identity.knobCount = 2

    let encoded = identity.encode()
    XCTAssertEqual(Array(encoded.prefix(4)), [0x03, 0xFB, 0x04, 0x02])
    XCTAssertEqual(encoded[32], 0xCC)
  }

  func testReadMappingsQueries() {
    let identity = MiniKeyboardIdentity(keyCount: 3, knobCount: 1)

    for layer in MiniKeyboardLayer.allCases {
      let direct = MiniKeyboardProtocol.readMappingsQuery(
        keyCount: 3, knobCount: 1, layer: layer)
      let fromIdentity = MiniKeyboardProtocol.readMappingsQuery(
        identity: identity, layer: layer)

      XCTAssertEqual(direct, fromIdentity)
      XCTAssertEqual(direct.count, 65)
      XCTAssertEqual(
        Array(direct.prefix(5)),
        [0x03, 0xFA, 0x03, 0x01, layer.rawValue])
      XCTAssertTrue(direct.dropFirst(5).allSatisfy { $0 == 0 })
    }
  }

  func testDecodesAllCapturedLayer1Reports() throws {
    let expected: [(MiniKeyboardControlPosition, MiniKeyboardAction)] = [
      (.left, .keyboard(modifiers: 0x0A, keycode: 0x1D)),
      (.center, .keyboard(modifiers: 0x08, keycode: 0x1D)),
      (.right, .keyboard(modifiers: 0x08, keycode: 0x16)),
      (.jogCCW, .consumer(usage: 0x00EA)),
      (.jogPress, .keyboard(modifiers: 0x09, keycode: 0x2C)),
      (.jogCW, .consumer(usage: 0x00E9)),
    ]

    for (report, expectedMapping) in zip(capturedLayer1Reports, expected) {
      let record = try MiniKeyboardProtocol.decodeMappingRecord(report)
      XCTAssertEqual(record.control, expectedMapping.0)
      XCTAssertEqual(record.layer, .layer1)
      XCTAssertEqual(record.action, expectedMapping.1)
      XCTAssertEqual(record.rawReport, report)

      var expectedWrite = report
      expectedWrite[1] = 0xFE
      if case .consumer = expectedMapping.1 {
        expectedWrite[10] = 0
      }
      XCTAssertEqual(record.encode(), expectedWrite)
      XCTAssertEqual(MiniKeyboardProtocol.writeReport(for: record), expectedWrite)
    }
  }

  func testKeyboardWriteReportLayout() {
    let record = MiniKeyboardMappingRecord(
      control: .center,
      layer: .layer2,
      action: .keyboard(modifiers: 0x09, keycode: 0x2C)
    )

    let report = record.encode()
    XCTAssertEqual(report.count, 65)
    XCTAssertEqual(
      Array(report.prefix(13)),
      [
        0x03, 0xFE, 0x02, 0x02, 0x01,
        0, 0, 0, 0, 0, 0x01, 0x09, 0x2C,
      ])
    XCTAssertTrue(report.dropFirst(13).allSatisfy { $0 == 0 })
  }

  func testConsumerWriteUsesLittleEndianUsage() {
    let record = MiniKeyboardMappingRecord(
      control: .jogPress,
      layer: .layer3,
      action: .consumer(usage: 0x1234)
    )

    let report = record.encode()
    XCTAssertEqual(Array(report.prefix(5)), [0x03, 0xFE, 0x11, 0x03, 0x02])
    XCTAssertEqual(report[10], 0)
    XCTAssertEqual(report[11], 0x34)
    XCTAssertEqual(report[12], 0x12)
  }

  func testConsumerDecoderAcceptsBothKnownReadCountFormsAndWritesZero() throws {
    for count: UInt8 in [0, 1] {
      var report = padded([0x03, 0xFA, 0x10, 0x01, 0x02])
      report[10] = count
      report[11] = 0xCD
      report[12] = 0xAB

      let record = try MiniKeyboardMappingRecord(decoding: report)
      XCTAssertEqual(record.action, .consumer(usage: 0xABCD))
      XCTAssertEqual(record.encode()[10], 0)
    }
  }

  func testModifierOnlyKeyboardActionUsesZeroSequenceCount() throws {
    let record = MiniKeyboardMappingRecord(
      control: .left,
      layer: .layer2,
      action: .keyboard(modifiers: 0x08, keycode: 0)
    )
    let write = record.encode()
    XCTAssertEqual(write[10], 0)
    XCTAssertEqual(write[11], 0x08)
    XCTAssertEqual(write[12], 0)

    var readResponse = write
    readResponse[1] = 0xFA
    XCTAssertEqual(
      try MiniKeyboardMappingRecord(decoding: readResponse).action,
      .keyboard(modifiers: 0x08, keycode: 0))
  }

  func testDisabledActionEncodingAndDecoding() throws {
    var readResponse = capturedLayer1Reports[2]
    readResponse[5] = 0xA1
    readResponse[9] = 0xB2
    readResponse[40] = 0xC3
    var record = try MiniKeyboardMappingRecord(decoding: readResponse)
    record.layer = .layer3
    record.action = .disabled

    let report = record.encode()
    XCTAssertEqual(Array(report.prefix(5)), [0x03, 0xFE, 0x03, 0x03, 0x01])
    XCTAssertTrue(report.dropFirst(5).allSatisfy { $0 == 0 })

    readResponse = report
    readResponse[1] = 0xFA
    XCTAssertEqual(
      try MiniKeyboardMappingRecord(decoding: readResponse).action,
      .disabled)
  }

  func testMappingWritePreservesUnknownFieldsWhenActionChanges() throws {
    var readResponse = capturedLayer1Reports[0]
    readResponse[5] = 0x51
    readResponse[9] = 0x92
    readResponse[40] = 0xE4
    var record = try MiniKeyboardMappingRecord(decoding: readResponse)
    record.action = .consumer(usage: 0x02A5)

    let write = record.encode()
    XCTAssertEqual(write[0], 0x03)
    XCTAssertEqual(write[1], 0xFE)
    XCTAssertEqual(write[4], 0x02)
    XCTAssertEqual(write[5], 0x51)
    XCTAssertEqual(write[9], 0x92)
    XCTAssertEqual(write[11], 0xA5)
    XCTAssertEqual(write[12], 0x02)
    XCTAssertEqual(write[40], 0xE4)
  }

  func testFinishAndCommitReports() {
    let finish = MiniKeyboardProtocol.finishReport()
    let commit = MiniKeyboardProtocol.commitReport()

    XCTAssertEqual(finish.count, 65)
    XCTAssertEqual(Array(finish.prefix(3)), [0x03, 0xAA, 0xAA])
    XCTAssertTrue(finish.dropFirst(3).allSatisfy { $0 == 0 })
    XCTAssertEqual(Array(commit.prefix(4)), [0x03, 0xFD, 0xFE, 0xFF])
    XCTAssertTrue(commit.dropFirst(4).allSatisfy { $0 == 0 })
    XCTAssertEqual(
      MiniKeyboardProtocol.finishWriteReports(),
      [finish, commit, finish])
  }

  func testIdentityValidationErrors() {
    assertProtocolError(
      .invalidReportLength(expected: 65, actual: 64)
    ) {
      _ = try MiniKeyboardIdentity(decoding: [UInt8](repeating: 0, count: 64))
    }

    var report = padded([0x03, 0xFB, 0x03, 0x01])
    report[0] = 0x02
    assertProtocolError(.invalidReportID(expected: 0x03, actual: 0x02)) {
      _ = try MiniKeyboardIdentity(decoding: report)
    }

    report[0] = 0x03
    report[1] = 0xFA
    assertProtocolError(.invalidCommand(expected: 0xFB, actual: 0xFA)) {
      _ = try MiniKeyboardIdentity(decoding: report)
    }
  }

  func testMappingValidationErrors() {
    var report = capturedLayer1Reports[0]

    report[2] = 0x04
    assertMappingError(.invalidControlID(0x04), report: report)

    report = capturedLayer1Reports[0]
    report[3] = 0x04
    assertMappingError(.invalidLayer(0x04), report: report)

    report = capturedLayer1Reports[0]
    report[4] = 0x07
    assertMappingError(.invalidActionMode(0x07), report: report)

    report = capturedLayer1Reports[0]
    report[10] = 2
    assertMappingError(.invalidSequenceCount(mode: 1, count: 2), report: report)

    report = capturedLayer1Reports[3]
    report[10] = 2
    assertMappingError(.invalidSequenceCount(mode: 2, count: 2), report: report)

    report = capturedLayer1Reports[0]
    report[1] = 0xFE
    assertMappingError(
      .invalidCommand(expected: 0xFA, actual: 0xFE),
      report: report)
  }

  private var capturedLayer1Reports: [[UInt8]] {
    [
      padded([0x03, 0xFA, 0x01, 0x01, 0x01, 0, 0, 0, 0, 0, 0x01, 0x0A, 0x1D, 0, 0, 0]),
      padded([0x03, 0xFA, 0x02, 0x01, 0x01, 0, 0, 0, 0, 0, 0x01, 0x08, 0x1D, 0, 0, 0]),
      padded([0x03, 0xFA, 0x03, 0x01, 0x01, 0, 0, 0, 0, 0, 0x01, 0x08, 0x16, 0, 0, 0]),
      padded([0x03, 0xFA, 0x10, 0x01, 0x02, 0, 0, 0, 0, 0, 0x01, 0xEA, 0, 0, 0, 0]),
      padded([0x03, 0xFA, 0x11, 0x01, 0x01, 0, 0, 0, 0, 0, 0x01, 0x09, 0x2C, 0, 0, 0]),
      padded([0x03, 0xFA, 0x12, 0x01, 0x02, 0, 0, 0, 0, 0, 0x01, 0xE9, 0, 0, 0, 0]),
    ]
  }

  private func padded(_ prefix: [UInt8]) -> [UInt8] {
    prefix + [UInt8](repeating: 0, count: 65 - prefix.count)
  }

  private func assertMappingError(
    _ expected: MiniKeyboardProtocolError,
    report: [UInt8],
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    assertProtocolError(expected, file: file, line: line) {
      _ = try MiniKeyboardMappingRecord(decoding: report)
    }
  }

  private func assertProtocolError(
    _ expected: MiniKeyboardProtocolError,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ operation: () throws -> Void
  ) {
    XCTAssertThrowsError(try operation(), file: file, line: line) { error in
      XCTAssertEqual(error as? MiniKeyboardProtocolError, expected, file: file, line: line)
    }
  }
}
