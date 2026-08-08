import Foundation
import XCTest

@testable import MiniKeyboardKit

final class MiniKeyboardConfigurationFingerprintTests: XCTestCase {
  func testFingerprintIgnoresCaptureTimeOrderAndReadWriteCommand() throws {
    let expected = makeConfiguration(
      capturedAt: Date(timeIntervalSince1970: 1),
      command: 0xFA,
      reversesOrder: false
    )
    let reorderedWriteForm = makeConfiguration(
      capturedAt: Date(timeIntervalSince1970: 9_999),
      command: 0xFE,
      reversesOrder: true
    )

    XCTAssertEqual(
      MiniKeyboardConfigurationFingerprint(configuration: expected),
      MiniKeyboardConfigurationFingerprint(configuration: reorderedWriteForm)
    )
    XCTAssertTrue(
      MiniKeyboardConfigurationFingerprint.matches(
        expected: expected,
        actual: reorderedWriteForm
      ))
  }

  func testFingerprintDetectsSerialIdentityAndRawPayloadChanges() throws {
    let expected = makeConfiguration()

    XCTAssertFalse(
      MiniKeyboardConfigurationFingerprint.matches(
        expected: expected,
        actual: makeConfiguration(serialNumber: "different")
      ))
    XCTAssertFalse(
      MiniKeyboardConfigurationFingerprint.matches(
        expected: expected,
        actual: makeConfiguration(keyCount: 4)
      ))

    var changedLayers = expected.layers
    var changedRecords = changedLayers[0].records
    changedRecords[0][40] ^= 0x01
    changedLayers[0] = MiniKeyboardRawLayer(
      number: changedLayers[0].number,
      records: changedRecords
    )
    let changedPayload = MiniKeyboardRawConfiguration(
      capturedAt: expected.capturedAt,
      serialNumber: expected.serialNumber,
      identity: expected.identity,
      layers: changedLayers
    )

    XCTAssertFalse(
      MiniKeyboardConfigurationFingerprint.matches(
        expected: expected,
        actual: changedPayload
      ))
  }

  func testFingerprintRejectsIncompleteOrDuplicateAddressSets() throws {
    let complete = makeConfiguration()
    var incompleteLayers = complete.layers
    var incompleteRecords = incompleteLayers[0].records
    incompleteRecords.removeLast()
    incompleteLayers[0] = MiniKeyboardRawLayer(number: 1, records: incompleteRecords)
    let incomplete = MiniKeyboardRawConfiguration(
      serialNumber: complete.serialNumber,
      identity: complete.identity,
      layers: incompleteLayers
    )

    var duplicateLayers = complete.layers
    var duplicateRecords = duplicateLayers[0].records
    duplicateRecords[duplicateRecords.count - 1] = duplicateRecords[0]
    duplicateLayers[0] = MiniKeyboardRawLayer(number: 1, records: duplicateRecords)
    let duplicate = MiniKeyboardRawConfiguration(
      serialNumber: complete.serialNumber,
      identity: complete.identity,
      layers: duplicateLayers
    )

    XCTAssertNil(MiniKeyboardConfigurationFingerprint(configuration: incomplete))
    XCTAssertNil(MiniKeyboardConfigurationFingerprint(configuration: duplicate))
  }

  private func makeConfiguration(
    capturedAt: Date = Date(timeIntervalSince1970: 100),
    serialNumber: String? = "433132353134362E",
    keyCount: UInt8 = 3,
    knobCount: UInt8 = 1,
    command: UInt8 = 0xFA,
    reversesOrder: Bool = false
  ) -> MiniKeyboardRawConfiguration {
    let layers = MiniKeyboardLayer.allCases.map { layer in
      let records = MiniKeyboardControlPosition.allCases.map { control in
        var report = [UInt8](repeating: 0, count: MiniKeyboardProtocol.reportLength)
        report[0] = MiniKeyboardProtocol.reportID
        report[1] = command
        report[2] = control.rawValue
        report[3] = layer.rawValue
        report[4] = 1
        report[10] = 1
        report[12] = control.rawValue
        report[40] = layer.rawValue &+ control.rawValue
        return report
      }
      return MiniKeyboardRawLayer(
        number: layer.rawValue,
        records: reversesOrder ? Array(records.reversed()) : records
      )
    }

    var identityReport = [UInt8](repeating: 0, count: MiniKeyboardProtocol.reportLength)
    identityReport[0] = MiniKeyboardProtocol.reportID
    identityReport[1] = 0xFB
    identityReport[2] = keyCount
    identityReport[3] = knobCount
    return MiniKeyboardRawConfiguration(
      capturedAt: capturedAt,
      serialNumber: serialNumber,
      identity: MiniKeyboardRawIdentity(
        keyCount: keyCount,
        knobCount: knobCount,
        report: identityReport
      ),
      layers: reversesOrder ? Array(layers.reversed()) : layers
    )
  }
}
