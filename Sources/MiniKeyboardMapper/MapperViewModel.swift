import AppKit
import Combine
import Foundation
import MiniKeyboardKit

@MainActor
final class MapperViewModel: ObservableObject {
  @Published private(set) var isConnected = false
  @Published private(set) var isBusy = false
  @Published private(set) var hasLoadedMappings = false
  @Published private(set) var connectionTitle = "미니 키보드를 기다리는 중…"
  @Published private(set) var deviceDetail: String?
  @Published private(set) var statusMessage = "USB로 미니 키보드를 연결해 주세요."
  @Published private(set) var statusIsError = false
  @Published private(set) var lastBackupURL: URL?
  @Published var selectedLayer: UInt8 = 1

  private let transport: MiniKeyboardConfigurationTransport
  private var entries: [MappingAddress: Entry] = [:]
  private var pendingVerification: [MappingAddress: MiniKeyboardMappingRecord]?
  private var loadedConfiguration: MiniKeyboardRawConfiguration?
  private var loadedConfigurationEpoch: UInt64?
  private var loadedSerialNumber: String?
  private var loadedTemporaryControlProfile = false
  private var connectionEpoch: UInt64 = 0

  init(
    transport: MiniKeyboardConfigurationTransport = MiniKeyboardConfigurationTransport(
      automaticallyReadsOnConnect: false)
  ) {
    self.transport = transport

    transport.onConnectionChanged = { [weak self] connected, message in
      Task { @MainActor in
        guard let self else { return }
        self.connectionEpoch &+= 1
        self.isConnected = connected
        self.connectionTitle = message

        if connected {
          self.statusMessage = "장치에서 현재 매핑을 읽습니다."
          self.statusIsError = false
          self.reload()
        } else {
          self.isBusy = false
          self.hasLoadedMappings = false
          self.deviceDetail = nil
          self.entries.removeAll()
          self.pendingVerification = nil
          self.clearLoadedConfiguration()
          self.loadedSerialNumber = nil
          self.loadedTemporaryControlProfile = false
          self.statusMessage = "USB 장치 514C:8851을 연결하면 자동으로 인식합니다."
          self.statusIsError = false
          self.lastBackupURL = nil
        }
      }
    }

    transport.onBackupCreated = { [weak self] url, _ in
      Task { @MainActor in
        self?.lastBackupURL = url
      }
    }

    transport.start()
  }

  deinit {
    transport.stop()
  }

  var canReload: Bool {
    isConnected && !isBusy
  }

  var hasUnsavedChanges: Bool {
    entries.values.contains(where: \.isModified)
  }

  var canSave: Bool {
    isConnected && hasLoadedMappings && hasUnsavedChanges && !isBusy
      && loadedConfiguration != nil && loadedConfigurationEpoch == connectionEpoch
  }

  func mapping(for control: ControlChoice) -> EditableMapping {
    let address = MappingAddress(controlID: control.id, layerID: selectedLayer)
    guard let entry = entries[address], let record = entry.currentRecord else {
      return .unsupported
    }
    return EditableMapping(record.action)
  }

  func setMapping(_ mapping: EditableMapping, for control: ControlChoice) {
    let address = MappingAddress(controlID: control.id, layerID: selectedLayer)
    guard var entry = entries[address], let action = mapping.protocolAction else { return }
    // Once the user begins a new edit, a snapshot from an earlier failed
    // verification must not be injected into a later unrelated reload.
    pendingVerification = nil

    if var record = entry.currentRecord {
      record.action = action
      entry.currentRecord = record
    } else {
      do {
        var template = entry.originalRawReport
        guard template.count == MiniKeyboardProtocol.reportLength else { return }
        template[0] = MiniKeyboardProtocol.reportID
        template[1] = 0xFA
        template[2] = address.controlID
        template[3] = address.layerID
        template[4] = 1
        template[10] = 0
        template[11] = 0
        template[12] = 0
        var record = try MiniKeyboardProtocol.decodeMappingRecord(template)
        record.action = action
        entry.currentRecord = record
      } catch {
        setError("이 매핑을 편집 가능한 형식으로 바꾸지 못했습니다: \(error.localizedDescription)")
        return
      }
    }

    entries[address] = entry
    objectWillChange.send()
  }

  func isModified(_ control: ControlChoice) -> Bool {
    let address = MappingAddress(controlID: control.id, layerID: selectedLayer)
    return entries[address]?.isModified ?? false
  }

  func reload() {
    guard isConnected, !isBusy else { return }
    let expectedConnectionEpoch = connectionEpoch
    isBusy = true
    statusIsError = false
    statusMessage = "3개 레이어의 현재 매핑을 읽는 중…"

    transport.readConfiguration { [weak self] result in
      Task { @MainActor in
        guard let self else { return }
        guard self.connectionEpoch == expectedConnectionEpoch else { return }
        self.isBusy = false
        switch result {
        case .success(let configuration):
          self.install(configuration)
        case .failure(let error):
          self.setError(error.localizedDescription)
        }

      }
    }
  }

  func save() {
    guard canSave else { return }
    guard
      NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.local.macaroncontrol"
      ).isEmpty
    else {
      setError("Macaron Control을 정상 종료해 독립 키맵 복원을 마친 뒤 저장해 주세요.")
      return
    }
    guard
      !loadedTemporaryControlProfile,
      !TemporaryControlProfileGuard.isActive(serialNumber: loadedSerialNumber)
    else {
      setError(
        "임시 제어 프로필이 활성 상태입니다. 컨트롤 앱에서 장치의 독립 키맵 복원이 끝난 뒤 다시 읽고 저장해 주세요."
      )
      return
    }
    guard let expectedConfiguration = loadedConfiguration,
      loadedConfigurationEpoch == connectionEpoch
    else {
      setError("현재 연결에서 읽은 전체 설정이 없습니다. 다시 읽은 다음 저장해 주세요.")
      return
    }

    let changedRecords = entries.values
      .filter(\.isModified)
      .compactMap(\.currentRecord)
      .sorted {
        ($0.layer.rawValue, $0.control.rawValue)
          < ($1.layer.rawValue, $1.control.rawValue)
      }

    guard !changedRecords.isEmpty else { return }

    pendingVerification = Dictionary(
      uniqueKeysWithValues: changedRecords.map { record in
        (
          MappingAddress(
            controlID: record.control.rawValue,
            layerID: record.layer.rawValue
          ),
          record
        )
      }
    )

    isBusy = true
    statusIsError = false
    statusMessage = "기존 설정을 백업한 뒤 \(changedRecords.count)개 매핑을 저장하는 중…"

    let reports = changedRecords.map(MiniKeyboardProtocol.writeReport(for:))
    let expectedConnectionEpoch = connectionEpoch
    transport.write(
      records: reports,
      expectedConfiguration: expectedConfiguration
    ) { [weak self] result in
      Task { @MainActor in
        guard let self else { return }
        guard self.connectionEpoch == expectedConnectionEpoch else { return }
        self.isBusy = false

        switch result {
        case .success:
          self.statusMessage = "장치 저장 완료. 기록된 값을 다시 확인합니다."
          self.reload()
        case .failure(let error):
          self.pendingVerification = nil
          self.setError(error.localizedDescription)
        }
      }
    }
  }

  private func install(_ configuration: MiniKeyboardRawConfiguration) {
    guard configuration.identity.keyCount == 3, configuration.identity.knobCount == 1 else {
      setError(
        "지원하는 3버튼·1조그 모델이 아닙니다 (버튼 \(configuration.identity.keyCount), 조그 \(configuration.identity.knobCount))."
      )
      hasLoadedMappings = false
      clearLoadedConfiguration()
      return
    }

    var nextEntries: [MappingAddress: Entry] = [:]
    var unsupportedCount = 0

    for rawReport in configuration.records {
      guard rawReport.count == MiniKeyboardProtocol.reportLength,
        rawReport[0] == MiniKeyboardProtocol.reportID,
        rawReport[1] == 0xFA,
        MiniKeyboardControlPosition(rawValue: rawReport[2]) != nil,
        MiniKeyboardLayer(rawValue: rawReport[3]) != nil
      else {
        continue
      }

      let address = MappingAddress(controlID: rawReport[2], layerID: rawReport[3])
      if let record = try? MiniKeyboardProtocol.decodeMappingRecord(rawReport),
        record.isSupportedByMapper
      {
        nextEntries[address] = Entry(
          originalRawReport: rawReport,
          originalRecord: record,
          currentRecord: record
        )
      } else {
        unsupportedCount += 1
        nextEntries[address] = Entry(
          originalRawReport: rawReport,
          originalRecord: nil,
          currentRecord: nil
        )
      }
    }

    let expectedAddresses = Set(
      MiniKeyboardLayer.allCases.flatMap { layer in
        MiniKeyboardControlPosition.allCases.map {
          MappingAddress(controlID: $0.rawValue, layerID: layer.rawValue)
        }
      }
    )
    let missingCount = expectedAddresses.subtracting(nextEntries.keys).count
    guard missingCount == 0 else {
      setError("장치 응답에서 \(missingCount)개 매핑을 찾지 못했습니다. 다시 읽어 주세요.")
      hasLoadedMappings = false
      clearLoadedConfiguration()
      return
    }

    entries = nextEntries
    loadedConfiguration = configuration
    loadedConfigurationEpoch = connectionEpoch
    loadedSerialNumber = configuration.serialNumber
    loadedTemporaryControlProfile = Self.isTemporaryControlProfile(configuration)
    hasLoadedMappings = true
    deviceDetail = [
      "514C:8851",
      configuration.serialNumber.map { "S/N \($0)" },
    ]
    .compactMap { $0 }
    .joined(separator: " · ")
    statusIsError = false

    if let expectedRecords = pendingVerification {
      pendingVerification = nil
      var mismatchedAddresses: [MappingAddress] = []

      for (address, expectedRecord) in expectedRecords {
        guard entries[address]?.currentRecord?.action == expectedRecord.action else {
          mismatchedAddresses.append(address)
          continue
        }
      }

      if !mismatchedAddresses.isEmpty {
        // Keep the requested values as modified entries so the user can retry
        // without reconstructing the edit after a failed flash commit.
        for address in mismatchedAddresses {
          guard var entry = entries[address], let expectedRecord = expectedRecords[address] else {
            continue
          }
          if var retryRecord = entry.currentRecord {
            retryRecord.action = expectedRecord.action
            entry.currentRecord = retryRecord
          } else {
            entry.currentRecord = expectedRecord
          }
          entries[address] = entry
        }
        setError(
          "저장 후 다시 읽은 값이 요청과 다른 매핑이 \(mismatchedAddresses.count)개 있습니다. 변경 사항을 유지했으니 다시 저장해 주세요."
        )
        return
      }

      statusMessage = "저장한 매핑을 장치에서 다시 읽어 확인했습니다."
      return
    }

    statusMessage =
      unsupportedCount == 0
      ? "레이어 3개, 매핑 18개를 읽었습니다. 변경한 항목만 장치에 저장됩니다."
      : "18개를 읽었습니다. 기존 고급 매핑 \(unsupportedCount)개는 선택하기 전까지 그대로 보존됩니다."
  }

  private func setError(_ message: String) {
    statusMessage = message
    statusIsError = true
  }

  private func clearLoadedConfiguration() {
    loadedConfiguration = nil
    loadedConfigurationEpoch = nil
  }

  private static func isTemporaryControlProfile(
    _ configuration: MiniKeyboardRawConfiguration
  ) -> Bool {
    let expected: [MiniKeyboardControlPosition: MiniKeyboardAction] = [
      .left: .consumer(usage: 0x00B6),
      .center: .keyboard(modifiers: 0x0F, keycode: 0x68),
      .right: .consumer(usage: 0x00B5),
      .jogCCW: .keyboard(modifiers: 0x0F, keycode: 0x69),
      .jogPress: .consumer(usage: 0x00CD),
      .jogCW: .keyboard(modifiers: 0x0F, keycode: 0x6A),
    ]
    guard configuration.records.count == 18 else { return false }
    return configuration.records.allSatisfy { rawReport in
      guard let record = try? MiniKeyboardProtocol.decodeMappingRecord(rawReport) else {
        return false
      }
      return record.action == expected[record.control]
    }
  }

  private struct Entry {
    let originalRawReport: [UInt8]
    let originalRecord: MiniKeyboardMappingRecord?
    var currentRecord: MiniKeyboardMappingRecord?

    var isModified: Bool {
      switch (originalRecord, currentRecord) {
      case (nil, nil): false
      case (nil, .some): true
      case (.some, nil): true
      case (.some(let original), .some(let current)): original != current
      }
    }
  }
}

private enum TemporaryControlProfileGuard {
  private static let preferencesDomain = "com.local.macaroncontrol"
  private static let serialsKey = "MacaronControl.MiniKeyboardTemporaryProfileSerials"
  private static let anonymousSerialToken = "<anonymous-mini-keyboard>"

  static func isActive(serialNumber: String?) -> Bool {
    guard let defaults = UserDefaults(suiteName: preferencesDomain) else { return false }
    defaults.synchronize()
    let serial = serialNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
    let token = serial.flatMap { $0.isEmpty ? nil : $0 } ?? anonymousSerialToken
    return Set(defaults.stringArray(forKey: serialsKey) ?? []).contains(token)
  }
}

extension EditableMapping {
  fileprivate static let unsupported = EditableMapping(
    actionKind: .unsupported,
    modifiers: 0,
    keycode: 0x2C,
    consumerUsage: 0x00CD
  )

  fileprivate init(_ action: MiniKeyboardAction) {
    switch action {
    case .keyboard(let modifiers, let keycode):
      self.init(
        actionKind: .keyboard,
        modifiers: modifiers,
        keycode: keycode,
        consumerUsage: 0x00CD
      )
    case .consumer(let usage):
      self.init(
        actionKind: .media,
        modifiers: 0,
        keycode: 0x2C,
        consumerUsage: usage
      )
    case .disabled:
      self.init(
        actionKind: .disabled,
        modifiers: 0,
        keycode: 0x2C,
        consumerUsage: 0x00CD
      )
    }
  }

  fileprivate var protocolAction: MiniKeyboardAction? {
    switch actionKind {
    case .keyboard:
      .keyboard(modifiers: modifiers, keycode: keycode)
    case .media:
      .consumer(usage: consumerUsage)
    case .disabled:
      .disabled
    case .unsupported:
      nil
    }
  }
}

extension MiniKeyboardMappingRecord {
  fileprivate var isSupportedByMapper: Bool {
    if case .keyboard(let modifiers, _) = action {
      // The compact editor exposes the four left-side modifier bits. Preserve
      // right-side modifier mappings as opaque advanced actions until the user
      // explicitly replaces them.
      return modifiers & 0xF0 == 0
    }
    return true
  }
}
