import CoreFoundation
import Darwin
import Foundation
import IOKit.hid

public enum MiniKeyboardConfigurationTransportError: LocalizedError, Equatable, Sendable {
  case managerOpenFailed(code: Int32)
  case notConnected
  case disconnected
  case writeFailed(code: Int32)
  case inputReportFailed(code: Int32)
  case invalidResponseLength(actual: Int)
  case invalidIdentityResponse
  case invalidControlCounts(keyCount: Int, knobCount: Int)
  case invalidRecordLength(index: Int, actual: Int)
  case invalidRecord(index: Int)
  case responseTimedOut(layer: UInt8?, expected: Int, received: Int)
  case backupWriteFailed(message: String)
  case transactionLockFailed(message: String)
  case configurationChanged

  public var errorDescription: String? {
    switch self {
    case .managerOpenFailed(let code):
      "미니 키보드 HID 관리자를 열 수 없습니다 (\(Self.hex(code)))."
    case .notConnected:
      "미니 키보드가 연결되어 있지 않습니다."
    case .disconnected:
      "설정 작업 중 미니 키보드 연결이 해제되었습니다."
    case .writeFailed(let code):
      "미니 키보드에 설정 보고서를 보내지 못했습니다 (\(Self.hex(code)))."
    case .inputReportFailed(let code):
      "미니 키보드 설정 응답을 읽지 못했습니다 (\(Self.hex(code)))."
    case .invalidResponseLength(let actual):
      "미니 키보드가 잘못된 길이의 설정 응답을 보냈습니다 (\(actual), 필요: \(MiniKeyboardProtocol.reportLength))."
    case .invalidIdentityResponse:
      "미니 키보드 식별 응답의 형식이 올바르지 않습니다."
    case .invalidControlCounts(let keyCount, let knobCount):
      "미니 키보드가 지원하지 않는 컨트롤 수를 보고했습니다 (키 \(keyCount), 조그 \(knobCount))."
    case .invalidRecordLength(let index, let actual):
      "설정 레코드 \(index + 1)의 길이가 올바르지 않습니다 (\(actual), 필요: \(MiniKeyboardProtocol.reportLength))."
    case .invalidRecord(let index):
      "설정 레코드 \(index + 1)의 보고서 ID 또는 쓰기 명령이 올바르지 않습니다."
    case .responseTimedOut(let layer, let expected, let received):
      if let layer {
        "미니 키보드 레이어 \(layer) 읽기 시간이 초과되었습니다 (\(received)/\(expected))."
      } else {
        "미니 키보드 식별 응답 시간이 초과되었습니다."
      }
    case .backupWriteFailed(let message):
      "설정을 쓰기 전 백업을 저장하지 못했습니다: \(message)"
    case .transactionLockFailed(let message):
      "다른 앱과 미니 키보드 설정 작업을 조율할 수 없습니다: \(message)"
    case .configurationChanged:
      "미니 키보드 설정이 마지막으로 읽은 뒤 변경되었습니다. 다시 읽은 다음 저장해 주세요."
    }
  }

  private static func hex(_ value: Int32) -> String {
    String(format: "0x%08X", UInt32(bitPattern: value))
  }
}

public enum MiniKeyboardConfigurationTransportStatus: Equatable, Sendable {
  case stopped
  case waitingForDevice
  case connected
  case readingIdentity
  case readingLayer(UInt8)
  case savingBackup
  case writing(current: Int, total: Int)
  case ready
  case failed(MiniKeyboardConfigurationTransportError)
}

public struct MiniKeyboardRawIdentity: Codable, Equatable, Sendable {
  public let keyCount: UInt8
  public let knobCount: UInt8
  public let report: [UInt8]

  public init(keyCount: UInt8, knobCount: UInt8, report: [UInt8]) {
    self.keyCount = keyCount
    self.knobCount = knobCount
    self.report = report
  }
}

public struct MiniKeyboardRawLayer: Codable, Equatable, Sendable {
  public let number: UInt8
  public let records: [[UInt8]]

  public init(number: UInt8, records: [[UInt8]]) {
    self.number = number
    self.records = records
  }
}

public struct MiniKeyboardRawConfiguration: Codable, Equatable, Sendable {
  public let capturedAt: Date
  public let serialNumber: String?
  public let identity: MiniKeyboardRawIdentity
  public let layers: [MiniKeyboardRawLayer]

  public init(
    capturedAt: Date = Date(),
    serialNumber: String?,
    identity: MiniKeyboardRawIdentity,
    layers: [MiniKeyboardRawLayer]
  ) {
    self.capturedAt = capturedAt
    self.serialNumber = serialNumber
    self.identity = identity
    self.layers = layers
  }

  public var records: [[UInt8]] {
    layers.flatMap(\.records)
  }
}

/// Canonical representation used for compare-and-swap writes.
///
/// A device read may return layers and controls in any order, and mapping
/// reports use 0xFA while callers may retain an equivalent 0xFE write form.
/// Everything else in each raw mapping payload remains significant so unknown
/// firmware fields are protected from stale writes too.
struct MiniKeyboardConfigurationFingerprint: Equatable, Sendable {
  struct Mapping: Equatable, Sendable {
    let layer: UInt8
    let control: UInt8
    let payload: [UInt8]
  }

  let serialNumber: String?
  let keyCount: UInt8
  let knobCount: UInt8
  let mappings: [Mapping]

  init?(configuration: MiniKeyboardRawConfiguration) {
    let rawRecords = configuration.records
    guard rawRecords.count == 18 else { return nil }

    let expectedAddresses = Set(
      MiniKeyboardLayer.allCases.flatMap { layer in
        MiniKeyboardControlPosition.allCases.map { control in
          UInt16(layer.rawValue) << 8 | UInt16(control.rawValue)
        }
      }
    )
    var seenAddresses = Set<UInt16>()
    var canonicalMappings: [Mapping] = []
    canonicalMappings.reserveCapacity(rawRecords.count)

    for rawRecord in rawRecords {
      guard rawRecord.count == MiniKeyboardProtocol.reportLength,
        rawRecord[0] == MiniKeyboardProtocol.reportID,
        rawRecord[1] == 0xFA || rawRecord[1] == 0xFE,
        MiniKeyboardControlPosition(rawValue: rawRecord[2]) != nil,
        MiniKeyboardLayer(rawValue: rawRecord[3]) != nil
      else {
        return nil
      }

      let address = UInt16(rawRecord[3]) << 8 | UInt16(rawRecord[2])
      guard seenAddresses.insert(address).inserted else { return nil }

      var payload = rawRecord
      payload[1] = 0xFA
      canonicalMappings.append(
        Mapping(layer: rawRecord[3], control: rawRecord[2], payload: payload))
    }

    guard seenAddresses == expectedAddresses else { return nil }
    canonicalMappings.sort {
      ($0.layer, $0.control) < ($1.layer, $1.control)
    }

    serialNumber = configuration.serialNumber
    keyCount = configuration.identity.keyCount
    knobCount = configuration.identity.knobCount
    mappings = canonicalMappings
  }

  static func matches(
    expected: MiniKeyboardRawConfiguration,
    actual: MiniKeyboardRawConfiguration
  ) -> Bool {
    guard let expectedFingerprint = Self(configuration: expected),
      let actualFingerprint = Self(configuration: actual)
    else {
      return false
    }
    return expectedFingerprint == actualFingerprint
  }
}

/// Shared-access transport for the vendor-defined configuration interface.
///
/// Merely starting this transport never changes device configuration. A write
/// is possible only through `write(records:completion:)`, and that method first
/// reads all three layers and saves a recoverable JSON backup.
public final class MiniKeyboardConfigurationTransport {
  public var onConnectionChanged: ((Bool, String) -> Void)?
  public var onStatusChanged: ((MiniKeyboardConfigurationTransportStatus) -> Void)?
  public var onRawInputReport: (([UInt8]) -> Void)?
  public var onConfigurationRead:
    ((Result<MiniKeyboardRawConfiguration, MiniKeyboardConfigurationTransportError>) -> Void)?
  public var onBackupCreated: ((URL, MiniKeyboardRawConfiguration) -> Void)?

  private let stateLock = NSLock()
  private let responseCondition = NSCondition()
  private let operationQueue = DispatchQueue(
    label: "MiniKeyboardMapper.Configuration", qos: .userInitiated)
  private let inputBuffer: UnsafeMutablePointer<UInt8>
  private let automaticallyReadsOnConnect: Bool
  private let responseTimeout: TimeInterval

  private var manager: IOHIDManager?
  private var currentDevice: IOHIDDevice?
  private var currentSerialNumber: String?
  private var deviceGeneration: UInt64 = 0
  private var started = false
  private var currentStatus: MiniKeyboardConfigurationTransportStatus = .stopped
  private var storedConfiguration: MiniKeyboardRawConfiguration?
  private var storedBackupURL: URL?

  // Accessed only while responseCondition is locked.
  private var collectorGeneration: UInt64?
  private var collectedReports: [[UInt8]] = []
  private var collectorError: MiniKeyboardConfigurationTransportError?

  public init(automaticallyReadsOnConnect: Bool = true, responseTimeout: TimeInterval = 1.5) {
    self.automaticallyReadsOnConnect = automaticallyReadsOnConnect
    self.responseTimeout = max(0.1, responseTimeout)
    inputBuffer = .allocate(capacity: MiniKeyboardProtocol.reportLength)
    inputBuffer.initialize(repeating: 0, count: MiniKeyboardProtocol.reportLength)
  }

  deinit {
    stop()
    inputBuffer.deinitialize(count: MiniKeyboardProtocol.reportLength)
    inputBuffer.deallocate()
  }

  public var isConnected: Bool {
    stateLock.withMiniKeyboardLock { currentDevice != nil }
  }

  public var status: MiniKeyboardConfigurationTransportStatus {
    stateLock.withMiniKeyboardLock { currentStatus }
  }

  public var lastConfiguration: MiniKeyboardRawConfiguration? {
    stateLock.withMiniKeyboardLock { storedConfiguration }
  }

  public var lastBackupURL: URL? {
    stateLock.withMiniKeyboardLock { storedBackupURL }
  }

  public func start() {
    performOnMainSync { [self] in
      startOnMain()
    }
  }

  public func stop() {
    performOnMainSync { [self] in
      stopOnMain()
    }
  }

  public func readConfiguration(
    completion:
      @escaping (
        Result<MiniKeyboardRawConfiguration, MiniKeyboardConfigurationTransportError>
      ) -> Void
  ) {
    guard let generation = connectedGeneration() else {
      deliverReadResult(.failure(.notConnected), completion: completion)
      return
    }

    enqueueRead(generation: generation, completion: completion)
  }

  /// Writes full 65-byte reports produced by `MiniKeyboardProtocol`.
  /// Every report must include report ID 3 and the 0xFE mapping-write command.
  /// The finish sequence is appended by the transport after every record has
  /// been sent successfully.
  public func write(
    records: [[UInt8]],
    expectedConfiguration: MiniKeyboardRawConfiguration? = nil,
    completion: @escaping (Result<Void, MiniKeyboardConfigurationTransportError>) -> Void
  ) {
    if let validationError = validateWriteRecords(records) {
      deliverOnMain { completion(.failure(validationError)) }
      return
    }

    guard !records.isEmpty else {
      deliverOnMain { completion(.success(())) }
      return
    }

    guard let generation = connectedGeneration() else {
      deliverOnMain { completion(.failure(.notConnected)) }
      return
    }

    operationQueue.async { [weak self] in
      guard let self else { return }
      let result: Result<Void, MiniKeyboardConfigurationTransportError> =
        self.withConfigurationTransactionLock {
          // Refuse to alter the device unless its complete current configuration
          // has first been captured and persisted successfully. The transaction
          // lock stays held through this read, backup, and every commit report.
          let backupRead = self.performConfigurationRead(generation: generation)
          let backup: MiniKeyboardRawConfiguration
          switch backupRead {
          case .success(let configuration):
            backup = configuration
          case .failure(let error):
            return .failure(error)
          }

          if let expectedConfiguration,
            !MiniKeyboardConfigurationFingerprint.matches(
              expected: expectedConfiguration,
              actual: backup
            )
          {
            return .failure(.configurationChanged)
          }

          self.emitStatus(.savingBackup)
          let backupURL: URL
          do {
            backupURL = try self.persistBackup(backup)
          } catch {
            return .failure(.backupWriteFailed(message: error.localizedDescription))
          }

          self.stateLock.withMiniKeyboardLock {
            self.storedBackupURL = backupURL
          }
          self.deliverOnMain { [weak self] in
            self?.onBackupCreated?(backupURL, backup)
          }

          let finishReports = MiniKeyboardProtocol.finishWriteReports()
          // The tested firmware binds one mapping at a time. Each 0xFE record has
          // its own AA/commit/AA finish sequence; batching several records under a
          // single commit is not equivalent on this controller.
          let reports = records.flatMap { [$0] + finishReports }

          for (index, report) in reports.enumerated() {
            self.emitStatus(.writing(current: index + 1, total: reports.count))
            let reportResult = self.setReport(report, generation: generation)
            guard reportResult == kIOReturnSuccess else {
              let error: MiniKeyboardConfigurationTransportError =
                reportResult == kIOReturnNotOpen
                ? .disconnected : .writeFailed(code: reportResult)
              return .failure(error)
            }

            // Preserve firmware command ordering without blocking the main run loop.
            if index + 1 < reports.count {
              Thread.sleep(forTimeInterval: 0.008)
            }
          }

          self.stateLock.withMiniKeyboardLock {
            // The saved value describes the required pre-write backup, not the
            // device after programming. A subsequent read repopulates it.
            self.storedConfiguration = nil
          }
          return .success(())
        }
      self.finishWrite(result, completion: completion)
    }
  }

  fileprivate func didMatch(_ device: IOHIDDevice) {
    precondition(Thread.isMainThread)

    let shouldHandle = stateLock.withMiniKeyboardLock { started }
    guard shouldHandle else { return }

    // One preallocated input buffer must never be registered with two devices
    // at once. This product is expected to have one connected unit; additional
    // matching units remain manager-owned but are ignored by this instance.
    if stateLock.withMiniKeyboardLock({ currentDevice != nil }) {
      return
    }

    let generation = stateLock.withMiniKeyboardLock { () -> UInt64 in
      deviceGeneration &+= 1
      currentDevice = device
      currentSerialNumber =
        IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String
      return deviceGeneration
    }

    IOHIDDeviceRegisterInputReportCallback(
      device,
      inputBuffer,
      MiniKeyboardProtocol.reportLength,
      miniKeyboardConfigurationInputReportReceived,
      Unmanaged.passUnretained(self).toOpaque()
    )

    emitConnection(true, "미니 컨트롤러 연결됨")
    emitStatus(.connected)

    if automaticallyReadsOnConnect {
      enqueueRead(generation: generation) { _ in }
    }
  }

  fileprivate func didRemove(_ device: IOHIDDevice) {
    precondition(Thread.isMainThread)

    let removedCurrentDevice = stateLock.withMiniKeyboardLock { () -> Bool in
      guard let currentDevice, CFEqual(currentDevice, device) else { return false }
      self.currentDevice = nil
      currentSerialNumber = nil
      deviceGeneration &+= 1
      return true
    }

    guard removedCurrentDevice else { return }
    cancelResponseCollection(with: .disconnected)
    emitConnection(false, "미니 컨트롤러 연결 해제됨")
    emitStatus(.waitingForDevice)
  }

  fileprivate func didReceiveInputReport(
    result: IOReturn,
    reportID: UInt32,
    pointer: UnsafeMutablePointer<UInt8>,
    length: Int
  ) {
    guard result == kIOReturnSuccess else {
      let error = MiniKeyboardConfigurationTransportError.inputReportFailed(code: result)
      cancelResponseCollection(with: error)
      emitStatus(.failed(error))
      return
    }
    guard length > 0 else { return }

    let raw = Array(UnsafeBufferPointer(start: pointer, count: length))
    let report = normalizedReport(raw, reportID: reportID)
    deliverOnMain { [weak self] in
      self?.onRawInputReport?(report)
    }

    let generation = stateLock.withMiniKeyboardLock { deviceGeneration }
    responseCondition.lock()
    if collectorGeneration == generation {
      if report.count == MiniKeyboardProtocol.reportLength {
        collectedReports.append(report)
      } else {
        collectorError = .invalidResponseLength(actual: report.count)
      }
      responseCondition.broadcast()
    }
    responseCondition.unlock()
  }

  private func startOnMain() {
    precondition(Thread.isMainThread)
    guard !stateLock.withMiniKeyboardLock({ started }) else { return }
    stateLock.withMiniKeyboardLock { started = true }

    let hidManager = IOHIDManagerCreate(
      kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    manager = hidManager

    let matching: [String: Any] = [
      kIOHIDVendorIDKey as String: MiniKeyboardProtocol.vendorID,
      kIOHIDProductIDKey as String: MiniKeyboardProtocol.productID,
      kIOHIDPrimaryUsagePageKey as String: MiniKeyboardProtocol.usagePage,
      kIOHIDPrimaryUsageKey as String: MiniKeyboardProtocol.usage,
    ]
    IOHIDManagerSetDeviceMatching(hidManager, matching as CFDictionary)

    let context = Unmanaged.passUnretained(self).toOpaque()
    IOHIDManagerRegisterDeviceMatchingCallback(
      hidManager, miniKeyboardConfigurationDeviceMatched, context)
    IOHIDManagerRegisterDeviceRemovalCallback(
      hidManager, miniKeyboardConfigurationDeviceRemoved, context)
    IOHIDManagerScheduleWithRunLoop(
      hidManager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

    emitStatus(.waitingForDevice)
    let result = IOHIDManagerOpen(hidManager, IOOptionBits(kIOHIDOptionsTypeNone))
    guard result == kIOReturnSuccess else {
      IOHIDManagerUnscheduleFromRunLoop(
        hidManager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
      IOHIDManagerClose(hidManager, IOOptionBits(kIOHIDOptionsTypeNone))
      manager = nil
      stateLock.withMiniKeyboardLock { started = false }
      let error = MiniKeyboardConfigurationTransportError.managerOpenFailed(code: result)
      emitConnection(false, error.localizedDescription)
      emitStatus(.failed(error))
      return
    }
  }

  private func stopOnMain() {
    precondition(Thread.isMainThread)
    let wasStarted = stateLock.withMiniKeyboardLock { () -> Bool in
      guard started else { return false }
      started = false
      return true
    }
    guard wasStarted else { return }

    stateLock.withMiniKeyboardLock {
      currentDevice = nil
      currentSerialNumber = nil
      deviceGeneration &+= 1
    }
    cancelResponseCollection(with: .disconnected)

    if let manager {
      IOHIDManagerUnscheduleFromRunLoop(
        manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
      IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }
    manager = nil
    emitConnection(false, "미니 컨트롤러 대기 중")
    emitStatus(.stopped)
  }

  private func enqueueRead(
    generation: UInt64,
    completion:
      @escaping (
        Result<MiniKeyboardRawConfiguration, MiniKeyboardConfigurationTransportError>
      ) -> Void
  ) {
    operationQueue.async { [weak self] in
      guard let self else { return }
      let result = self.withConfigurationTransactionLock {
        self.performConfigurationRead(generation: generation)
      }
      if case .success(let configuration) = result {
        self.stateLock.withMiniKeyboardLock {
          self.storedConfiguration = configuration
        }
      }
      self.deliverReadResult(result, completion: completion)
    }
  }

  private func performConfigurationRead(
    generation: UInt64
  ) -> Result<MiniKeyboardRawConfiguration, MiniKeyboardConfigurationTransportError> {
    emitStatus(.readingIdentity)
    beginResponseCollection(generation: generation)
    defer { endResponseCollection(generation: generation) }

    let identityRequest = MiniKeyboardProtocol.identityQuery()
    let identityWrite = setReport(identityRequest, generation: generation)
    guard identityWrite == kIOReturnSuccess else {
      return .failure(
        identityWrite == kIOReturnNotOpen
          ? .disconnected : .writeFailed(code: identityWrite))
    }

    let identityReports = waitForReports(
      count: 1,
      generation: generation,
      layer: nil,
      matching: { report in
        report.count == MiniKeyboardProtocol.reportLength
          && report[0] == MiniKeyboardProtocol.reportID
          && report[1] == 0xFB
      }
    )
    let identityReport: [UInt8]
    switch identityReports {
    case .success(let reports):
      identityReport = reports[0]
    case .failure(let error):
      return .failure(error)
    }

    guard identityReport.count == MiniKeyboardProtocol.reportLength,
      identityReport[0] == MiniKeyboardProtocol.reportID,
      identityReport[1] == 0xFB
    else {
      return .failure(.invalidIdentityResponse)
    }
    let keyCount = identityReport[2]
    let knobCount = identityReport[3]
    let expectedRecords = Int(keyCount) + (3 * Int(knobCount))
    guard expectedRecords > 0, expectedRecords <= 60 else {
      return .failure(
        .invalidControlCounts(keyCount: Int(keyCount), knobCount: Int(knobCount)))
    }
    let identity = MiniKeyboardRawIdentity(
      keyCount: keyCount, knobCount: knobCount, report: identityReport)

    var layers: [MiniKeyboardRawLayer] = []
    layers.reserveCapacity(3)
    for layer: UInt8 in 1...3 {
      emitStatus(.readingLayer(layer))
      resetResponseCollection(generation: generation)
      guard let protocolLayer = MiniKeyboardLayer(rawValue: layer) else {
        return .failure(.invalidIdentityResponse)
      }
      let request = MiniKeyboardProtocol.readMappingsQuery(
        keyCount: keyCount, knobCount: knobCount, layer: protocolLayer)
      let result = setReport(request, generation: generation)
      guard result == kIOReturnSuccess else {
        return .failure(
          result == kIOReturnNotOpen ? .disconnected : .writeFailed(code: result))
      }

      let layerResult = waitForUniqueLayerReports(
        count: expectedRecords, layer: layer, generation: generation)
      switch layerResult {
      case .success(let records):
        layers.append(MiniKeyboardRawLayer(number: layer, records: records))
      case .failure(let error):
        return .failure(error)
      }
    }

    let connection = stateLock.withMiniKeyboardLock { () -> (Bool, String?) in
      guard deviceGeneration == generation, currentDevice != nil else { return (false, nil) }
      return (true, currentSerialNumber)
    }
    guard connection.0 else { return .failure(.disconnected) }
    emitStatus(.ready)
    return .success(
      MiniKeyboardRawConfiguration(
        serialNumber: connection.1, identity: identity, layers: layers))
  }

  private func waitForUniqueLayerReports(
    count: Int,
    layer: UInt8,
    generation: UInt64
  ) -> Result<[[UInt8]], MiniKeyboardConfigurationTransportError> {
    let deadline = Date().addingTimeInterval(responseTimeout)
    var records: [[UInt8]] = []
    var physicalIDs = Set<UInt8>()

    while records.count < count {
      let next = waitForReports(
        count: 1,
        generation: generation,
        layer: layer,
        deadline: deadline,
        receivedCount: records.count,
        expectedTotal: count,
        matching: { report in
          report.count == MiniKeyboardProtocol.reportLength
            && report[0] == MiniKeyboardProtocol.reportID
            && report[1] == 0xFA
            && report[3] == layer
            && !physicalIDs.contains(report[2])
        }
      )
      switch next {
      case .success(let report):
        physicalIDs.insert(report[0][2])
        records.append(report[0])
      case .failure(let error):
        return .failure(error)
      }
    }
    return .success(records)
  }

  private func waitForReports(
    count: Int,
    generation: UInt64,
    layer: UInt8?,
    deadline: Date? = nil,
    receivedCount: Int = 0,
    expectedTotal: Int? = nil,
    matching predicate: ([UInt8]) -> Bool
  ) -> Result<[[UInt8]], MiniKeyboardConfigurationTransportError> {
    let deadline = deadline ?? Date().addingTimeInterval(responseTimeout)
    var matches: [[UInt8]] = []

    responseCondition.lock()
    defer { responseCondition.unlock() }
    while matches.count < count {
      if let collectorError {
        return .failure(collectorError)
      }
      guard collectorGeneration == generation else {
        return .failure(.disconnected)
      }

      while let index = collectedReports.firstIndex(where: predicate) {
        matches.append(collectedReports.remove(at: index))
        if matches.count == count {
          return .success(matches)
        }
      }

      let remaining = deadline.timeIntervalSinceNow
      guard remaining > 0 else {
        return .failure(
          .responseTimedOut(
            layer: layer, expected: expectedTotal ?? (count + receivedCount),
            received: matches.count + receivedCount))
      }
      responseCondition.wait(until: Date().addingTimeInterval(remaining))
    }
    return .success(matches)
  }

  private func beginResponseCollection(generation: UInt64) {
    responseCondition.lock()
    collectorGeneration = generation
    collectedReports.removeAll(keepingCapacity: true)
    collectorError = nil
    responseCondition.unlock()
  }

  private func resetResponseCollection(generation: UInt64) {
    responseCondition.lock()
    collectorGeneration = generation
    collectedReports.removeAll(keepingCapacity: true)
    collectorError = nil
    responseCondition.unlock()
  }

  private func endResponseCollection(generation: UInt64) {
    responseCondition.lock()
    if collectorGeneration == generation {
      collectorGeneration = nil
      collectedReports.removeAll(keepingCapacity: true)
      collectorError = nil
    }
    responseCondition.unlock()
  }

  private func cancelResponseCollection(with error: MiniKeyboardConfigurationTransportError) {
    responseCondition.lock()
    if collectorGeneration != nil {
      collectorError = error
      responseCondition.broadcast()
    }
    responseCondition.unlock()
  }

  private func setReport(_ report: [UInt8], generation: UInt64) -> IOReturn {
    stateLock.withMiniKeyboardLock {
      guard deviceGeneration == generation, let currentDevice else {
        return kIOReturnNotOpen
      }
      return report.withUnsafeBufferPointer { buffer in
        guard let baseAddress = buffer.baseAddress else { return kIOReturnBadArgument }
        // This device requires the full 65-byte buffer, including report ID 3,
        // even though the report ID is also supplied to IOHIDDeviceSetReport.
        return IOHIDDeviceSetReport(
          currentDevice,
          kIOHIDReportTypeOutput,
          CFIndex(MiniKeyboardProtocol.reportID),
          baseAddress,
          MiniKeyboardProtocol.reportLength
        )
      }
    }
  }

  private func validateWriteRecords(
    _ records: [[UInt8]]
  ) -> MiniKeyboardConfigurationTransportError? {
    for (index, record) in records.enumerated() {
      guard record.count == MiniKeyboardProtocol.reportLength else {
        return .invalidRecordLength(index: index, actual: record.count)
      }
      guard record[0] == MiniKeyboardProtocol.reportID, record[1] == 0xFE else {
        return .invalidRecord(index: index)
      }
    }
    return nil
  }

  private func normalizedReport(_ raw: [UInt8], reportID: UInt32) -> [UInt8] {
    let byteReportID = UInt8(truncatingIfNeeded: reportID)
    if raw.count == MiniKeyboardProtocol.reportLength {
      return raw
    }
    if reportID != 0, raw.count == MiniKeyboardProtocol.reportLength - 1 {
      return [byteReportID] + raw
    }
    return raw
  }

  private func connectedGeneration() -> UInt64? {
    stateLock.withMiniKeyboardLock {
      currentDevice == nil ? nil : deviceGeneration
    }
  }

  /// Serializes complete configuration transactions across Macaron Control and
  /// Mini Keyboard Mapper processes. `flock` is tied to this descriptor, so the
  /// kernel releases it automatically if the process exits or crashes.
  private func withConfigurationTransactionLock<T>(
    _ body: () -> Result<T, MiniKeyboardConfigurationTransportError>
  ) -> Result<T, MiniKeyboardConfigurationTransportError> {
    let lockURL: URL
    do {
      lockURL = try Self.configurationTransactionLockURL()
    } catch {
      return .failure(.transactionLockFailed(message: error.localizedDescription))
    }

    let descriptor = lockURL.withUnsafeFileSystemRepresentation { path in
      guard let path else { return Int32(-1) }
      return Darwin.open(
        path,
        O_CREAT | O_RDWR | O_CLOEXEC,
        mode_t(S_IRUSR | S_IWUSR)
      )
    }
    guard descriptor >= 0 else {
      return .failure(.transactionLockFailed(message: Self.currentPOSIXErrorDescription()))
    }
    defer { Darwin.close(descriptor) }

    while flock(descriptor, LOCK_EX) != 0 {
      guard errno == EINTR else {
        return .failure(.transactionLockFailed(message: Self.currentPOSIXErrorDescription()))
      }
    }
    defer { _ = flock(descriptor, LOCK_UN) }

    return body()
  }

  private static func configurationTransactionLockURL() throws -> URL {
    let fileManager = FileManager.default
    guard
      let applicationSupport = fileManager.urls(
        for: .applicationSupportDirectory, in: .userDomainMask
      ).first
    else {
      throw CocoaError(.fileNoSuchFile)
    }
    let directory = applicationSupport.appendingPathComponent(
      "MiniKeyboard", isDirectory: true)
    try fileManager.createDirectory(
      at: directory,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    return directory.appendingPathComponent(
      "ConfigurationTransaction.lock", isDirectory: false)
  }

  private static func currentPOSIXErrorDescription() -> String {
    let code = errno
    return "\(String(cString: strerror(code))) (errno \(code))"
  }

  private func persistBackup(_ configuration: MiniKeyboardRawConfiguration) throws -> URL {
    let fileManager = FileManager.default
    guard
      let applicationSupport = fileManager.urls(
        for: .applicationSupportDirectory, in: .userDomainMask
      ).first
    else {
      throw CocoaError(.fileNoSuchFile)
    }
    let directory =
      applicationSupport
      .appendingPathComponent("MiniKeyboardMapper", isDirectory: true)
      .appendingPathComponent("Backups", isDirectory: true)
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
    let serial = sanitizedFileNameComponent(configuration.serialNumber ?? "unknown")
    let uniqueSuffix = UUID().uuidString.prefix(8)
    let fileName =
      "mini-keyboard-\(serial)-\(formatter.string(from: configuration.capturedAt))-\(uniqueSuffix).json"
    let url = directory.appendingPathComponent(fileName, isDirectory: false)

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(configuration).write(to: url, options: .atomic)
    return url
  }

  private func sanitizedFileNameComponent(_ value: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
    let scalars = value.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" }
    let result = String(scalars)
    return result.isEmpty ? "unknown" : result
  }

  private func deliverReadResult(
    _ result: Result<MiniKeyboardRawConfiguration, MiniKeyboardConfigurationTransportError>,
    completion:
      @escaping (
        Result<MiniKeyboardRawConfiguration, MiniKeyboardConfigurationTransportError>
      ) -> Void
  ) {
    if case .failure(let error) = result {
      emitStatus(.failed(error))
    }
    deliverOnMain { [weak self] in
      self?.onConfigurationRead?(result)
      completion(result)
    }
  }

  private func finishWrite(
    _ result: Result<Void, MiniKeyboardConfigurationTransportError>,
    completion: @escaping (Result<Void, MiniKeyboardConfigurationTransportError>) -> Void
  ) {
    switch result {
    case .success:
      emitStatus(.ready)
    case .failure(let error):
      emitStatus(.failed(error))
    }
    deliverOnMain { completion(result) }
  }

  private func emitConnection(_ connected: Bool, _ message: String) {
    deliverOnMain { [weak self] in
      self?.onConnectionChanged?(connected, message)
    }
  }

  private func emitStatus(_ status: MiniKeyboardConfigurationTransportStatus) {
    stateLock.withMiniKeyboardLock {
      currentStatus = status
    }
    deliverOnMain { [weak self] in
      self?.onStatusChanged?(status)
    }
  }

  private func deliverOnMain(_ body: @escaping () -> Void) {
    if Thread.isMainThread {
      body()
    } else {
      DispatchQueue.main.async(execute: body)
    }
  }

  private func performOnMainSync(_ body: () -> Void) {
    if Thread.isMainThread {
      body()
    } else {
      DispatchQueue.main.sync(execute: body)
    }
  }
}

private func miniKeyboardConfigurationDeviceMatched(
  context: UnsafeMutableRawPointer?,
  result: IOReturn,
  sender: UnsafeMutableRawPointer?,
  device: IOHIDDevice
) {
  guard result == kIOReturnSuccess, let context else { return }
  Unmanaged<MiniKeyboardConfigurationTransport>.fromOpaque(context)
    .takeUnretainedValue().didMatch(device)
}

private func miniKeyboardConfigurationDeviceRemoved(
  context: UnsafeMutableRawPointer?,
  result: IOReturn,
  sender: UnsafeMutableRawPointer?,
  device: IOHIDDevice
) {
  guard let context else { return }
  Unmanaged<MiniKeyboardConfigurationTransport>.fromOpaque(context)
    .takeUnretainedValue().didRemove(device)
}

private func miniKeyboardConfigurationInputReportReceived(
  context: UnsafeMutableRawPointer?,
  result: IOReturn,
  sender: UnsafeMutableRawPointer?,
  reportType: IOHIDReportType,
  reportID: UInt32,
  report: UnsafeMutablePointer<UInt8>,
  reportLength: CFIndex
) {
  guard let context else { return }
  Unmanaged<MiniKeyboardConfigurationTransport>.fromOpaque(context)
    .takeUnretainedValue()
    .didReceiveInputReport(
      result: result, reportID: reportID, pointer: report, length: reportLength)
}

extension NSLock {
  fileprivate func withMiniKeyboardLock<T>(_ body: () throws -> T) rethrows -> T {
    lock()
    defer { unlock() }
    return try body()
  }
}
