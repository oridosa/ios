# oridosa/ios

개인 iOS 테스트 앱 모음.

## 앱 목록

| 앱 | 설명 | 상태 |
| --- | --- | --- |
| [`hello-duck`](hello-duck) | 안녕, 인덕님! 무서명 `.ipa` 빌드 테스트용 SwiftUI 앱 (iOS/iPadOS 겸용) | v0.1.0 |
| [`DuckCast`](DuckCast) | PC DuckCast 화면·소리를 받는 iOS/iPadOS 네이티브 수신기. QR 스캔 연결 · H.264/AAC 동기 재생(지터 버퍼) · 터치/마우스 패드/키보드 조종 · 아이패드 우측 사이드바 | v0.2.0 |

## DuckCast iOS/iPadOS 수신기 (v0.2.0)

PC의 DuckCast(`http://<IP>:8765/?pin=######`)가 띄우는 QR 코드를 찍으면 바로 연결되는 네이티브 수신기입니다.

- **QR 스캔 연결**: `AVCaptureSession` + `AVMetadataObject.ObjectType.qr` 로 QR(`http://IP:PORT/?pin=...`)을 읽어 host·port·PIN을 뽑고 바로 연결. 직접 입력·최근 연결 저장도 지원.
- **네이티브 영상/소리**: DuckCast의 `/ws?fmt=h264`(WebSocket fMP4, 초기화 조각 + `moof+mdat`, 1바이트 종류 접두사 `0x01/0x02/0x03`)를 앱 안에서 파싱해 `AVSampleBufferDisplayLayer`(H.264 하드웨어 디코딩)와 `AVSampleBufferAudioRenderer` + `AVSampleBufferRenderSynchronizer`(AAC)로 재생.
- **조종**: 제어 모드를 켜면 한 손가락 탭=클릭, 우클릭 모드 탭=우클릭, 길게 누른 채 끌기=드래그, 한 손가락 끌기=마우스 이동, 두 손가락 끌기=스크롤. 명령은 같은 WebSocket 위 JSON(`{"t":"c","x":..,"y":..,"b":"left"}` 등)으로 전송.
- **마우스 패드 모드(v0.2.0)**: 기본은 화면 직접 터치 그대로, 도구 바·사이드바에서 켜면 영상 위 가상 커서를 앱이 직접 그린다. 한 손가락 끌기=커서 상대 이동, 한 손가락 탭=좌클릭, 두 손가락 탭=우클릭, 두 손가락 위아래 끌기=휠 스크롤. 이동 명령은 30ms 쓰로틀하되 손을 뗀 마지막 좌표는 반드시 보낸다.
- **끊김 개선(v0.2.0)**: `AVSampleBufferDisplayLayer`와 `AVSampleBufferAudioRenderer`를 하나의 `AVSampleBufferRenderSynchronizer`에 묶어 PTS대로 부드럽게 재생한다. 150ms 지터 버퍼가 차면 출발하고, 버퍼가 마르면 멈췄다가 다시 모아 재개(목표 최대 400ms), 목표+0.5초 이상 밀리면 시계를 앞당긴다. PC가 보내는 `0x03`(다시 붙기)는 즉시 새 WebSocket으로 재접속한다.
- **시스템 키보드 입력**: `UITextField`로 iOS/iPadOS 시스템 키보드(아이패드 매직키보드 포함)를 그대로 사용. 확정된 글자는 `{"t":"s","s":"..."}`, Enter·Backspace·방향키 등은 `{"t":"k","k":"..."}`.
- **보낼 것 고르기 (PC DuckCast v0.9.0+)**: `POST /windows`(`d=list|full|back|pick`)로 PC 전체 화면·창 돌려보내기(쉬는 중)·창 선택.
- **아이패드 우측 사이드바**: 아이패드에서는 영상 왼쪽 + 오른쪽 접고 펼 수 있는 도구 사이드바, 아이폰에서는 컴팩트 플로팅 버튼 + 도구 시트.
- 연결 중 `UIApplication.shared.isIdleTimerDisabled = true` 로 화면 꺼짐을 막고, `AVRoutePickerView`로 소리 AirPlay 경로를 고를 수 있습니다(영상 전체는 iOS 제어센터 화면 미러링).

### 빌드

Codemagic `duckcast-ios` 워크플로(`codemagic.yaml`)에서 XcodeGen으로 프로젝트를 만들고 무서명 Release 아카이브를 `DuckCast-0.2.0-unsigned.ipa`로 묶습니다.

```bash
brew install xcodegen
cd DuckCast
xcodegen generate
xcodebuild -project DuckCast.xcodeproj -scheme DuckCast -configuration Release -sdk iphoneos \
  -archivePath build/DuckCast.xcarchive archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
mkdir -p build/Payload && cp -R build/DuckCast.xcarchive/Products/Applications/DuckCast.app build/Payload/
cd build && zip -r DuckCast-0.2.0-unsigned.ipa Payload
```

## hello-duck 빌드

`hello-duck`은 GitHub Actions의 macOS 러너에서 [XcodeGen](https://github.com/yonaskolb/XcodeGen)으로 `.xcodeproj`를 만들고, 무서명(`CODE_SIGNING_ALLOWED=NO`) Release 아카이브를 `.ipa`로 묶어 빌드한다.

- 워크플로우: [`.github/workflows/hello-duck.yml`](.github/workflows/hello-duck.yml)
- 트리거: `main` 푸시(`hello-duck/**`, 워크플로우 변경 시) 또는 수동 실행(`workflow_dispatch`)
- 산출물: `HelloDuck-0.1.0-unsigned.ipa` (GitHub Actions 아티팩트 + Releases 태그 `hello-duck-v0.1.0`)

## 로컬 빌드 (macOS + Xcode)

```bash
brew install xcodegen
cd hello-duck
xcodegen generate
xcodebuild -project HelloDuck.xcodeproj -scheme HelloDuck -configuration Release -sdk iphoneos \
  -archivePath build/HelloDuck.xcarchive archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
mkdir -p build/Payload && cp -R build/HelloDuck.xcarchive/Products/Applications/HelloDuck.app build/Payload/
cd build && zip -r HelloDuck-0.1.0-unsigned.ipa Payload
```
