알리에서 구입한 mini keyboard 맥 앱이 동작 안해서 만들어 봤어요.

# Mini Keyboard Mapper for macOS

USB `VID 0x514C / PID 0x8851`인 3버튼·1조그 미니 키보드의 온보드 매핑을 설정하는 비공식 macOS 앱입니다. 별도 드라이버, 커널 확장, 관리자 권한 또는 libusb 없이 macOS의 IOKit HID 인터페이스를 사용합니다.

## 지원 기능

- 레이어 1–3의 버튼 3개와 조그 3동작을 모두 읽고 표시
- Control / Shift / Option / Command 조합과 일반 키 지정
- 재생, 트랙 이동, 음량, 밝기 등의 Consumer 미디어 키 지정
- 사용 안 함 지정
- 사용자가 **장치에 저장**을 확인할 때만 비휘발성 설정 기록
- 저장 직전 3개 레이어 전체를 JSON으로 자동 백업
- 저장 뒤 장치에서 다시 읽어 실제 기록값 검증
- 해석하지 못한 고급 매핑과 미지 바이트는 해당 항목을 바꾸기 전까지 보존

자동 백업은 다음 위치에 저장됩니다.

```text
~/Library/Application Support/MiniKeyboardMapper/Backups/
```

이 앱은 키 매핑만 읽고 씁니다. 펌웨어 플래싱이나 업그레이드 모드 명령은 사용하지 않습니다.

## 요구 사항

- macOS 13 이상
- Xcode Command Line Tools 또는 Xcode
- USB `514C:8851` 3버튼·1조그 모델

설정 인터페이스는 일반 키 입력 인터페이스와 분리되어 있으므로 키 매핑을 읽고 쓰는 데 macOS 입력 모니터링 권한은 필요하지 않습니다.

## 소스에서 빌드

```sh
git clone https://github.com/kains675/mini-keyboard.git
cd mini-keyboard
./Scripts/build-app.sh
```

앱은 다음 위치에 만들어집니다.

```text
dist/Mini Keyboard Mapper.app
```

테스트:

```sh
swift test
```

현재 빌드 스크립트는 로컬 ad-hoc 서명을 사용합니다. Finder가 처음 실행을 막으면 앱을 Control-클릭하고 **열기**를 선택하세요. 일반 배포용 바이너리에는 Developer ID 서명과 Apple 공증이 별도로 필요합니다.

## 안전 원칙

- 연결 또는 앱 시작만으로는 설정을 쓰지 않습니다.
- VID/PID와 vendor HID usage가 모두 일치하는 장치만 엽니다.
- 저장 전에 현재 3개 레이어 전체 백업이 실패하면 쓰기를 중단합니다.
- 변경한 매핑마다 장치가 요구하는 finish/commit 순서를 지킵니다.
- 저장 후 다시 읽은 값이 다르면 변경 사항을 유지해 재시도할 수 있게 합니다.
- 다른 컨트롤 앱이 실행 중이거나 임시 제어 프로필이 감지되면 저장을 차단합니다.
- 여러 앱의 HID 설정 트랜잭션은 공통 프로세스 잠금으로 직렬화합니다.
- 펌웨어 업데이트·플래시 삭제 명령은 구현하지 않습니다.

## 프로젝트 구조

- `Sources/MiniKeyboardKit/MiniKeyboardProtocol.swift`: 65바이트 설정 보고서 인코더와 디코더
- `Sources/MiniKeyboardKit/MiniKeyboardConfigurationTransport.swift`: USB 연결 감지, 설정 읽기, 자동 백업 및 명시적 쓰기
- `Sources/MiniKeyboardMapper/`: SwiftUI 매핑 앱
- `Tests/MiniKeyboardKitTests/`: 캡처한 보고서와 인코더의 골든 테스트

설정 프로토콜은 연결 장치에서 직접 읽은 보고서와 MIT 라이선스의 [ch57x-keyboard-tool](https://github.com/kriomant/ch57x-keyboard-tool) 중 정확한 `0x514C:0x8851` 지원 구현을 교차 확인했습니다. 관련 고지는 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)에 있습니다.

이 프로젝트는 키보드 제조사의 공식 앱이 아닙니다.
