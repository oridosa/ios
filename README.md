# oridosa/ios

개인 iOS 테스트 앱 모음.

## 앱 목록

| 앱 | 설명 | 상태 |
| --- | --- | --- |
| [`hello-duck`](hello-duck) | 안녕, 인덕님! 무서명 `.ipa` 빌드 테스트용 SwiftUI 앱 (iOS/iPadOS 겸용) | v0.1.0 |
| [`DuckCast`](DuckCast) | PC DuckCast 화면·소리를 받는 iOS/iPadOS 네이티브 수신기. Vision QR · 저지연/부드러움 자동 전환 · 터치 스크롤·핀치 확대 · 마우스 패드 · 외부 TV 출력 · 허락 기기 제어 · 파일 주고받기/재생목록/HLS·파일 바로 재생 · 새로고침(앱 재실행 수준) · 미니멀 엣지 바(상·하단 커스텀 단축모음 바·편집) · 오른쪽 반투명 오버레이 도구창 6장 · 클립보드 링크 재생 · 8765 화면 PIN 재생목록 · 화질 선택 · 잠금모드 · 백그라운드 AirPlay · 반응형 UI | v0.3.15 (빌드 32) |

## DuckCast iOS/iPadOS 수신기 (v0.3.15)

PC의 DuckCast(`http://<IP>:8765/?pin=######`)가 띄우는 QR 코드를 찍으면 바로 연결되는 네이티브 수신기입니다.

- **v0.3.15 빌드 32 (PC v0.10.15 `#912` 연동 — 접속 기기 관리(보기만/조종 허용·일시정지/재개·끊기) · 일시정지 대기 화면 · 보기만 모드 · 허용 작업 상태/끄기 — 2027-01-03)**:
  - **접속 기기 목록 — `hand` 는 권한, `using` 은 지금 조종 중**: `PCConnectedDevice` 가 `/state.door.devices` 의 `using`·`jobs`·`me` 도 읽는다. 배지는 `using == true` 면 **`조종 중`**, `hand == "control" && !using` 이면 **`조종 가능`**, `hand == "view"` 면 **`보기만`**, `state == "paused"` 면 **`일시정지`**, `me == true` 인 내 줄에는 **`나`** 표시가 붙는다(빌드 31이 `hand == "control"` 을 전부 `조종 중`으로 보여 주던 것을 고침).
  - **기기별 동작 단추**: 각 줄 아래에 `POST /outside d=device&id=<id>&do=view|control|pause|resume|kick`. 집 안 와이파이 앱은 **보기만 ↔ 조종 허용**(`view`/`control`) · **일시정지/재개**(`pause`/`resume`) · **끊기**(`kick`)를 모두 할 수 있고, 밖에서 들어온 앱은 지금 조종 중인(`using == true`) 기기에만 **보기만 · 일시정지 · 끊기**가 보인다(`control`·`resume` 은 PC 가 `home_only` 로 거절). 거절 사유(`no_device`·`web_off`·`home_only`·`pc_only`·`bad_request`·`paused`·`view_only`)는 PC 가 준 안내 글(없으면 짧은 한국어 문구)으로 보여 주고, 응답의 새 `devices` 목록을 바로 반영한다.
  - **내 기기(`me == true`)의 [끊기]는 한 번 묻는다**: 지금 보고 있는 이 기기를 끊으면 PC 가 연결을 바로 닫으므로 확인 알림(`이 기기를 끊을까요?`)을 띄우고, 끊으면 안내 뒤 홈으로 돌아간다(밖 주소 세션도 지운다).
  - **일시정지(`paused`)를 로그아웃으로 보지 않는다**: `/state.paused == true` · `/ws {"paused": true}` 를 받으면 연결·소켓·2초 폴링을 그대로 둔 채 화면 전체에 **`PC에서 일시정지됐어요 · 재개 대기 중`** 대기 막(`PausedShieldView`)을 띄운다. 일시정지 중에는 `/state` 가 200 에 `paused: true`(화면·대화·재생목록 칸이 빠진 작은 상태)로 오므로 상태를 통째로 덮지 않고 남은 시간·접속 기기만 조용히 갱신하며, 5초 조각 감시도 쉰다. 다른 요청의 `423 paused` 는 짧은 안내로 바꾸고, `{"paused": false}` 또는 정상 `/state` 가 오면 대기 막이 저절로 사라지고 그 자리에서 이어진다.
  - **보기만(`view_only`) 모드**: `/state.control.allowed == false` 이고 `control.why` 가 보기만 안내이거나 내 줄 `hand == "view"` 이면 `PCState.viewOnly`. 상단 바에 **`보기만`** 배지, `제어` 카드는 `보기만` 요약과 안내 문구, `클립보드` 카드는 보기만 안내를 보여 주고 클립보드·재생목록·설정 요청을 보내지 않는다(`403 view_only`). 화면(실시간 조각)과 `한 줄 대화` 는 그대로 동작한다.
  - **허용 작업 상태 + [끄기]**: `/state.door.jobs = {on, folder, busy}` 를 읽어 켜져 있을 때 `외부 연결` 카드에 `허용 작업: <폴더> (작업 중)` 한 줄과 **`[끄기]`**(`POST /outside d=jobs_off`)를 보여 준다. 켜기는 PC 에서만 된다.
  - 버전 `0.3.15` (빌드 `32`).
- **v0.3.14 빌드 31 (한 줄 대화 수정 3건 + 늘리기 상단 바 아래 시작 + 덕캐스트 가상 화살표는 TV에만 + `외부 연결` 접속 기기 목록 — 2027-01-03)**:
  - **한 줄 대화 전송 실패 뒤 글을 고치면 새 `id`**: 보내기가 실패해 적은 글이 입력칸에 남은 상태에서 **똑같은 글**을 다시 보내면 그대로 같은 `id`(UUID hex)를 재사용해 PC 가 한 번만 받게 하고, **글이 한 글자라도 바뀌면 새 `id`** 를 만든다(실패한 첫 글이 실제로는 PC 에 닿았을 때 고친 글이 같은 `id` 중복으로 말없이 버려지던 문제, 클로드 `#902`). 방이 바뀌거나 대화가 닫히면 기억한 `id` 도 잊는다.
  - **한 줄 대화 `Enter` 로 보낸 뒤에도 입력칸 포커스 유지**: `@FocusState`(`chatFocused`) 로 입력칸을 잡고, `.onSubmit` 뒤 SwiftUI 가 포커스를 놓은 다음 틱에 다시 잡아(`refocusChatField`) 연달아 이어 적을 수 있다.
  - **도구상자 재오픈·새 글 도착 때 한 줄 대화 맨 아래 자동 스크롤**: `ScrollViewReader` 의 `onAppear` 에서도 최신 줄로 내려(`scrollChatToBottom`) 도구상자를 숨겼다가 다시 열거나 `외부 연결` 카드를 펼쳐도 항상 맨 아래(최신)에서 시작하고, 새 글이 올 때마다 맨 아래로 따라간다.
  - **늘리기 모드에서도 PC 화면 맨 위가 상단 바에 가리지 않게**: `PlayerScreen` 이 넘기는 상단 바 높이(`barTopInset` = 안전 영역 + `DuckCast v0.3.14` 바 54pt)를 `PlayerSurfaceView.videoBox()` 의 `fill`(늘리기)에서도 적용해 영상이 상단 바 **아래에서 시작**한다(크롬 탭 줄·창 최소화/닫기 버튼까지 보임). 아래는 빌드 30처럼 화면 끝까지 채워 투명 플로팅 하단 단축바 뒤로 작업표시줄이 그대로 보인다. 좌표 매핑(`contentRect`·`normalized`·`clampPan`·`visibleContentRect`)도 같은 상자를 써서 터치·호버·클릭 위치가 그려지는 영상과 일치한다.
  - **덕캐스트 가상 화살표(`cursorLayer`)는 TV 외부 화면에만**: 아이패드 본체 화면에서는 그리지 않아 iPadOS 시스템 마우스 포인터 + PC 영상 속 실제 PC 커서 + 덕캐스트 화살표가 3중으로 겹치던 것을 없앴다. 블루투스 마우스 호버·마우스 패드의 가상 화살표는 `externalDisplay.updateCursor`(TV 외부 화면)로만 보낸다.
  - **`외부 연결` 카드에 접속 기기 목록(PC v0.10.15)**: `/state.api.devices == 1` · `/state.door.devices`(`[{id, kind, name, since, seen, hand, jobs, state, me}]`)가 오면 `접속 기기` 칸에 기기별 **종류(`app`→`앱`·`web_look`→`웹 검수`·`web_hand`→`웹 조종`) · 이름 · 연결 시각(`since` → `HH:mm`) · `조종 중`(`hand == "control"`)/`일시정지`(`state == "paused"`) 배지**를 보여 준다. 목록 없이 수만 오면 **`들어온 N대`** 로 보여 주고, 둘 다 없는 옛 PC(v0.10.14 이하)에서는 나오지 않는다. PC 규격 확정 전이라 `/state` root·`door`·`outside` 의 여러 키 이름(`devices`·`people`·`clients`·`viewers`·`connected`)과 `{list, count}` 꼴도 너그럽게 읽고 토큰·주소는 읽지 않는다. (기기별 조종 허용·일시정지·추방 버튼은 빌드 32에서)
  - 버전 `0.3.14` (빌드 `31`).
- **v0.3.14 빌드 30 (하단 단축모음 바 투명화·맨 아래로 내림 · 원본 비율일 때 윈도우 작업표시줄까지 다 보이게 · 상단 버전 표시 동적 읽기 — 2027-01-02)**:
  - **하단 `단축모음 바` 배경·테두리 투명화 + 한 줄 더 내림**: `padBottomBar` 의 불투명 `DuckTheme.bar` 밑판을 없애고, `BottomShortcutBarView` 의 그룹 상자(밑판·테두리·구분선)를 없애 버튼 하나하나가 은은한 반투명 캡슐(`Color.black.opacity(0.42)` + `Color.white.opacity(0.08)` 0.8pt 테두리 / 활성은 파란 캡슐)로 영상 위에 떠 있게 했다. 아이패드 `padLayout` 을 화면 전체 좌표(`GeometryReader.full.ignoresSafeArea()`)로 바꿔 하단 바를 아래 안전 영역 안(맨 아래 여백 14pt, 홈 인디케이터와 겹치지 않는 최소 여백)까지 내렸고(위 6 + 버튼 38 + 아래 14 = 58pt), 빈 틈을 누르면 아래 PC 화면이 클릭되지 않도록 이 줄만 터치를 막는다. 입력바(`inputBarBottomPadding`)·링크 재생 하단바(`bottomInset`)·`zoomBadge`·마우스 패드 버튼 여백도 새 하단 바 높이에 맞췄다.
  - **`원본 비율`일 때 윈도우 작업표시줄까지 100% 보이게 (확대·늘리기 시에는 바 뒤까지 가득)**: `PlayerSurfaceView` 에 `topBarInset`/`bottomBarInset`(`setBarInsets`)을 넣고 `videoBox()` 로 영상을 그리는 상자를 고른다 — `aspectFit`(원본 비율)이고 확대·이동 전이면 상·하단 단축모음 바 **사이의 안전 밴드**에 맞춰 16:9 PC 화면이 통째로(맨 아래 윈도우 작업표시줄까지) 들어오고, `aspectFill`(가득 채우기)·`fill`(늘리기)·핀치 확대/이동 중에는 빌드 29처럼 **화면 전체(단축모음 바 뒤·안전 영역까지)**를 기준으로 그린다. `displayLayer` 의 bounds/position 도 `videoBox()` 를 따라가며 `contentRect()`·`normalized(_:)`·`screenPoint(forNormalized:)`·`visibleContentRect()`·`clampPan()` 이 모두 같은 상자·중심을 쓰므로 터치/호버/클릭 좌표가 그려지는 영상과 정확히 일치한다. `applyZoom` 은 배율을 먼저 넣고 `clampPan` 으로 이동을 클램프한다.
  - **상단 버전 표시 하드코딩 제거**: `DuckCastAPI.appVersion` 을 `Bundle.main.infoDictionary?["CFBundleShortVersionString"]` 에서 읽도록 바꿔 `DuckCast v0.3.14` 처럼 `MARKETING_VERSION` 을 자동으로 따라가게 했다(User-Agent 도 동일).
  - 버전 `0.3.14` (빌드 `30`).
- **v0.3.14 빌드 29 (TV 미러링 화살표 커서 + 블루투스 마우스 호버 · PC 화면 조작 시 오른쪽 도구상자만 자동 숨김 · PC 화면 가득 채우기 — 2027-01-02)**:
  - **블루투스 마우스 호버(`UIHoverGestureRecognizer`) + TV 미러링 화살표**: `PlayerSurfaceView` 에 `UIHoverGestureRecognizer` 를 붙여 마우스 호버 시작/이동/종료 때 `session.cursorPoint` 를 갱신하고 `positionCursorLayer()` 로 **즉시(0ms 로컬)** 가상 화살표를 그리며, PC 로는 이동 좌표(`m`)를 기존 `queueMove` **30ms(`moveInterval = 0.03`) 쓰로틀**로 보낸다(마우스 패드 모드에서는 호버를 쓰지 않고, 손가락 터치로 전환·뷰 밖으로 나감·잠금 때 `endPointerHover` 로 안전하게 내리며 마지막 좌표는 보낸다). `positionCursorLayer()` 는 `touchpadMode || pointerHovering` 이면 `cursorLayer` 와 `externalDisplay.updateCursor(...)` 를 보여 준다 — 일반 모드(`둘 다`) TV 미러링에서도 호버 중에는 화살표가 보이고, 겹침을 막기 위해 `screenPoint(forNormalized:)` 로 확대·팬을 역/순변환해 화살표 위치를 실제 영상 좌표에 맞췄다.
  - **좌표 일관성**: 클릭·더블클릭(탭)·우클릭·휠클릭·드래그 시작·휠 직전에 아직 안 보낸 `pendingMove` 를 버리고 이번 조작 좌표를 `pointerMove` 로 먼저 반영(`preparePointerForCommand`)해, 호버와 클릭 위치가 어긋나지 않는다.
  - **PC 화면 조작 시 오른쪽 반투명 `도구상자(사이드바)`만 자동 숨김**: `PlayerSurfaceView` 의 PC 클릭·우클릭·휠클릭·드래그 시작·마우스 패드 이동/클릭·휠 스크롤에서 `session.requestSidebarCollapse()` 를 불러 오른쪽 도구창만 접는다. 위·아래 `단축모음 바` 는 자동 숨김하지 않고(인덕 님: "단축모음바는 숨기지머 그건 사용해야해") `≡` 메뉴의 `단축모음 숨기기/꺼내기` 수동 제어도 그대로다.
  - **PC 화면 가득 채우기(단축모음 바 뒤까지 확장)**: 아이패드 `padLayout` 을 `ZStack` 으로 바꿔 `VideoArea`(PC 영상 표면 + 핀치 줌/팬 + `채우기`)가 안전 영역까지 화면 바닥 가득 깔리고(`ignoresSafeArea()`), 위·아래 `단축모음 바` 는 그 위에 떠서 겹친다. 오른쪽 도구창은 바 사이(가운데 밴드)에 그대로 겹쳐 둔다. 겹친 바·홈 인디케이터를 피해 링크 재생 하단바(`bottomInset`)·확대/마우스 패드 배지(`bottomOverlayInset`)·제목 줄(`mediaHeaderTop`) 여백을 보정했고, `touchesBegan`·`normalized(_:)`·`visibleContentRect()`·`clampPan` 이 모두 전체 화면 `bounds` 기준으로 계산돼 터치/호버/클릭 좌표와 그려지는 영상이 일치한다. 링크 재생 몰입 모드 자동 숨김은 그대로다.
  - 버전 `0.3.14` (빌드 `29`).
- **v0.3.14 빌드 28 (PC v0.10.13 `#896`·`#898` 피드백 3건 — `do=open` 바로 재생 · 단축키 해제도 `off_text` 그대로 · 한 줄 대화 전송 실패 시 글·`id` 유지 — 2027-01-01)**:
  - **`POST /api/playlist do=open` 연동 (`#896`, `#898`)**: `/state.api.recent == 1` 인 새 PC 에서는 링크 바로 재생(`url`)과 복사한 영상 링크(`clip`)를 `{"do":"open","url":".."}` / `{"do":"open","clip":".."}` **한 번**으로 부른다. 임시 `최근 재생` 작업 목록을 PC 에 만들지도, 넣지도, 비우지도 않는다(답 모양과 실패 `error`·HTTP 상태는 `do=play` 와 같음). `/state.api.recent != 1` 인 옛 PC 에서만 기존 숨은 작업 목록(`최근 재생`) 폴백을 쓴다. `＋ 추가` 피커·클립보드 `추가`만 `do=add` 이다.
  - **단축키 해제 때도 `off_text` 그대로 (`#898`)**: `hotkey` 로 조종이 해제됐을 때 하드코딩 `PC에서 다시 허용해 주세요.` 대신 PC 가 보낸 `/state.control.off_text` 를 먼저 그대로 보여 준다(가림막만 걷은 첫 번째 누름은 잠기지 않아 앱에서 바로 다시 켤 수 있다는 PC 안내 포함). `off_text` 가 비어 있을 때만 기존 fallback 문구를 쓴다 — 토스트(`controlOffMessage`)·`제어` 카드 안내(`controlRevokedHint`) 모두.
  - **한 줄 대화 보내기 실패 복구 (`#898`)**: `sendChat` 이 실패하면 입력칸의 글을 지우지 않고 그대로 남기며, 다시 보낼 때 **같은 `id`**(UUID hex)를 재사용한다(PC 가 같은 `id` 를 한 번만 받음). 성공했을 때만 입력칸을 비우고 `id` 를 새로 만든다(그사이 더 적은 글이 있으면 덮어쓰지 않음).
  - 버전 `0.3.14` (빌드 `28`).
- **v0.3.14 빌드 27 (PC v0.10.13 #894/#895 확정 규격 반영 — UI 명칭 `외부 연결` 통일 · `/state.control.off_reason` 해제 안내 · 한 줄 대화(`/api/chat`) · 링크 재생 시 단축모음 바 자동 숨김 · `재생목록` 카드 개편(`recent` 5개 + `▶ 현재 재생 중` + `＋ 추가` 피커) — 2027-01-01)**:
  - **UI 명칭 통일(`밖에서 쓰기` → `외부 연결`)**: 도구창 카드 제목(`ToolCardID.outside`), 단축모음 후보/바 버튼 이름(`ShortcutBarItem.outside`), `OutsideCard` 제목·접근성 라벨·버튼(`외부 연결 끄기`·`외부 연결 상태 새로고침`·`외부 연결 QR 코드`), 프라이버시 안내(`외부 연결 중에는 프라이버시 가림막을 켤 수 없어요`), `외부 연결을 바꾸지 못했어요`, 홈 `외부 연결 이어 하기`, 연결 끊기 확인창 제목까지 모두 `외부 연결`로 통일했다.
  - **`Win+Shift+Q` 등 PC 단축키로 조종이 해제됐을 때 친절한 안내 (PC v0.10.13 확정 규격)**: `/state.control.off_reason`(`hotkey`|`pc`|`left`|`pin`|`other`)·`off_no`·`off_text` 를 읽어 `off_no` 가 **처음 받은 값은 외워 두기만** 하고 그 뒤 **커졌을 때만** 토스트한다(옛 사유·재연결 오탐 방지). `hotkey` 면 단축키(`control.stop_key`, 기본 `Win+Shift+Q`)를 짚어 **`PC 단축키(Win+Shift+Q) 등으로 조종이 해제됐어요. PC에서 다시 허용해 주세요.`**, 그 밖은 PC 가 준 `off_text` → 없으면 사유별 문구. `제어` 카드 안내·`제어 모드` 다시 누를 때·조종 명령을 보낼 때도 같은 안내를 보여 주고, 필드가 없는 옛 PC 는 예전처럼 `control.allowed` true→false 와 `privacy_info.off == "key"` 로 판단한다(허락 검증·보안 규칙은 그대로).
  - **한 줄 대화 (`/state.api.chat == 1` · `/state.chat {open,room,n}` · `GET /api/chat?since=N` · `POST /api/chat {text,id}`)**: 외부 연결이 열려 있는 동안(`chat.open == true`) 1초마다 새 한 줄만 받아 최근 50줄을 보여 주고(방 번호 `room` 이 바뀌면 `since=0` 부터 다시 받음), `외부 연결` 카드 안에 입력칸·`보내기` 를 둔다. 같은 `id`(앱이 만든 무작위 글)로 다시 보내면 PC 가 한 번만 받으며, `too_long`(300자)·`empty`·`too_fast`·`closed` 사유는 사람이 읽을 문구로 안내한다.
  - **링크 재생 중 위·아래 `단축모음 바` 함께 자동 숨김**: `PlayerScreen` 아이패드 `padBottomBar`도 상단 바와 같은 `hidesPlaybackChrome`(=`mediaActive && !mediaBarsVisible`) 값으로 투명도만 바꿔 함께 숨기고, 숨은 아래 막대 자리를 탭해도 재생 컨트롤·상단 바와 함께 돌아온다(레이아웃을 유지해 영상 크기가 튀지 않는다).
  - **`재생목록` 카드 개편 (PC v0.10.13 확정 규격 + 구 PC 폴백)**:
    - **`▶ 현재 재생 중`** 섹션 — `/state.now {id,title,list,index,number,count}` 를 우선 읽어(없으면 `/state.playlist`·`/state.title`) 강조한 테두리 상자로 보여 주고, 옆에 **`＋`(추가)** 아이콘과 목록 재생일 때만 이전/다음 버튼 배치.
    - **`최근 재생` 섹션(최대 5개 · 최신순 · 자동 유지)** — PC 가 준 `GET /api/playlists.recent [{id,kind,title,host,at}]` 를 우선 표시하고(주소 없이 `id` 로만 부름), 그 필드가 없는 옛 PC 에서는 앱의 `UserDefaults`(`duckcast.recentPlayed.v1`)에 링크 바로 재생마다 자동 기록(중복 맨 위로 · 6번째부터 가장 오래된 항목 삭제 · PC `/state.title` 로 제목 채움).
    - **`＋ 추가` 피커 시트** — `현재 재생 중`·`최근 재생` 각 항목 옆 `＋` → `내 재생목록`/사용자가 만든 재생목록 중 고르는 시트 → `do=add name=.. recent=<id>`(구 PC 폴백은 `url`·`clip`, 구버전 8766). `최근 재생` 다시 틀기는 `do=play_recent id=..`(모델에 `do=clear_recent` 도 준비).
    - **현재 재생 중 강조** — `내 재생목록`·사용자 목록 행도 지금 재생 중이면(`/state.now.list`·`index` 또는 목록 번호·제목 일치) 행 배경·테두리 강조 + `재생 중` 배지(파란 캡슐).
    - **자동 누적 없음** — 링크 바로 재생은 사용자의 `내 재생목록`·직접 만든 목록에 쌓지 않고, PC 의 숨은 작업 목록(`최근 재생`)에 지금 링크 하나만 넣어 튼다(PC 가 실제로 연 링크는 PC `recent` 에 자동 기록됨). `내 재생목록`·사용자 목록은 사용자가 `＋`로 담은 것만 남는다.
  - 버전 `0.3.14` (빌드 `27`).
- **v0.3.13 빌드 26 (PC v0.10.12 `#890` 연동 4건 · `#888` 조기 종료 1회 복구·진단 — 2027-01-01)**:
  - **PC 끄기 카운트다운 + `[취소]` (`/state.shutdown` · `POST /api/shutdown cancel=1`)**: 확인 Alert 에 「저장 안 한 프로그램이 있으면 PC가 안 꺼지고 기다릴 수 있어요」를 더하고 10초를 세는 흐름으로 맞췄다. `confirm=1` 성공(`{"ok":true,"left":10}`)해도 연결을 끊지 않고, `/state.shutdown.left > 0` 동안 화면 위 빨간 배너 **`N초 뒤 PC를 꺼요` + `[취소]`** 를 띄운다(1초마다 줄여 셈 · `PCState.shutdownLeft`). `[취소]` → `cancel=1`(성공 「PC 끄기를 취소했어요」, `reason: late` 면 「이미 끄는 중이라 취소하지 못했어요」). `/state.shutdown.error` 가 새로 생기면 토스트로 안내. PC 가 실제로 꺼져 연결이 끊겼을 때만(카운트다운 끝·`left == 0` 뒤) 재연결·실패 화면 대신 홈으로 돌아간다(「PC가 꺼져 연결이 끝났어요」). reason 코드 `bad_request`·`locked`·`failed`·`off`·`no_pin`·`outside`·`late` 문구 대응.
  - **`/state.error` 표시**: `/state` 맨 바꿉 `error` 를 `PCState.stateError` 로 파싱해 영상/링크 재생 중 새로 채워지면 토스트로 안내한다(같은 문구가 `/state` 마다 와도 한 번만 · 비었다가 다시 차면 또 안내).
  - **`current_url` secret 주소 보존**: `secret == true` 면 입력 칸에는 `host/…` 로 가려 보여 주되 원본 주소를 메모리(`secretCurrentURL`)에 기억해 두고 `[▶ 바로 재생]` 이 원본 주소로 재생 요청을 보낸다. 칸을 직접 고치거나 지우면(또는 탭하면) 기억한 원본을 버린다. 자동 채움도 가려 둔 칸을 원문으로 덮지 않는다.
  - **프라이버시 안내 개선**: `privacy_info.can == false` 면 raw `reason`(`old_windows`·`no_key` …) 대신 `privacy_info.error` 를 먼저 보여 준다. 처음 연결 직후 들어온 지난 `privacy_info.off` 는 무시하고, 변화가 새로 생겼을 때만 토스트한다.
  - **`#888` 링크 영상 조기 종료 1회 복구 · 진단 보강**: `AVPlayerItemDidPlayToEndTime` 이 왔는데 표시 시간이 전체 길이보다 3초 넘게 모자라면 끝으로 보지 않고 같은 자리에서 `reopenCurrentItem(keepPosition: true)` 를 1회 시도한다(같은 주소·같은 자리당 1회 — 다시 같은 자리에서 끝나면 종료로 인정). `hls-end` 진단 `NSLog` 에 `seekableEnd`·`waiting`(`reasonForWaitingToPlay`)·`err`(`item.errorLog()` 마지막 줄)·`interruption`(오디오 세션 끊김 경과)을 더했다.
  - 버전 `0.3.13` (빌드 `26`).
- **v0.3.13 빌드 25 (링크 재생 상단 바 함께 숨김 · `≡` 메뉴 `중지 후 시스템 종료` · 끝 조기 종료 안내 — 2027-01-01)**:
  - **링크 재생 때 상단 이름·왼쪽 `≡` 메뉴도 함께 자동 숨김**: `MediaPlayerOverlay` 제목 캡슐(+파일 재생의 닫기 ✕)과 `PlayerScreen` 상단 바(`≡`·상태·단축·도구 토글, 단축모음 바를 숨겼을 땐 플로팅 `≡`·도구 토글)가 하단 재생바와 같은 `barsVisible` 값으로 함께 사라지고, 화면(또는 숨은 상단 막대 자리)을 탭하면 위·아래 재생 컨트롤이 함께 돌아온다. 2단계 탭·3초 자동 숨김·`⌄` 가리기는 그대로. 아이패드 상단 바는 투명도만 바꿔 영상 크기가 튀지 않는다. 아이폰 도구 시트가 열려 있는 동안(`controlsPinned`)은 자동 숨김을 멈추고 컨트롤을 띄워 둔다(아이패드 도구창은 기본 열림이라 자동 숨김을 막지 않는다).
  - **`≡` 메뉴 맨 아래 `중지 후 시스템 종료` (PC v0.10.12 · `POST /api/shutdown`)**: 빨간색(destructive) 메뉴 항목, 탭 → 확인 Alert(`송출을 중지하고 PC를 종료할까요?` / `취소` / `시스템 종료`) → `POST /api/shutdown` `confirm=1`(PIN 쿠키·앱 머리말) → 성공 시 `5초 후 PC가 종료돼요` 토스트 후 세션 정리(홈 화면, `RootView` 가 홈에서도 안내 토스트 표시). `/state.api.shutdown == 1` 이 아니면 비활성 + `PC 업데이트 후 사용 가능` 작은 안내. 실수 방지를 위해 단축모음 후보에는 넣지 않았다.
  - **링크 재생이 PC 가 알려 준 길이보다 먼저 끝나면 한 번 안내**: `AVPlayerItemDidPlayToEndTime` 에서 HLS 조각 목록이 `/state.duration` 보다 1.5초 넘게 짧게 끝났으면 `영상이 23:20에서 끝났어요 · PC가 보낸 전체 길이는 24:43예요` 토스트 + `NSLog("[DuckCast] hls-end …")` 진단 한 줄. AVPlayer 는 PC 가 보낸 `index.m3u8` 조각 합까지만 재생할 수 있다 — 원인은 PC `vod.py` 쪽(`accept_end`/시크 끝 조각·`duration` 메타데이터 차이)이며, iOS 쪽 결함은 찾지 못했다.
  - 버전 `0.3.13` (빌드 `25`).
- **v0.3.13 빌드 24 (물리 마우스 휠 방향 · 블루투스 마우스 클릭-드래그 즉시 PC 드래그 — 2027-01-01)**:
  - **물리 마우스 휠 방향 수정**: `scrollWheel` 에 `invert` 를 두어, 물리 마우스 휠·트랙패드 스크롤(`scrollDriven == true`, `numberOfTouches == 0`)은 부호를 뒤집지 않고(`+delta`) 보낸다. 손가락 터치 스와이프(자연 스크롤)는 기존 `-delta` 유지. 남은 이동량(`flushScrollRemainder`)도 마지막 `invert`·배율을 기억해 같은 규약으로 보낸다. PC `control.py` `wheel()` 은 받은 `dy` 양수 = 아래로 스크롤(브라우저 `deltaY` 규약 · 윈도우 휠은 `-steps`)이라 휠을 아래로 굴리면 PC 도 아래로 스크롤된다.
  - **블루투스 마우스 클릭-드래그 즉시 PC 드래그**: `pointerDragRecognizer`(`allowedTouchTypes = [.indirectPointer]`, `minimum/maximumNumberOfTouches = 1`, `allowedScrollTypesMask = []`)를 추가해 간접 포인터 왼쪽 단추 클릭-드래그를 즉시 `dragDown → pointerMove → dragUp` 으로 보낸다(0.35초 길게 누르기 기다림 없음 · 손가락 길게 누르기는 그대로). `gestureRecognizer(_:shouldReceive:)` 로 간접 포인터 터치는 `pointerDragRecognizer` 만, `panRecognizer`·`longPressRecognizer` 는 받지 않게 해 휠 스크롤(터치 없음)은 `panRecognizer` 가 계속 받는다. 제어 꺼짐·허락 안 됨이면 안내 토스트만 띄우고 명령을 보내지 않는다. 마우스 패드 모드에서는 이 인식기를 끄고 기존 패드 끌기(가상 커서)가 맡는다.
  - 버전 `0.3.13` (빌드 `24`).
- **v0.3.13 빌드 23 (2번 미니멀 엣지 바 개편 · 상·하단 커스텀 단축모음 바 · 반투명 오버레이 도구창 6장 · `현재 주소`/`프라이버시` 연동 · 휠 스크롤 반응성 — 2027-01-01)**:
  - **2번 미니멀 엣지 바(다크 모노크롬)**: 순수 다크 모노크롬(옵시디언 블랙 `DuckTheme`) + 파란색(`Color.accentColor`) 활성 포인트 + 얇은 헤어라인 보더. 오리 마스코트·노란색 포인트는 넣지 않았다. 상단 바 왼쪽 `≡` 메뉴·상태(`● 56fps · 즉각`), 가운데 `DuckCast v0.3.13`, 오른쪽 커스텀 단축 버튼 + 도구창 토글 아이콘. 하단 바는 3그룹(탐색 / 탭 / 조작) 커스텀 단축 버튼 + `편집`.
  - **PC 화면 100% 가로 폭 유지 + 오른쪽 반투명 오버레이 도구창**: 도구창을 열어도 영상 레이아웃을 줄이거나 밀지 않고(예전 `HStack` 분할 제거), 영상 영역 오른쪽에 `.ultraThinMaterial` + 어두운 틴트의 둥근 반투명 패널로 겹쳐 띄운다. 바깥 여백/테두리 탭으로 접는 기존 UX 유지.
  - **상·하단 커스텀 단축모음 바(`UserDefaults` `duckcast.shortcutBar.*`)**: 후보 풀 30개(탐색·탭·조작 14 + 입력·제어 4 + 화면·전환·소리 8 + 카드 바로가기 4)를 `편집` 시트에서 상단 바 / 하단 바에 넣기·빼기·순서 변경(넣으면 다른 자리에서 자동 제거). 기본 상단: `TV 출력(둘 다|TV만)` · `모니터 어둡게` · `프라이버시` · `제어 ON/OFF`. 기본 하단: `뒤로·앞으로·새로고침·주소창` | `이전 탭·다음 탭·새 탭·탭 복원·탭 닫기` | `복사·캡쳐` (+ `편집`).
  - **상·하단 바 중복 제거**: 상·하단 바에 꺼내 놓은 단축키는 `제어` 카드에서 자동으로 필터링하고, 0개 남으면 안내 한 줄을 표시한다. `≡` 메뉴 맨 위에 `단축모음 꺼내기/숨기기`(숨기면 바가 모두 사라지고 `≡`·도구 토글만 남음)와 `키보드 열기` 를 배치.
  - **가상키보드 끄기/켜기 버튼 완전 제거 · 블루투스 키보드 자동 감지**: `GCKeyboard.coalesced`/`GCKeyboardDidConnect`·`DidDisconnect` 로 블루투스 키보드가 붙어 있으면 가상키보드 자동 꺼짐, 분리되면 기본 동작. 빌드 21의 `backgroundKeyCatcher` 상시 포커스는 그대로 유지.
  - **도구창 6장 구조**: ① 제어(컴팩트 4·5·5 단축키만, 키보드·가상키보드 버튼 제외) ② 클립보드 ③ 재생목록(`[유튜브·영상 링크][현재 주소][▶ 바로 재생]` + `PC 영상`/`내 재생목록` + 지금 재생 중) ④ 파일(파일 주고받기 독립 카드) ⑤ 화면 및 소리(`화면 전환`+`화면`+`영상 모드`+`소리` 4장 통합 · TV 출력 → 전체 화면/창 선택/절전모드 → 모니터 어둡게/밝게 옆에 프라이버시 → 비율·해상도·FPS → 영상 모드 → 소리) ⑥ 밖에서 쓰기. 카드 순서 고정(기존 순서 편집 제거), `연결 정보` 카드는 `≡` 메뉴의 `QR 다시 찍기`와 화면 및 소리 안 `외부 씬:` 진단 1줄로 흡수.
  - **`현재 주소` (PC v0.10.12 · 셋톡 #883 확정 규격 가)**: `/state.api.current_url == 1` 이면 `GET /api/current_url` → 성공 시 링크 칸에 채우고 토스트, `secret == true` 면 `host/…` 로 가려 표시. `ok == false` 면 PC 가 준 `error` 를 그대로 토스트. 구버전 PC 는 `PC 덕캐스트를 v0.10.12로 업데이트하면 쓸 수 있어요` 안내.
  - **`프라이버시` (PC v0.10.12 · 확정 규격 나)**: `/state.api.privacy == 1` 이면 `POST /privacy` `on=1`/`on=0`(명시 전송 · 응답 오는 동안 로딩), `/state.screen.privacy` 로 상태 반영, `/state.screen.privacy_info` 의 `can`/`reason`/`off`(key·left·stopped·sleep·failed) 처리 — `can == false` 면 흐림+이유 안내, 밖에서 쓰기 중에는 켜기 불가(끄기만), `off` 가 새로 채워지면 짧게 토스트. 상단 바·화면 및 소리 카드에 버튼 배치.
  - **휠 스크롤 반응성 개선(추가 지시)**: `VideoSurfaceView` `WheelTuning` — 물리 마우스 휠·트랙패드 스크롤 1pt→3단위(예전 1.0), 손가락 스와이프 9pt마다 8배 `fine`(예전 18pt·4배), 마우스 패드 두 손가락 10pt마다 8배(예전 20pt·5배) · 12ms 발송 간격 제한 · 손 뗀 뒤 남은 이동량 flush · ±500단위 상한.
  - 버전 `0.3.13` (빌드 `23`).
- **v0.3.12 빌드 22 (iOS 27 외부 TV 16:9 + 아이패드 동시 출력 · 제어 버튼 컴팩트 4·5·5(복사 포함) · 마우스 가운데 단추 — 2027-01-01)**:
  - **iOS 27 외부 디스플레이 `UISceneAccessory` 등록**: iOS 27 부터 비대화형 외부 디스플레이 씬(`windowExternalDisplayNonInteractive` — AirPlay 화면 미러링·USB-C HDMI)은 자동으로 오지 않는다. `RootView` 배경에 숨은 호스트 컨트롤러(`ExternalSceneAccessoryHostController`)를 두고 `#available(iOS 27.0, *)` 에서 `UISceneAccessory.externalNonInteractive(sceneConfiguration:)` 를 `UIViewController.registerSceneAccessory(_:)` 로 등록해 `UISceneAccessoryRegistration` 을 `ExternalDisplayManager` 가 붙잡는다(Info.plist `UIApplicationSceneManifest` 와 iOS 26 이하 배선은 그대로 유지). `AppDelegate.configurationForConnecting` 은 iOS 27 부터 이 역할을 직접 설정하지 않는다. 진단 1줄에 `TV출력 둘 다 · iOS27 등록 켬/가능` 처럼 등록·가능 여부를 함께 표시한다.
  - **TV 16:9 + 아이패드 동시 출력(`둘 다` 기본) / `TV만` / `끄기` 토글**: `화면 전환` 카드에 `TV 출력` 선택을 넣었다(`UserDefaults` `duckcast.externalOutputMode` 기억). `StreamPlayer` 에 TV 전용 두 번째 `AVSampleBufferDisplayLayer`(`externalDisplayLayer`)를 두고 아이패드 레이어로 보낸 프레임의 복사본을 같은 시계(또는 즉각+무소리면 `DisplayImmediately`)로 함께 보낸다(중간에 붙으면 다음 키프레임부터, 0.5초마다 키프레임). **`둘 다`**: TV 에는 도구·테두리 없는 16:9 PC 화면만 꽉 차게, 아이패드에는 지금과 같은 화면(영상+도구)을 그대로 유지. **`TV만`**: 예전처럼 아이패드 레이어를 TV 로 옮기고 아이패드 영상 판은 비워 마우스 패드·리모컨으로 사용(발열·배터리 절약, 가상 커서도 TV 에 표시). **`끄기`**: 외부 TV 로 보내지 않음(iOS 27 은 `registration.isEnabled = false`). 링크 영상 AirPlay(`isExternalPlaybackActive`) 중에는 기존처럼 TV 를 가로채지 않는다.
  - **`제어` 카드 단축키 컴팩트 재배치(3줄 · 4 / 5 / 5 대칭)**: 큰 캡슐 버튼을 높이 34pt·아이콘 12pt·글자 10.5pt 의 컴팩트 버튼으로 줄이고, 1줄 `뒤로·앞으로·새로고침·주소창`, 2줄 `이전 탭·다음 탭·새 탭·탭 복원·탭 닫기`, 3줄 `Esc·복사·되돌리기·다시하기·캡쳐` 로 균형 있게 배치했다(라벨 `lineLimit(1)` + `minimumScaleFactor`, PC 가 허락한 키만 남김). `복사` 는 `Ctrl+C`(`{"t":"k","k":"Ctrl+C"}`)로, PC `control.py` `CHORDS` 의 `Ctrl+C` 를 보내고 누를 때 가벼운 촉각이 온다.
  - **물리 마우스 가운데(휠) 단추**: `VideoSurfaceView` 에 `buttonMaskRequired = UIEvent.ButtonMask(rawValue: 1 << 2)` 인식기를 추가 — 직접 터치 모드는 누른 자리, 마우스 패드 모드는 커서 자리로 `middleClick`(`{"t":"c","b":"middle"}`)을 보낸다.
  - 버전 `0.3.12` (빌드 `22`).
- **v0.3.12 빌드 21 (블루투스 키보드 복구 · 미러링 진단 · 비밀 글 복사 보호 — 2027-01-01)**:
  - **블루투스(하드웨어) 키보드가 PC 화면에서 안 쳐지던 문제 복구**: 원인은 PC 화면(원격 제어)에서 하드웨어 키를 받는 상시 첫 응답자가 없었던 것 — 입력바의 `DuckTextField`는 하단 입력바가 떠 있고 그 칸이 실제로 포커스를 잡았을 때만 키를 받았고(자동 입력바는 `GCKeyboard.coalesced` 감지가 될 때만 포커스, 바깥 탭·화면 탭에 바로 포커스 해제), 주소창은 네이티브 `TextField`라 늘 받았다. 이제 **제어 모드가 켜져 있는 동안 PC 화면에 숨은 하드웨어 키 수신 칸(`backgroundKeyCatcher`)을 항상 두어** 입력바가 닫혀 있어도(또는 입력바가 포커스를 못 잡았을 때도) 블루투스 키보드로 친 글자·조합키가 PC로 전달된다. 화면(PC 영상)을 눌러도 포커스를 잃지 않고(`keepsFocusOnOutsideTap`), 다른 글자 입력칸(사이드바 입력칸)의 포커스는 뺏지 않으며, 다른 앱·잠금화면·주소창에 다녀오면(`scenePhase == .active`) 첫 응답자를 다시 잡는다. 자동으로 뜬 입력바는 하드웨어 키보드 감지와 상관없이 가상키보드를 올리지 않고 하드웨어 키를 받으며(`forceVirtualKeyboardOff`), 실제 하드웨어 키가 한 번이라도 들어오면 `hardwareKeyboardConnected` 로 기억한다.
  - **AirPlay 화면 미러링 4:3 원인 진단 1줄**: `연결 정보` 카드와 `화면 전환` 카드 맨 아래에 `외부 씬: 없음` / `외부 씬: connected 1920×1080 · 창 생성됨 · AirPlay·무선` 같은 실제 외부 디스플레이 씬 진단 상태를 표시한다(`UIApplication.shared.connectedScenes` 를 직접 확인 — `ExternalDisplayManager`·`ExternalDisplaySceneDelegate`·Info.plist `UIApplicationSceneManifest` 배선 점검).
  - **비밀 글 클립보드 보호(클로드 `#871`)**: `secret == true` 인 클립보드 글을 복사할 때는 `UIPasteboard.general.setItems(..., options: [.localOnly: true, .expirationDate: +120초])` 로 이 기기에서만·2분 뒤 사라지게 복사해 같은 Apple 계정의 다른 기기(Universal Clipboard)로 퍼지지 않게 했다.
  - 버전 `0.3.12` (빌드 `21`).
- **v0.3.12 빌드 20 (백그라운드 AirPlay 유지 — 2026-12-31)**:
  - **잠금화면·다른 앱 전환에도 링크 영상 AirPlay 유지**: `Info.plist` 에 `UIBackgroundModes: [audio]` 를 넣고, 앱이 백그라운드로 갈 때 링크 영상(`AVPlayer`)이 재생 중이거나 AirPlay 외부 재생(`isExternalPlaybackActive`) 중이면 `AVPlayer` 를 일시정지하지 않고 `AVAudioSession`(`.playback` / `.moviePlayback`)을 잡아 둔다(임시 백그라운드 여유 시간 포함). 화면을 꺼도 TV 송출이 이어진다.
  - **다른 앱 소리·PC 화면 스트림과 분리**: 링크 영상이 없거나 일시정지 상태로 백그라운드에 가면 오디오 세션을 내려(`setActive(false, .notifyOthersOnDeactivation)`) 평소처럼 앱이 재워지고, PC 화면 실시간 소켓(WS)·소리는 백그라운드에서 계속 돌지 않는다. 링크 영상 AirPlay 유지 중에는 WS·폴링을 건드리지 않는다.
  - **복귀 동기화**: `applicationDidEnterBackground`/`applicationWillEnterForeground`(AppDelegate)와 `scenePhase` 를 함께 받아, 앞으로 나오면 `AVPlayerLayer` 를 다시 붙이고(`playerLayer.player` 를 복귀 때만 nil → player; 백그라운드로 갈 때는 건드리지 않는다) 진행바·재생 버튼·반복 버튼이 현재 재생 위치를 보이도록 맞춘다. PC 화면 모드로 돌아오면 오디오 세션·소리 렌더러를 다시 잡는다.
  - 버전 `0.3.12` (빌드 `20`).
- **v0.3.12 빌드 19 (실기 피드백 2026-12-31 · 클로드 `#864`/#867)**: 
  - **AirPlay 미러링 시 외부 TV 16:9 전체화면(규격 — `IMG_2553`)**: `Info.plist` 의 `UIApplicationSceneManifest → UISceneConfigurations` 에 `UIWindowSceneSessionRoleExternalDisplay`·`UIWindowSceneSessionRoleExternalDisplayNonInteractive` 를 선언하고, `AppDelegate`(`configurationForConnecting`) + `ExternalDisplaySceneDelegate` 로 **AirPlay 화면 미러링**의 외부 디스플레이 씬을 받아 TV 에 PC 영상 레이어만 16:9 로 꽉 차게 보낸다(아이패드엔 `< 도구 열기`·제어 패널 그대로). 링크 영상 AirPlay(`isExternalPlaybackActive`)·앱 안 영상 재생 중에는 외부 창을 잠시 내려 충돌하지 않는다.
  - **하단 입력칸 미리보기 바 복사 아이콘(규격 — `IMG_2552`)**: 입력바 오른쪽 키보드 아이콘 옆에 글자 없는 복사 아이콘(`doc.on.doc`) — 탭하면 입력칸 글을 `UIPasteboard.general.string` 에 복사하고 잠깐 `checkmark`.
  - **앱 `클립보드` 카드 — 규격 다(`/state.api.clipboard == 2`, 클로드 #867)**: `texts`(최근 5개 글, `secret` 항목은 `비밀일 수 있는 글 · N자` + [보기])·`images`(최신 2장 썸네일 `w=320`)·`items`(틀 수 있는 링크)를 표시하고 모두 글자 없는 복사 아이콘(`doc.on.doc` → 잠깐 `checkmark`) — 글은 `/api/clipboard/text?id=` 로 받아 `UIPasteboard.general.string`, 이미지는 원본(`w` 없이 `/api/clipboard/image?id=`)을 받아 `UIPasteboard.general.image` 에 복사. 밖 터널에서 `texts`/`images` 가 없어도 빈 배열로 안전 처리.
  - **링크 재생 화질 전환 싱크 어긋남**: 새 HLS 주소가 오면 `AVPlayer` 시계 자체를 새로 만들고(`rebuildPlayerForSwitch`) 보던 자리로 `tolerance 0` 시크 뒤 재생한다. (기존엔 같은 플레이어의 아이템만 갈아 끼워 옛 시계·오디오 타임라인이 남아 입과 영상이 어긋났고, 새로고침하면 풀렸다.)
  - **연결 끊겼다 자동 재연결 시 제어 모드 유지**: `scheduleReconnect` 에서 켜 둔 `제어 모드` 를 기억(`restoreControlWanted`)하고, 재연결 직후 PC 가 잠시 `control.allowed=false` 로 보내도 자동으로 끄지 않고 되살린다(PC 가 잠근 경우는 예외).
  - **`pendingAwaySeconds` 리셋(클로드 #864)**: 잠깐 백그라운드 갔다 왔는데 화면 소켓이 안 끊겼으면 `pendingAwaySeconds` 를 0 으로 되돌려 한참 뒤 재연결에 `away=` 가 붙지 않게.
  - **모니터 밝기/어둡게 — 규격 라(`/state.api.bright == 1`, 클로드 #867)**: `/state.screen.bright`(`on`·`level`·`busy`·`can`·`note`)를 읽어 `POST /bright`(`d=dim|back|set&level=`) 토글 + 밝기 슬라이더. `can == false` 면 `note` 와 기존 `resting` 상태 문구만 표시하고, 구버전 PC 는 기존 `resting`(대기/어두운 모드) 토글로 연결.
  - **링크 재생 반복 버튼(추가 지시)**: 하단 컨트롤 바 `반복 끔` → `전체 반복` → `한 곡 반복` → `끔`(아이콘만, `UserDefaults` 기억). 한 곡 반복은 끝나면 `seek(.zero)` 후 다시 재생, 전체 반복은 재생목록 마지막 곡이 끝나면 1번 곡부터 다시 재생한다.
  - **마우스 휠 클릭(`middle`)·새 단축키 — 규격 가(클로드 #867)**: 마우스 패드 `휠클릭` 버튼·메뉴(`{"t":"c","b":"middle"}`), `/state.control.keys` 의 `Ctrl+W`·`Ctrl+T`·`Ctrl+Shift+T`·`Ctrl+L`·`Ctrl+R`·`Ctrl+Tab`·`Ctrl+Shift+Tab` 단축키 버튼 및 아이패드 하드웨어 키보드 조합키 매핑.
  - 버전 `0.3.12` (빌드 `19`).
- **v0.3.11 빌드 18 (클로드 `#859` 규격 나·다·라)**:
  - **즉각 모드 무버퍼 즉시 표시(규격 나)**: 즉각 모드이고 초기화 조각에 소리 트랙이 없으면(`hasAudio == false`) `displayLayer` 를 `AVSampleBufferRenderSynchronizer` 에서 즉시 분리(`removeRenderer(at: .invalid)`)하고, 도착하는 모든 영상 샘플에 `DisplayImmediately` 를 달아 시계·버퍼 대기 없이 받는 즉시 표시한다. 이때 버퍼 목표·멈춤·건너뛰기·`isOutside` 보너스 계산은 모두 쉰다. 부드러운 모드로 바뀌거나 소리 트랙이 생기면(`hasAudio == true`) 다시 시계에 붙여 기존 시계·버퍼 재생으로 복귀한다.
  - **`/state.screen.quick` 표시(규격 다)**: `PCState` 에 `quickMakeMS`(`quick.make_ms`)·`quickBy`(`quick.by` — `gpu`/`cpu`) 옵셔널 파싱 추가 — 연결 정보 카드에 값이 있을 때만 `압축 12ms · GPU` / `압축 15ms · CPU` 로 표시.
  - **`/ws` `&away=초`(규격 라)**: 앱이 백그라운드에 있던 시간(초, 정수)을 기억해 다음 소켓 오픈 주소에 `&away=<초>` 로 싣고 0 으로 리셋한다(없으면 `away=0`).
  - 버전 `0.3.11` (빌드 `18`).
- **v0.3.11 빌드 17 (실기 피드백 2026-12-31 · 클로드 #854/#856)**:
  - **AirPlay 링크 재생 '음악 재생'(00:00 / -00:00) 오인식**: `AVAudioSession` 카테고리에서 오디오 전용 옵션 `.allowAirPlay` 제거(`options: []`), 링크 영상 재생 시작 때도 같은 영화 재생 세션으로 맞춤(`MediaPlayerController`). 재생 중인 영상을 `MPNowPlayingInfoCenter`(영상 종류·제목·시간·재생 상태)와 `MPRemoteCommandCenter`(재생/일시정지/위치 이동)에 등록해 AirPlay 팝업이 `재생 중이 아님`이 아니라 실제 영상으로 인식하고 비디오 AirPlay 로 송출.
  - **링크 재생 화면 바깥 테두리 탭 → 도구 가리기**: 영상 원본 크기(`AVPlayerItem.presentationSize`)로 레터박스 검은 여백을 계산해, 바깥 여백을 누르면 PC 화면 모드처럼 도구(사이드바)를 접는다. 재생 컨트롤 바 버튼은 그대로 동작.
  - **즉각 모드 소리 빼기(무음 저지연)**: 즉각 모드(`mode == .instant`)에서는 오디오 렌더러를 시계에서 떼고 오디오 조각을 아예 만들지 않는다(디코딩·버퍼·시계 동기화 스킵). 목표 버퍼를 그림 간격+8ms(60fps 약 25ms)로, 최대 앞섬 40ms · 건너뛰기 데드밴드 15ms · 재출발 여유 25ms(2초 안 두 번째 멈춤) · 최소 재생 0.4초 · 확인 주기 8ms 로 조였다. 늦게 온 그림은 `DisplayImmediately` 로 바로 표시하고, `/ws` 에 `&audio=0` 확장 파라미터를 열어 둠. 부드러운 모드는 소리·품질 그대로.
  - **소켓 이중 열림(#856)**: 받기 성공 때마다 `self.wsTask` 로 다시 받기를 걸어, 소켓을 갈아탄 뒤 늦게 온 옛 소켓 메시지가 새 소켓 위에 받기를 하나 더 거는 이중 수신을 막았다(받은 `task` 를 명시적으로 넘기고 옛 소켓 메시지는 버림). `startConnection` 안에서 상태 반영이 소켓을 한 번 열고 바로 뒤 `openSocket` 이 또 여는 이중 열림도 제거.
  - **클로드 `#854`**: ① 전체 화면 복귀 후 `vod` 가 없는 생방송 링크를 틀면 `vodGeneration < 0` 으로 계속 버리던 문제 — `vod` 가 없을 때는 `/state` 맨 바깥 `generation` 으로 비교 ② PC 앱 재시작으로 `generation` 이 0 부터 다시 시작할 때를 감지하고 `hardReconnect`·자동 재연결(`reconnectAttempt > 0`)에서도 `screenSwitchGeneration` 가드를 확실히 초기화.
  - **링크 재생 → PC 화면 복귀 시 제어 모드 꺼짐**: 링크 재생에 들어갈 때 켜져 있던 제어 모드를 기억(`mediaControlWanted`)했다가 `media → screen` 복귀 때 PC 가 잠그지 않은 한(`!controlLocked`) 자동으로 유지·복원.
  - 버전 `0.3.11` (빌드 `17`).
- **v0.3.10 빌드 16 (실기 피드백 2026-12-31 · 클로드 #846)**:
  - **AirPlay TV '음악 재생' 오인식 · 무한 버퍼링**: `AirPlayButton` 의 `prioritizesVideoDevices` 를 영상(TV 화면) 우선 `true` 로(소리 전용은 인자로 `false`), `AVPlayer.usesExternalPlaybackWhileExternalScreenIsActive = true` · `AVAudioSession` `.playback` / `.moviePlayback` / `.allowAirPlay` 유지.
  - **입력칸을 누르면 접어 둔 도구상자가 튀어나오던 문제**: PC 의 `{"typing":true}` 신호로 사이드바를 자동으로 다시 펴던 코드를 제거(아래 입력바만 띄운다). 테두리 탭으로 접기는 그대로.
  - **새로고침 시 제어 모드 풀림**: 새로고침 전 `제어 모드` 가 켜져 있었으면 새 연결에서 되살린다(PC 가 이미 허락했으면 토글만 복원, 로그인 토큰이 바뀌었으면 이미 허락된 기기임을 증명해 다시 켠다). PC 가 명시적으로 막아 둔 경우(`control.locked`)는 되살리지 않는다.
  - **재생바에 받아 둔(버퍼) 구간 표시**: `AVPlayerItem.loadedTimeRanges` 를 지켜봐 시크바(`BufferedSeekBar`) 트랙 위에 미리 받아 둔 구간을 반투명하게 표시.
  - **링크 재생 3분 영상 `1080p` 중간 멈춤 자동 복구**: 재생을 원하는데 5초(시스템 스톨 알림 뒤 2.5초) 동안 시각이 멈춰 있으면 현재 위치를 보존한 채 새 `AVPlayerItem` 으로 다시 연다(두 번째 복구부터는 PC 에 `/vod-seek` 로 그 자리부터 새 조각을 만들게 함). 4번까지 안 되면 `[다시 시도]` 안내.
  - **PC 화면 장시간 보기 버벅임 사전 방지** (`StreamPlayer`): 영상·소리 큐 상한(240프레임 · 400조각) — 넘치면 가장 최근 키프레임 앞 오래된 프레임을 버리고 시계를 최신 쪽으로 재동기화, 시계보다 120ms 넘게 지난 프레임은 그리지 않고 버림, 디코더 복구가 잦으면 소켓을 새로 열어 키프레임부터 다시 받는다.
  - **링크 재생 → `전체 화면` 복귀 먹통**: 전환 시 `mediaPlayer.hardReset()` 으로 AVPlayer·아이템·관찰자·AirPlay 경로까지 완전 정리하고, PC 가 실제로 화면 모드가 될 때까지(최대 5초) 기다렸다가 `/windows d=full` 을 보낸다. 화면 모드로 돌아오면 StreamPlayer 를 초기화하고 새 소켓(`why=media`)으로 초기화 조각부터 다시 받는다.
  - **클로드 `#846` 4건**: ① 밖 연결(`isOutside`)·`note` 만 오는 경우 3초 `/outside` 재요청 생략 ② 집 와이파이가 아닌데 집 주소로 붙은 앱은 PC `note` 를 도는 스피너 대신 표시 ③ `밖에서 쓰기` 카드를 펴 둔 동안만 10초마다 새로고침 ④ 집 안 LAN 즉각 모드 +40ms 여유는 2초 안에 두 번째 멈춤부터(첫 멈춤은 바로 재개 — 반응 저하 해소).
  - 버전 `0.3.10` (빌드 `16`).
- **v0.3.9 빌드 15 (실기 피드백 #68224 · #69046~69088)**:
  - **상단 헤더 겹침 수정**: 왼쪽 위 `≡ 메뉴` 폭(48 + 제어·마우스패드 표시 폭) + 14pt 를 비운 `headerLeading` 만큼 영상 제목 캡슐을 오른쪽으로 띄워 절대 겹치지 않는다(아이폰은 상태 막대 아래로 내려온다).
  - **영상 플레이어 하단 컨트롤 바 개편** (`MediaPlayerOverlay`, 시안 `duckcast-player-bar-mockup-v2.png`): 1행 `현재 시간 · 재생바 · 전체 시간`(영상 바로 아래 밀착) · 2행 좌 `내 재생목록` 배지(탭 → **다른 재생목록 고르기 팝업**, 그 목록 첫 곡을 바로 재생) + `현재 N/M · 다음 K/M` + `다음: 제목` · 가운데 `이전 트랙 · -10초 · 재생/일시정지 · +10초 · 다음 트랙`(단축키 글자 없음) · 우 `음량` 슬라이더(아이콘 탭 → 음소거 토글, 아이콘 상태 변경) + 컴팩트 화질(`1080p ▾` 팝오버) + `AirPlay` + `가리기(⌄)` 아이콘(글자 없음). 좁은 폭(도구 펼침·세로)에서는 정보/우 조작 한 줄 + 가운데 조작 한 줄로 자동 전환.
  - **키보드 단축키(무표시)**: `←/→` 10초 전·후 · `Shift+←/→` 이전·다음 트랙 · `↑/↓` 음량 · `Space` 재생·일시정지(`MediaKeyCatcher`, 글자 입력 바가 떠 있으면 물러난다).
  - **2단계 탭 + 3초 자동 숨김**: 하단바가 숨은 상태에서 화면 탭 → 하단바만 먼저 표시(재생 유지), 하단바가 떠 있을 때 영상 탭 → 재생·일시정지. 재생 중 3초 무입력이면 자동 숨김, `⌄` 로 즉시 숨김. 하단바가 숨으면 접힌 사이드바의 `[도구 열기]` 도 같이 숨는다.
  - **사이드바 · 안전 영역**: `> 접기` · `[도구 열기]` 의 위쪽 여백을 넉넉히(Top +8pt) 잡아 아이패드 상태표시줄 아래에 여유 있게.
  - **도구 사이드바 접기**: 아이패드에서 사이드바가 열려 있을 때 PC 화면 바깥 **레터박스 검은 여백**을 탭하거나 **제어 꺼짐** 상태에서 화면을 탭하면 `sidebarOpen = false` 로 접힌다(제어 켜짐 + PC 화면 안쪽 탭은 기존처럼 PC 마우스 클릭).
  - **`영상 · 재생목록 · 파일` 카드**: 긴 회색 안내문(위 2줄 · 아래 3줄)을 짧게 1줄로 정리(`[다시 시도]` 색 대조와 재생목록 중복은 인덕 님 `#68224` 지시대로 그대로).
  - **`화면 전환` 카드**: `CompactCard` 로 바꿔 접으면 버튼 3개까지 싹 가려진다 · 버튼 순서 `전체 화면` → `창 선택` → `절전모드` · 기존 `↻` 아이콘 자리는 `창 선택` 이름 표시(누르면 카드를 펴고 창 목록 새로고침) · `절전모드` 가 켜짐(`sleeping`)이면 버튼이 주황 강조(`borderedProminent`, `☀️ 절전 중 · 해제`)로 뚜렷하게 바뀜.
  - **접기/컴팩트 카드 상태 버그**: "처음엔 접혀 있다가 한 번 열었다 닫으면 내용이 튀어나와 안 가려지던" 증상 수정 — 토글을 애니메이션 없는 즉시 토글로 바꾸고 카드에 `.clipped()` 적용.
  - **두 손가락 확대(핀치 · 팬)**: `applyTransform()` 을 `Translate` 먼저 → `Scale` 나중으로 바꿔 확대 배율만큼 빠르게 미끄러지던 문제 수정(2~4배에서도 1:1), `PlayerSurfaceView.clipsToBounds = true` 로 확대 시 영상 창 바깥으로 절대 튀어나가지 않게 고정.
  - **`밖에서 쓰기` 카드**: `주소·코드를 받아오는 중…` 무한 로딩 수정(코드를 이미 쓴 뒤 PC 가 `code: ""` · `used: true` 를 주면 주소는 그대로 보이고 코드 자리에 `이미 썼어요` + `[새 코드]` 만 표시) · 아이패드 카드 안에 **QR(`CIQRCodeGenerator`) + 주소 + 8자리 코드** 직접 표시 · PC v0.10.7 `link` 필드를 그대로 QR·복사에 사용(없으면 `https://주소/#dc=1&c=코드` 로 조합).
  - **`/ws` 주소에 `&why=` 파라미터 (PC v0.10.7 · 클로드 #842)**: 소켓을 새로 열 때마다 `start` · `retry` · `restart`(0x03) · `mode` · `frames`(5초 조각 없음) · `state`(시간 초과) · `audio` · `media` · `back`(백그라운드 복귀) 까닭을 싶어 PC 진단 로그(`app_reopen`)에 남긴다.
  - **즉각 모드 `rate_changes` 폭주 완화** (`StreamPlayer`): 재출발 여유 +40ms · 출발 뒤 0.9초는 잔물결에 시계를 세우지 않음(바닥났을 때만) · 건너뛰기 데드밴드 +30ms · 건너뛰기 쿨다운 0.5초 · **밖(터널) 연결이면** 목표 +80ms(60fps 37→117ms) · 최대앞성·데드밴드 +120ms · 재출발 여유 +100ms 로 넉넉히(집 안 LAN 저지연 값 그대로, 부드러운 모드 값도 그대로).
  - **클립보드 카드 버튼 줄**: `[▶ 링크 재생]` `[+ 재생목록]` `[복사]` `[붙여넣기]` 4개가 가로 스크롤에서 잘려 보이던 것 → **2×2 그리드**로 모두 또렷하게 보이게.
  - **도구 사이드바 접기 (아이패드)**: 사이드바가 열려 있을 때 PC 화면 바깥 **레터박스 검은 여백**을 탑하거나 **제어 꺼짐** 상태에서 화면을 탑하면 `sidebarOpen = false` 로 접힌다(제어 켜짐 + PC 화면 안쪽 탑은 기존처럼 PC 마우스 클릭).
  - 버전 `0.3.9` (빌드 `15`).
- **v0.3.8 빌드 14 (클로드 #837 · 끊김·AirPlay·새로고침 전수 검수 + 도구 패널 개편)**:
  - **끊김 · 유령 연결**: 집 연결 재연결을 밖처럼 `1·2·4·8·15초` 백오프로 최대 7번(약 1분)까지 다시 붙는다(예전엔 0.7초씩 4번, 대기만 합쳐 약 7초 만에 포기). `.connected` 인데 영상 조각이 5초 넘게 안 오면(무음 멈춤·유령 연결) 소켓을 새로 열고(`checkFrameWatchdog`, 3번 이어지면 앱 재실행 수준 `hardReconnect`), `/state` 가 시간 초과로 3번 연속 실패해도 소켓을 새로 맺는다. `/state` 폴링은 앞 요청이 끝나기 전엔 겹쳐 보내지 않고, 통계 `{"t":"st"}` 전송도 겹치지 않는다. WebSocket `timeoutIntervalForRequest` 60→300초(정지 화면에서 60초 무데이터로 스스로 끊기던 `NSURLErrorTimedOut` 방지).
  - **새로고침 = 앱 재실행**: `[새로고침]`·`[다시 시도]` 가 `hardReconnect()` 로 소켓 · 공용 URLSession(`DuckCastAPI.resetNetworkStack`) · 타이머 · token · pageId · AVPlayer(`mediaPlayer.hardReset`) · StreamPlayer 버퍼를 모두 버리고 처음부터 다시 붙는다(예전엔 연결된 상태에서 소켓만 다시 열어, 실패한 HLS 아이템 · 묶인 토큰 · 반쯤 죽은 세션이 남아 새로고침으론 안 되고 앱을 껐다 켜야 풀렸다). `DuckCastAPI` 는 요청마다 `URLSession` 을 새로 만들지 않고 공용 세션 하나를 쓴다. URLError 는 그대로 던져 "요청 시간이 초과되었습니다." 대신 까닭·할 일을 적은 안내("PC의 응답이 없어요(시간 초과)…")가 뜨고, 취소된 요청(새로고침으로 버린 것)은 안내를 띄우지 않는다.
  - **영상 바로 보기 · AirPlay**: `MediaPlayerController` 가 실패한 아이템을 2번까지 스스로 다시 연다(0.8초 · 2초). 그래도 실패하면 `[다시 시도]` 버튼과 까닭(AirPlay 중이면 "TV(AirPlay)가 PC의 영상 주소에서 받지 못했어요(시간 초과)…")을 보여 준다. AirPlay 송출 중이면 `AirPlay TV` 배지. `hardReset()` 으로 AVPlayer 자체를 새로 만든다. `allowsExternalPlayback = true` · `usesExternalPlaybackWhileExternalScreenIsActive = false`.
  - **통계 스냅샷**: `StreamPlayer.snapshotStats()` 가 메인 스레드에서 `renderQueue.sync` 하던 것을 `NSLock` 스냅샷으로 바꿔, 디코더가 막혀도 앱 화면이 같이 멈추지 않는다(`aheadSeconds` 도 같은 잠금).
  - **화면 꺼짐 막기**: 재연결 중 앱으로 돌아와도 `isIdleTimerDisabled` 가 풀리지 않고, `didOpen`(연결됨) 때 다시 켜진다.
  - **도구 패널**: 전체 스크롤 유지 + `[순서 편집]` 으로 카드 순서를 손잡이(≡) 끌기 또는 ▲▼ 로 자유롭게 바꿔 `UserDefaults`(`duckcast.toolOrder`)에 기억, `[기본값 복원]`.
  - **도구 패널 통합**: `영상 바로 재생 & 재생목록` 과 `재생목록 · 파일` 카드를 `영상 · 재생목록 · 파일` 한 카드로 합치고 안에 `[재생목록 | 파일]` 탭(흐릿한 클립보드 자동 기입 · 탭 시 지우기 · 바로 재생 그대로).
  - **클립보드**: http/https 링크 항목에 한 번에 `영상 바로 보기` 로 재생하는 `[링크 재생]` 버튼(강조 색) + 기존 `[재생목록]` · `[복사]` 옆에 `[붙여넣기]`(링크 칸 채우기).
  - 버전 `0.3.8` (빌드 `14`).
- **v0.3.7 개편 (PC v0.10.5 · 셋톡 #822 규격 가~라)**: `파일 주고받기` QR 스캔 직후 카메라가 얼어붙던 버그 수정(`QRScannerScreen` 이 async 로 연결을 기다리고, 연결 중 로딩 문구 · 성공 시에만 닫기 · 실패 시 스캐너 위 오류 문구와 탭/3초 뒤 재스캔) · `/state.door.why` 를 파싱해 `can == false` 일 때 `밖에서 쓰기` 버튼 바로 아래에 즉시 표시 · 모든 요청(`/ws`·`/outside/enter`·`/state`·POST 전부)에 `X-DuckCast-Device` 머리말(설치 때 한 번 만든 임의 영숫자 24자, `UserDefaults`) · `POST /leave`(`/state.api.leave == 1` 일 때 [연결 끊기]·다른 주소로 옮길 때 자리 비우기, fire-and-forget) · 자리 꽉 참(403 `full`·밖 409)과 `kicked` 의 PC `message` 를 그대로 표시, `pollState` 에서도 403 `full`/`kicked` 를 조용히 버리지 않고 실패 화면으로 · `.connecting` 15초 타임아웃(까닭 + [다시 시도] 실패 화면) · 새 연결·재연결·실패 시 옛 정지 그림 지우기(`StreamPlayer.clearDisplay`·레이어 숨김 후 새 그림에 복원).
- **v0.3.7 빌드 13 (#827 클로드 리뷰)**: `connectionGeneration` 시도 번호를 `connect()`·`fail()`(·`disconnectInternal()`)에서 올려, 15/25초 타임아웃 뒤에 늦게 끝난 옛 `startConnection` 이 소켓 열기·상태 반영·재연결을 하지 않게 차단(단 `/outside/enter` 로 받은 token 의 `OutsideSessionStore.save`·`connection.token` 저장은 번호와 상관없이 유지) · `.connecting` 타임아웃을 밖 주소 25초·집 안 15초로 분리 · 옛 연결과 새 연결의 token 이 같으면 `POST /leave` 를 보내지 않음(밖 연결 이어 하기) · 재연결 시 `clearDisplay()` 를 2초 지연 실행(그 안에 다시 붙으면 취소)해 짧은 끊김의 화면 깜빡임 방지 · `login()` 의 `kicked` 하드코딩 문구를 비워 긴 안내가 뜨게 함 · 빌드 번호 13.
- **v0.3.6 빌드 11 (#812 클로드 리뷰)**: 여는 중(`opening`)에서 `/state.door` 가 먼저 `off` 로 바뀌면 2초 폴링을 멈추기 전에 `POST /outside d=state` 를 한 번 불러 실패 까닭(`error`)을 받아 표시 · `밖에서 쓰기` 카드의 `can == false` 기본 안내(`잠겨 있거나 송출이 꺼져`)는 `error` 가 비어 있을 때만 보여 주고 `error` 가 있으면 그 문구만 보여 준다.
- **v0.3.6 개편 (PC v0.10.4 · #807·#809·#803)**: `즉각 모드` 목표 버퍼를 그림 간격(fps)+20ms·적어도 30ms(`/state.screen.fps`)로, 한도 목표+50ms·최대 앞섬 80ms 로 줄여 밀리면 바로 최신 프레임으로 건너뛴다(부드러운 모드 그대로) · `소리` 카드에 `수신 기기에서만 소리 (PC 스피커 끄기)` 토글(`/screen-settings sound_to=device|both`, `sound_to_note`) · PC `Ctrl+C` 클립보드 자동 동기화(소켓 `{"clips":번호}`·`/state.clips` → `GET /api/clipboard`) · 링크 입력칸 placeholder 에 클립보드 1번 URL, 빈 칸 `[바로 재생]`은 그 주소로, 탭하면 깨끗이 지워 바로 타이핑 · `대기모드` → `🌙 절전모드`(`POST /power d=sleep|wake`, `/state.screen.sleeping`, `PC 화면 어두워짐` 배지·`SleepingBanner`, 구버전 PC는 `goResting()` 폴백) · 아이패드 QR 카메라 회전 수정(interfaceOrientation 이름 그대로·visionOrientation `.landscapeRight → .up`/`.landscapeLeft → .down`·`UIDevice.orientationDidChangeNotification`) · 앱 안 `밖에서 쓰기` 카드(`/state.door` phase·left·most·can, `POST /outside d=state|open(min=15·30·60·240)|close|code`, `step`·`used`·`note`, opening 동안 2초 폴링, 남은 시간 카운트다운·주소·코드 복사, `can == false` 면 켜기 흐리게, 밖 연결에선 보기·닫기만, 밖 연결 닫기 확인) · 단축키 바에 `뒤로 가기`(`Alt+ArrowLeft`)·`앞으로 가기`(`Alt+ArrowRight`) · 밖 연결 530/없는 주소 3회 연속이면 `주소가 닫힌 것 같아요` · 앱 시작 자동 밖 연결은 마지막 연결이 밖이었을 때만.
- **v0.3.4 개편 (PC v0.10.3)**: 소리 끊김 원인이던 시계 배율 변경(1.0↔0.97↔1.03) 제거 + 최근 1초 소리 보관·자동 flush 복구 + VOD→화면 복귀 시 오디오 세션·렌더러 복구 · `부드러운 영상 모드`(기본·0.5초 버퍼)/`즉각 모드`(0.1초 버퍼) 선택(`/ws?mode=`) · 블루투스 마우스 오른쪽 단추(`buttonMaskRequired = .secondary`)·휠(`allowedScrollTypesMask = .all`, `fine`) · 블루투스 키보드 조합키(`Ctrl+C/V/X/A/S/F/Z/Y`, `Ctrl+Shift+Z`, `Ctrl+Backspace`, `Alt+Tab`, `Shift/Ctrl+방향키`, `F2`/`F11`, Cmd→Ctrl) · 가상키보드 끄기(`GCKeyboard.coalesced`·`inputView` 빈 화면) · PC 입력칸 글 읽기(`kb:2` → `field.text`, 첫 수정 전 `End`) · 핀치 줌 손가락 중심 보정·확대 중 드래그 튀는 현상 수정 · 왼쪽 위 숨김 메뉴(`새로고침·제어모드·마우스패드·잠금모드·대기모드·연결끊기`) · 사이드바 모든 카드 오른쪽 위 컴팩트 탭·`접기` 1줄화 · 제어 카드에서 제어모드/마우스패드 제거 · 되돌리기/다시하기 아이콘 교체 · 클립보드 복사 버튼 · PC 화면 화질 조절(`/screen-settings` res·fps·quality) · 창 최대 4개 고르기(`/windows d=pick&w=…&sound=`, 자리·소리 창) · 현재 재생 링크 자동 채움(`/state.source`) · 영상 재생 중 `PC 전체 화면`은 `/view-link d=screen` 만으로 허락 없이 복귀 · 대기모드는 PC 전체 화면에서도 첫 창을 잠깐 거쳐 대기모드로 전환 · 외부 주소(`#dc=1&c=…` → `POST /outside/enter` 코드+PIN, 키체인 `ThisDeviceOnly` 자동 재연결, 401/410/만료 시 즉시 삭제, `/relay/…` 영상 중계) · 5초 주기 `{"t":"st",…}` 통계 전송.
- **v0.3.3 개편 (PC v0.10.2)**: 사이드바를 컴팩트 탭으로 정리(연결 정보 `● 연결됨 · 60fps ▾` 한 줄, 제어가 제일 위 카드) · 제어 카드에 `제어 모드`·`마우스 패드 모드`·`[키보드 열기]`(키보드 바로 위 입력 바) + `/state.control.keys` 에 있는 `[📷 캡처] [Esc] [↶] [↷]` 단축키 + `🔒 잠금모드`(화면 구석 자물쇠를 옆으로 밀어 해제) · `클립보드` 컴팩트 탭(`/state.api.clipboard == 1` → `GET /api/clipboard`, 전체 주소·제목 표시, 톡 누르면 링크 칸 채움·바로 재생·재생목록 추가) · `[유튜브·영상 링크]` 칸에 현재 재생 중인 URL 자동 채움(`✕` 지우기) · 링크 추가 후 `"wait": true` 항목은 3초마다 최대 1분 재조회해 제목 자동 갱신 · `MediaPlayerOverlay` 화질 선택(`자동` + `4K`·`1440p`·`1080p` 등, `ok == false` 는 흐리게 + `why` 안내, `POST /quality`) · `ct = vod.start + currentTime` 전송·시간 표시, 전체 길이는 `/state.duration`, `vod.start` 이전·안 만든 구간 시크는 `POST /vod-seek` · 영상 재생 중에도 `[🖥 전체 화면]`/창을 누르면 `/windows` 로 영상을 닫고 바로 전환(구형 PC는 `/view-link d=screen` 후 `/windows`) · `화면 전환`(구 보낼 것 고르기, `대기모드`) · 화면 `[원본 비율] [가득 채우기] [늘리기]` + 회전 · 소리 음소거 버튼 + 컴팩트 탭(`AirPlay (스피커 · 링크 영상은 TV 화면까지)`) · `[재생목록 · 파일]` 창 왼쪽 `로그아웃`·오른쪽 `✕`, `[재생목록]` 먼저, `[ 내 재생목록 ] [ 2 ] [ ＋ ]` 탭 → `1, 2, 3…` 리스트 → 맨 아래 `＋ 링크 붙여넣기` · VOD→실시간 화면 복귀 시 오디오 세션 재활성화 + 소켓 재연결, 오디오 렌더러 자동 flush·중단·경로 변경 복구, media 재생 중 실시간 소리 음소거, 장시간 지터 버퍼 보강.

- **Vision QR 스캐너**: `AVCaptureVideoDataOutput` + `VNDetectBarcodesRequest` 로 프레임마다 QR을 읽어 0.1초 안팎에 바로 잡힌다. 화면 회전에도 미리보기·Vision 방향을 맞춘다.
- **즉각 반응 + 부드러움 자동 전환**: 터치·마우스 패드·클릭·스크롤·키보드 입력 중과 직후 1.0초 동안은 버퍼 목표 40ms 초저지연으로 당기고, 멈추면 120ms 감상 모드로 천천히 돌아간다. 버퍼가 마르면 목표를 50ms씩 올리고(최대 400ms), 180초 동안 안 마르면 25ms씩 완만하게 내린다(바닥 120ms). 버퍼가 lowWater×1.8 미만으로 가까워지면 시계를 세우기 전에 0.96배로 늦춰 채운다. 목표+0.15초를 넘으면 시계를 1.03배로 따라잡고, 목표+0.5초를 넘을 때만 건너뛴다.
- **8765 화면 PIN 재생목록 (v0.3.2 · PC v0.10.1)**: `/state.api.playlists == 1` 이면 8766 파일 서버·8자리 파일 PIN 없이 화면 PIN 쿠키(`duckcast_pin`)만으로 `GET /api/playlists?name=`·`POST /api/playlist`(JSON 8KB)를 쓴다. 사이드바 카드에서 링크 바로 재생·재생목록 고르기·항목 재생·삭제·순서·이전/다음이 바로 되고, 403/404/409 는 PC 가 준 `error` 문구를 그대로 보여 준다. PC 파일(`path`) 새로 넣기만 8766 [파일 주고받기]에 남는다. 구버전 PC(v0.10.0 이하)는 기존 8766 파일 PIN 길로 동작한다.
- **키보드 바깥 탭 시 내리기 (v0.3.2)**: 사이드바·재생목록/링크 입력 칸·연결 화면·파일 시트에서 키보드가 올라와 있을 때 입력 칸 바깥을 탭하면 키보드가 바로 내려간다(버튼 탭·영상 제어 터치는 가로채지 않음).
- **조작 중 반응 속도 (v0.3.2)**: 조작 중에는 목표(60ms)+40ms 부터 1.03배로 따라잡아 감상 바닥 120ms 버퍼를 ~100ms 로 당긴다(체감 지연 ~89ms, 클로드 #730). 감상 중에는 목표+150ms 부터 따라잡는다.
- **제어 인증 PIN 꺼짐 즉시 안내 (v0.3.2)**: `/control-mode` 응답에 `status` 없이 `error` 만 오면(PC PIN 꺼짐) 65초 기다리지 않고 error 를 바로 안내하고 끝낸다. PC v0.10.1 앱은 `ask` 가 바로 `allowed` 로 오므로 곧장 `check` 로 nonce 를 받아 켠다.
- **새로고침 (v0.3.1)**: 사이드바 맨 위(및 영상 위 버튼) `[새로고침]` — WebSocket 스트림을 새로 붙이고 `/state`·창 목록·재생목록을 즉시 다시 불러온다.
- **영상 바로 재생 & 재생목록 카드 (v0.3.1)**: 사이드바에 링크 입력 칸 + `[바로 재생]`, 지금 재생 중인 재생목록(이름·번호·제목·이전/다음), 재생목록 목록·항목 재생. 8765 `/state.playlist` 와 `POST /playlist`(`d=next|prev`)는 화면 PIN 세션만으로 되고, 링크 넣기·목록 보기는 8766 파일 서버에 8자리 파일 PIN(또는 파일 QR)을 한 번 넣으면 된다(토큰은 키체인에 남는다). 링크는 재생목록에 넣고 바로 재생(`do=add` → `do=play`)하면 PC 가 HLS 조각으로 바꿔 `/state.vod.hls` 를 AVPlayer + AirPlay 로 연다.
- **제어 권한 정리 (v0.3.1)**: 앱이 `sha256(열쇠)` 앞 16자로 기기 번호를 계산해 먼저 `on=check&id=` 만 묻고, 이미 허락된 기기면 받은 nonce 로 바로 `on=1`, 처음 보는 기기(`new`)일 때만 `on=ask` 로 열쇠를 보낸다. PC 가 제어를 끄면(`control.allowed` true→false, `control.app`) 앱의 제어 모드도 자동으로 꺼진다.
- **마우스 패드(트랙패드)**: 가상 커서 화살표 꼭짓점이 화면 오른쪽/아래 끝까지 닿는다. 끄는 동안 손가락 자리에 은은한 링과 방향 화살표가 뜨고, 0.35초 길게 누른 뒤 밀면 드래그(`d`/`u`). 마우스 패드 모드 하단의 `[좌클릭]` `[우클릭]` 버튼으로 누르기·꾹 눌러 드래그.
- **터치 스크롤 + 핀치 줌**: 기본 직접 터치에서 한 손가락 스와이프=PC 휠 스크롤, 0.35초 길게 누른 뒤 끌기=드래그, 두 손가락 핀치=1.0~4.0배 확대(확대 중 두 손가락 끌기=팬, 더블탭·`1배로` 버튼으로 복귀, 확대 상태의 탭 좌표도 정확히 역산).
- **FPS·기기 이름**: 사이드바 연결 정보에 `실제 N fps · 누적 M조각` 표시. User-Agent `DuckCast-iOS/0.3.3 (iPad|iPhone)` 로 PC v0.10.0 목록에 `아이패드 앱`/`아이폰 앱`으로 뜬다.
- **외부 디스플레이 TV 출력**: USB-C ↔ HDMI 등 외부 화면이 붙으면 별도 `UIWindow` 로 UI 없이 원본 비율 그대로 출력하고, 아이패드 화면은 마우스 패드·리모컨으로 쓴다(가상 커서도 TV 위에 표시).
- **허락 기기 제어 (PC v0.10.0)**: 키체인에 둔 32바이트 열쇠로 `POST /control-mode` (`ask` → `check` → HMAC-SHA256 `proof` → `on=1`, 끄기 `on=0`). PC에서 꺼 둔 잠금(`/state.control.locked`)이면 "PC에서 꺼 두었어요. PC에서 켜 주세요".
- **글 쓰는 곳 자동 키보드**: 좌클릭·드래그 떼기 JSON 에 `"kb": 1` 을 실어 보내면 PC가 같은 소켓으로 `{"typing": true|false|null}` 를 보낸다. `true` 면 시스템 키보드를 자동으로 띄우고, `false` 면 자동으로 연 키보드만 닫는다. 사이드바 안쪽에 작은 비상용 `키보드 열기` 버튼.
- **파일 주고받기·재생목록·바로 재생 (https 8766)**: 파일 QR(`#pin=8자리&fp=43자`) 또는 8자리 파일 PIN 입력 + 인증서 SHA-256 지문 고정(`URLSessionDelegate`). 파일 목록 조회/다운로드(공유·파일에 저장)/업로드(조각 올리기), 재생목록 보기·추가·삭제·이동·재생·다음·이전(`/files/api/playlists`, `/files/api/playlist`, 409 시 자동 재조회).
  - PC 파일 바로 재생: `duckfile://` + `AVAssetResourceLoaderDelegate` 로 Range 요청 중계(확장자별 UTI 매핑).
  - 영상 링크 재생: `/state` 요청에 `ct`, `ahead`, `gen`, `vp9=0` 을 실어 보내고 `state.vod.hls` 를 `AVPlayer` + 네이티브 `AVRoutePickerView`(AirPlay)로 재생.
- **연결·끊김 개선**: `AVSampleBufferRenderSynchronizer` 하나로 영상/소리 동기 재생, `0x03` 다시 붙기 즉시 새 소켓, 403 이유 표시, 측정된 fps·조각 카운터.

### 빌드

Codemagic `duckcast-ios` 워크플로(`codemagic.yaml`)에서 XcodeGen으로 프로젝트를 만들고 무서명 Release 아카이브를 `DuckCast-0.3.10-unsigned.ipa`로 묶습니다.

```bash
brew install xcodegen
cd DuckCast
xcodegen generate
xcodebuild -project DuckCast.xcodeproj -scheme DuckCast -configuration Release -sdk iphoneos \
  -archivePath build/DuckCast.xcarchive archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
mkdir -p build/Payload && cp -R build/DuckCast.xcarchive/Products/Applications/DuckCast.app build/Payload/
cd build && zip -r DuckCast-0.3.10-unsigned.ipa Payload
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
