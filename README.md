# oridosa/ios

개인 iOS 테스트 앱 모음.

## 앱 목록

| 앱 | 설명 | 상태 |
| --- | --- | --- |
| [`hello-duck`](hello-duck) | 안녕, 인덕님! 무서명 `.ipa` 빌드 테스트용 SwiftUI 앱 (iOS/iPadOS 겸용) | v0.1.0 |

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
