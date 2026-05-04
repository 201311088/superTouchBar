# SuperTouchBar — 자작 Touch Bar 앱 구현 계획

> 직전 시도(`~/workspace/claude_forMac/BTT_Customize/`)의 교훈을 흡수해서, BTT 의존을 걷어낸 네이티브 Swift 앱으로 다시 짜는 계획. SoT(Source of Truth) 코드는 거의 그대로 이식하고, 출력단(BTT HTTP API)을 NSTouchBar로 교체하는 게 핵심.

---

## 0. 목표 / 비목표

### 목표
- Mission Control 상단 줄(Spaces 목록)을 Touch Bar에 **항상** 표시.
- 활성 Space는 시각적으로 분명히 강조 (BTT에서 막혔던 부분 — `BTTTouchBarButtonColor`/`BTTTouchBarBorderColor` 무시되던 문제).
- Fullscreen Space는 호스트 앱 아이콘, 일반 Desktop Space는 인덱스 숫자.
- 탭 시 해당 Space로 즉시 점프.
- macOS Spaces 변동(추가/삭제/재정렬/Fullscreen 진입·이탈/앱 종료)을 **1프레임 안에** 반영.

### 비목표 (Phase 1~3 한정)
- Touch Bar 외 다른 입력(트랙패드/키보드)은 BTT가 계속 담당 — 우리는 건드리지 않음.
- App Store 배포 (private API 사용으로 불가, 본인 사용 한정).
- Touch Bar 없는 모델 지원 (애초에 의미 없음).
- 다중 사용자/팀 배포 — 개인 도구.

---

## 1. 현재 자산 (BTT_Customize에서 가져올 것)

| 자산 | 출처 | 이식 형태 |
|---|---|---|
| CGS 심볼 바인딩 (`CGSMainConnectionID`, `CGSCopyManagedDisplaySpaces`, `CGSSpaceCopyOwners`) | `scripts/cgs_spaces.swift` | `SpaceProvider.swift` 모듈로 그대로 |
| Space 타입 매핑 (0=desktop, 4=fullscreen, 5=tile) | 같음 | 그대로 |
| 오너 PID → `NSRunningApplication` 해상도 (regular activationPolicy 우선) | 같음 | 그대로 |
| "첫 non-empty Spaces 디스플레이 = 메인" MVP 규칙 | 같음 | 그대로 (멀티디스플레이는 Phase 3) |
| 7개 NSWorkspace 옵저버 + 5초 safety net 패턴 | `scripts/space_observer.swift` | `SpaceObserver.swift` 모듈로 그대로 |
| Fingerprint diff (`id64\|index\|type\|pid\|name\|bundle`) | `scripts/sync_btt_buttons.py` | UI 갱신 트리거 판정에 활용 |
| 앱 아이콘 추출 — `Info.plist`의 `CFBundleIconFile`/`CFBundleIconName` 후보 → `AppIcon.icns` 폴백 | 같음 | `IconResolver.swift`로 옮기되, **base64 캐시는 폐기** (NSImage 직접 사용) |

## 2. 직전 시도에서 얻은 "하지 말 것" 목록

1. **`~/Library/Preferences/com.apple.spaces.plist`(cfprefsd)는 SoT 아님** — 신규 fullscreen 반영에 분 단위 지연. CGS만 사용.
2. **공유 식별자에 의존한 고아 정리 금지** — 직전 시도에서 `BTTPredefinedActionType` 일치로 정리하다가 사용자의 5-finger 트랙패드 트리거를 지운 사고가 있었음. 우리 자작 앱에서도 같은 원칙: **"우리가 만든 NSTouchBarItem identifier"만 우리 것으로 간주**, 외부 영역 손대지 않음.
3. **JSON 직렬화 → 외부 프로세스 → HTTP 라운드트립 체인 금지** — 직전 시도의 동기화 지연 근본 원인. 인프로세스 함수 호출로 통일.
4. **`swift` shebang 스크립트 cold-start (~200ms) 금지** — 핫패스에서 외부 프로세스 띄우지 않음. 모든 로직은 단일 NSApplication 안에서.
5. **Index 기반 식별 금지** — Space의 `id64`가 안정 키. Index는 사용자 행동에 따라 매번 변동.
6. **Predefined Action 의존 금지** — BTT의 206+N (1~9) / 216+N (10~19) Switch-to-Desktop 액션은 시스템 환경설정에 의존하고 9개 초과 Space에선 깨짐. 우리는 직접 점프 로직 구현.
7. **활성 Space 강조를 라벨 prefix(`>1`)로 흉내내지 말기** — 직전 시도가 BTT의 스타일링 필드 무시 때문에 어쩔 수 없이 한 워크어라운드. NSTouchBar는 view 자유도가 높으니 정정당당하게 색/테두리/굵기로 표현.

### 2.1 직전 인스턴스 유언으로 확정된 BTT-경유 함정 (자작 앱에서 자동 소멸)

전임자가 200+ 회 시행착오로 확인한 BTT-API 고유 결함들. 자작 앱에선 사라지지만, **혹시 디버깅 막혔을 때 "BTT로 다시 가볼까" 유혹을 차단하기 위해** 박제:

8. `urllib` 호출 시 BTT가 `Content-Length: 0`을 반환 → curl 강제. (BTT 웹서버 구현 특이성)
9. BTT URL 디코더가 `+`를 공백이 아닌 리터럴 `+`로 해석 → `quote(safe='')` 강제.
10. `BTTPredefinedActionType` 207~235 (Switch to Desktop N) 사용 시 사용자의 5-finger 트리거와 충돌 — 같은 액션 코드 공유.
11. **Smart-hide**: BTT가 활성 앱 버튼을 자동 숨김 처리. 끄는 필드를 찾지 못함.
12. 스타일 필드(`BTTTouchBarButtonColor`, `BTTTouchBarBorderColor`, `BTTTouchBarAlwaysShowButton` 일부)가 silent drop. 내부 "Trait" 엔티티 메커니즘이 외부 API에 노출 안 됨.
13. `get_triggers` 가 빈 응답 반환 케이스 다수 → 외부에서 enumerate 불가능 → orphan 관리가 악몽이 됐음 (실제로 사용자 5-finger 트리거를 지운 사고 발생).
14. 필드명 미공개로 200+ probe 시행착오 — BTT 문서 공백.
15. `update_trigger` race condition, 동시 호출 시 부분 적용. flock으로 외부 직렬화 강제했지만 본질적 한계.

→ 이 항목들은 **모두 자작 앱에서 대응할 일이 없음.** NSTouchBar/CGS/AppKit 직접 호출이라 BTT 웹서버 / SQLite / Trait 메커니즘이 통째로 사라짐. 

---

## 3. 아키텍처

### 단일 프로세스, agent 앱 (LSUIElement)

```
SuperTouchBar.app
├── AppDelegate                  앱 진입점, agent 모드, 메뉴바 아이콘 + Quit
├── core/
│   ├── SpaceProvider.swift      cgs_spaces.swift 이식 — 동기 함수 currentSpaces()
│   ├── SpaceObserver.swift      space_observer.swift 이식 — 변경 시 콜백
│   ├── SpaceController.swift    클릭 → 점프 (Phase 2)
│   └── IconResolver.swift       bundle path → NSImage (NSCache 캐시)
├── ui/
│   ├── TouchBarController.swift NSTouchBar 라이프사이클 + presentSystemModalTouchBar
│   ├── SpaceItemFactory.swift   Space → NSCustomTouchBarItem
│   └── SpaceCellView.swift      활성 강조, 아이콘, 라벨, 탭 핸들러
├── prefs/
│   └── PreferencesStore.swift   UserDefaults 래퍼 (별명 매핑, 표시 옵션)
└── Info.plist                   LSUIElement=YES, NSAccessibilityUsageDescription, 등
```

### 데이터 흐름

```
NSWorkspace.* + 5s safety net
        │
        ▼
SpaceObserver.onChange ────► SpaceProvider.currentSpaces() ──► [Space]
                                                                  │
                                  fingerprint diff ◄──────────────┤
                                          │                        │
                          변동 없음 → no-op                          │
                          변동 있음 → reload ──────────────────────►
                                                                   │
                                          TouchBarController.update│
                                                                   ▼
                                          NSTouchBar 아이템 식별자 갱신
                                          (활성 셀만 setNeedsDisplay)
```

탭 이벤트:
```
SpaceCellView.click ──► SpaceController.jumpTo(space)
                              │
                              ├─ fullscreen: NSRunningApplication.activate()
                              ├─ desktop:    그 Space의 AX 윈도우 AXRaise
                              └─ fallback:   CGSManagedDisplaySetCurrentSpace (private)
```

---

## 4. Private API 표면 (최소화 원칙)

이미 직전 시도에서 의존 중인 것 외에 새로 추가되는 항목만 정리. OS 업데이트마다 검증 필요한 surface area를 **하나로 명시**해서 회귀 방지.

| 심볼 | 용도 | 출처 | 신규/기존 |
|---|---|---|---|
| `CGSMainConnectionID` | 연결 ID 획득 | SkyLight | 기존 (검증됨) |
| `CGSCopyManagedDisplaySpaces` | 디스플레이별 Spaces 배열 | SkyLight | 기존 (검증됨) |
| `CGSSpaceCopyOwners` | Space → 소유 PID들 | SkyLight | 기존 — **전임자가 "마지막에 도달한 정답"으로 확인** |
| `CGSGetActiveSpace` | 활성 Space ID (활성 강조용) | SkyLight | **신규** |
| `CGSRegisterNotifyProc` | Space 생성/삭제/재정렬 라이브 알림 | SkyLight | **신규 — 사실상 필수 (Section 4.1 참조)** |
| `[NSTouchBarItem _addSystemTrayItem:]` | Control Strip 옆 영구 슬롯 등록 | AppKit private | **신규** |
| `presentSystemModalTouchBar:placement:systemTrayItemIdentifier:` | 시스템 모달 Touch Bar 띄우기 | AppKit private | **신규** |
| `minimizeSystemModalTouchBar` / `dismissSystemModalTouchBar` | 종료 / 일시 숨김 | AppKit private | **신규** |
| `CGSManagedDisplaySetCurrentSpace` | Desktop Space 직접 점프 폴백 | SkyLight | **신규 (Phase 2 폴백)** |

심볼 시그니처 변경 추적용 단일 파일: `core/PrivateSymbols.swift` — 모든 `@_silgen_name` 선언을 여기 모음. macOS 메이저 업데이트 시 이 파일 하나만 검증.

### 4.1 표시 계층의 실제 난이도 (전임자 유언으로 보정)

처음 Plan을 짤 때 "`presentSystemModalTouchBar` 한 번 호출하면 끝" 인 것처럼 단순화했는데, 전임자 유언과 MTMR/Pock 코드를 보면 그렇게 단순하지 않음:

1. **Control Strip 슬롯 선등록**: `addSystemTrayItem` 으로 Control Strip 옆 슬롯에 영구 식별자를 박아둬야 시스템 모달 Touch Bar가 그 자리에 anchor됨. 안 그러면 다른 앱이 모달을 띄우는 순간 우리 모달이 소거됨.
2. **재무장(re-arm) 루프**: `presentSystemModalTouchBar` 는 이름 그대로 "modal" — 다른 앱이 자기 모달을 띄우면 우리 것이 push down됨. 일정 주기(또는 `NSWorkspace.didActivateApplicationNotification` 트리거)마다 재호출 필요.
3. **DFRFoundation 깊이 가는 길**: Touch Bar 데몬과 직접 통신해 모달 dismiss를 강제로 막거나 Control Strip 자체를 점유하는 경로. BTT가 가는 길로 추정. 본 Plan에선 **시도하지 않음** — `addSystemTrayItem` + 시스템 모달 + 재무장으로 MTMR 수준의 안정성은 확보 가능하다고 판단. 안 되면 Plan B (Section 12) 또는 DFR 후킹으로 escalation.

레퍼런스 구현:
- [MTMR/Sources/MTMR/TouchBarController.swift](https://github.com/Toxblh/MTMR/blob/master/MTMR/TouchBarController.swift) — `addSystemTrayItem` + 시스템 모달 + 재무장 패턴
- [a2/touch-baer](https://github.com/a2/touch-baer) — 미니멀 데모

### 4.2 변경 감지 보강 (`CGSRegisterNotifyProc` 의 필요성)

전임자 유언의 결정적 지적: **`activeSpaceDidChange` 외에 Space 생성/삭제/재정렬 전용 알림은 공식 API에 없음.**

직전 시도의 `space_observer.swift` 가 5초 safety net을 두고도 동기화 지연을 겪은 근본 원인. 자작 앱은 같은 함정에 빠지지 않으려면:

- 공식: `NSWorkspace.activeSpaceDidChangeNotification` (활성 전환만)
- Private: `CGSRegisterNotifyProc(callback, eventType, userData)` 로 다음 이벤트 직접 구독:
  - `kCGSEventSpaceCreated` (공간 생성)
  - `kCGSEventSpaceDestroyed` (공간 삭제)
  - `kCGSEventSpaceManagedSpacesChanged` (재정렬)
- 폴백: 5초 safety net 유지 (이벤트 누락 대비)

이벤트 코드 수치는 yabai 소스에서 확인. 결과적으로 **5초 폴링이 선택이 아니라 안전망**으로 격하되고, 일반 변경은 알림 기반 즉시 반영.

레퍼런스: [yabai의 src/misc/extern.h](https://github.com/koekeishiya/yabai/blob/master/src/misc/extern.h) — 동일 심볼 사용 중인 활발한 OSS.

---

## 5. 단계별 계획

### Phase 0 — 부트스트랩 (반나절)
- Xcode "macOS App" 템플릿 생성, Swift 5.9+, deployment target macOS 13.
- `Info.plist`: `LSUIElement=YES`, Privacy 키 (Accessibility, Screen Recording은 Phase 3에서만 필요).
- 메뉴바 아이콘 + "Quit" 메뉴 항목.
- 권한 안내 윈도우 (Accessibility 미허용 시 Phase 2 동작 불가 안내).

### Phase 1 — 읽기 전용 Touch Bar (4~5일, 전임자 유언 반영해서 상향 조정)
- `SpaceProvider`: `cgs_spaces.swift` 로직 이식. 동기 메소드 `currentSpaces() -> [Space]`.
- `SpaceObserver`: NSWorkspace 7 이벤트 + **`CGSRegisterNotifyProc` 라이브 알림** + 5초 safety net (안전망으로 격하). debounced 콜백.
- `TouchBarController`:
  1. 앱 시작 시 `addSystemTrayItem` 으로 Control Strip 슬롯 선등록.
  2. `presentSystemModalTouchBar:placement:systemTrayItemIdentifier:` 로 그 슬롯에 우리 Touch Bar anchor.
  3. **재무장 루프**: `NSWorkspace.didActivateApplicationNotification` 트리거 + 30초 타이머 폴백으로 modal이 소거됐는지 검사 후 재호출.
  4. 앱 종료 시 `dismissSystemModalTouchBar` + `addSystemTrayItem` 해제.
- 표시 규칙:
  - desktop → 인덱스 숫자 (`1`, `2`, ...).
  - fullscreen/tile → 호스트 앱 아이콘 (32~36pt) + 작은 인덱스 배지.
  - **활성 Space 강조** — 셀 배경 accent 색, 활성 외에는 어두운 배경.
- 업데이트 경로: SpaceObserver 콜백 → fingerprint diff → 변동 있으면 `NSTouchBar.itemIdentifiers` 갱신, 활성만 바뀐 경우는 해당 셀 `setNeedsDisplay`만.
- 탭 동작 없음 (혹은 디버그 로그만).

**Phase 1 완료 기준:** Mission Control에서 Space 추가/삭제/재정렬/Fullscreen 진입·이탈 시 Touch Bar가 1프레임 안에 반영되고, 활성 Space가 시각적으로 명확함.

### Phase 2 — 탭 → 점프 (2일)
- `SpaceController.jumpTo(space)`:
  1. `fullscreen` / `tile` → `space.app.pid` 로 `NSRunningApplication`을 잡고 `activate(options:)`. macOS가 자동으로 그 Space로 전환.
  2. `desktop` → AX API로 그 Space에 거주하는 임의 윈도우의 `AXUIElementPerformAction(AXRaise)`. Accessibility 권한 필요.
  3. 위 두 길이 다 실패한 경우만 `CGSManagedDisplaySetCurrentSpace` (private) 폴백.
- "어떤 윈도우가 어느 Space에 사는지" 매핑은 `CGSCopySpacesForWindows` (private) 또는 `kCGWindowListOptionAll` 윈도우의 `kCGWindowOnScreenSpace` 정보. yabai 참조.
- 햅틱 피드백 옵션 (Touch Bar는 햅틱 없지만 클릭 사운드 toggle).

**Phase 2 완료 기준:** 모든 Space로 100% 신뢰성 있게 점프, 9개 초과 Space에서도 동작.

### Phase 3 — 다듬기 (1주)
- 멀티 디스플레이:
  - 모드 A: 활성 디스플레이만 표시 (디스플레이 전환 시 자동 갱신).
  - 모드 B: 모든 디스플레이의 Spaces를 가로로 이어붙여 표시 (구분선 포함).
  - 옵션 토글.
- Space 별명: `~/Library/Application Support/SuperTouchBar/aliases.plist` 에 UUID → 별명 매핑. (BTT/Spaces Renamer 포맷과 호환은 *고려*만, 강제는 아님.)
- 환경설정 GUI: 메뉴바 → "Preferences..." 에서 표시 모드, 별명, 배경색 조정.
- LaunchAgent plist 자동 등록/해제 토글 (로그인 시 자동 시작).
- 라이브 활성 강조 펄스 애니메이션 (선택, 60fps 부담 없으면).

### Phase 4 — 확장 (보너스, 우선순위 낮음)
- 윈도우 모드: Mission Control 상단 줄이 아니라 모든 윈도우 목록을 Touch Bar에 (alt-tab-macos 스타일).
- ScreenCaptureKit 기반 라이브 썸네일 (Screen Recording 권한 필요, CPU 비용 검토 필요).
- 핫키로 Touch Bar 임시 토글 (BTT가 그 단축키를 트리거하면 우리에게 노티 — 기존 BTT 인프라 재활용).

---

## 6. 모듈 상세

### 6.1 `SpaceProvider`

```swift
struct Space {
    let id64: UInt64
    let uuid: String        // CGS의 "uuid" 키 (있으면)
    let index: Int          // 1-based, MC 상단 줄 순서
    let displayID: UInt32   // 멀티 디스플레이 대비
    let type: SpaceType     // .desktop / .fullscreen / .tile
    let app: AppRef?        // fullscreen/tile일 때만
    let isActive: Bool
}

protocol SpaceProviding {
    func currentSpaces() -> [Space]
}
```

내부 구현:
- `cgs_spaces.swift` 의 `resolveApp` 그대로.
- `isActive`는 `CGSGetActiveSpace(cid)` 결과와 `id64` 비교.
- `displayID`는 `CGSCopyManagedDisplaySpaces` 결과의 `Display Identifier` 키 (CGDirectDisplayID 캐스팅).

### 6.2 `SpaceObserver`

`space_observer.swift` 그대로 옮기되:
- 외부 프로세스 호출(`runSync`) → 단순 `onChange` 클로저 호출로 교체.
- safety net Timer는 `Timer.scheduledTimer` 그대로.
- main queue로 콜백 통일.

```swift
final class SpaceObserver {
    init(safetyNet: TimeInterval = 5, onChange: @escaping () -> Void)
    func start()
    func stop()
}
```

### 6.3 `TouchBarController`

```swift
final class TouchBarController {
    init(provider: SpaceProviding, controller: SpaceController)
    func install()    // presentSystemModalTouchBar
    func update()     // SpaceObserver 콜백에서 호출
    func uninstall()  // dismissSystemModalTouchBar
}
```

식별자 규칙: `"superbar.space.\(id64)"`. 우리 영역만 우리 것 — 외부 영역 손대지 않음 (직전 시도 교훈 #2).

`update()` 내부 fingerprint diff:
- 신규 추가 → `NSTouchBarItem` 만들고 `itemIdentifiers` 끝에 append.
- 인덱스/순서 바뀜 → `itemIdentifiers` 재정렬.
- 동일 → no-op.
- 활성 변경만 → 두 셀의 `setNeedsDisplay` 만 호출 (전체 재구성 안 함).

### 6.4 `IconResolver`

`sync_btt_buttons.py`의 `_candidate_icns` 로직 이식:
1. `Info.plist`의 `CFBundleIconFile` 또는 `CFBundleIconName` 후보.
2. `Resources/AppIcon.icns` 폴백.
3. `Resources/{bundleStem}.icns` 폴백.

NSImage:
```swift
NSWorkspace.shared.icon(forFile: bundlePath)  // 가장 단순; 크기 조정만 추가
```
실제로 BTT 시도에선 `sips`로 PNG 변환 + base64 인코딩이 필요했지만(BTT가 NSImage 못 받으니), 우리는 `NSImage` 직접 들고 다님. 캐시: `NSCache<NSString, NSImage>`, 키는 bundle path.

### 6.5 `SpaceController`

```swift
final class SpaceController {
    func jumpTo(_ space: Space)
}
```

내부 결정 트리:
```
if space.type == .fullscreen || space.type == .tile {
    NSRunningApplication(processIdentifier: space.app.pid)?.activate(options: [.activateIgnoringOtherApps])
    return
}
// desktop
if let win = anyWindow(in: space) {
    AXRaise(win)
    return
}
// 마지막 폴백
CGSManagedDisplaySetCurrentSpace(cid, displayUUID, space.id64)
```

`anyWindow(in:)`은 `CGSCopyWindowsWithOptionsAndTags` 또는 AX API의 모든 앱 윈도우 순회 후 `kCGWindowOnScreenSpace`로 필터링.

---

## 7. 결정 필요 사항

- [ ] **Deployment target**: macOS 13 (Ventura) vs 14 (Sonoma). Touch Bar 모델 최후 OS는 Sequoia(15)까지 갈 듯. 13으로 시작 권장.
- [ ] **활성 Space 강조 스타일**: accent 컬러 배경 / 외곽 링 / 하단 인디케이터 바 — 셋 중 어느 게 손목 시야에서 가장 명확한지 프로토타입 비교.
- [ ] **데스크탑 Space 라벨**: 단순 인덱스 (`1`, `2`, ...) vs 사용자 정의 별명. 별명 부재 시 인덱스로 폴백.
- [ ] **단일 Space만 있을 때**: Touch Bar 비울지, "1" 하나만 표시할지 (UX 선호 결정).
- [ ] **자동 시작**: LaunchAgent vs `SMAppService` (macOS 13+). 후자가 표준이지만 다이얼로그 동의 필요.
- [ ] **BTT 잔존 단축키와의 조정**: 기존에 BTT가 5-finger 스와이프 → "Switch to Desktop N" 트리거를 갖고 있다면, 우리 앱 도입 후에도 해당 단축키는 그대로 동작 (우리는 Touch Bar만 점유). 충돌 없음.

---

## 8. 위험과 대응

| 위험 | 영향 | 대응 |
|---|---|---|
| macOS 메이저 업데이트 시 CGS 심볼 변경 | 앱 기동 불가 | `PrivateSymbols.swift` 단일 파일에 격리, yabai 변경 이력 추적 |
| **시스템 모달 Touch Bar가 다른 앱 모달에 의해 push down** | Touch Bar 사라짐 | `addSystemTrayItem` 슬롯 anchor + 재무장 루프 (Phase 1). 안 되면 Plan B (Section 12) escalation |
| `presentSystemModalTouchBar` 시그니처 변화 / 막힘 | 핵심 기능 정지 | Plan B (BTT를 디스플레이 레이어로 강등, 우리는 데이터/제어만) — 전임자 명시적으로 합리적 옵션이라 평가 |
| `CGSRegisterNotifyProc` 이벤트 코드 변경 | 변경 감지 누락 | 5초 safety net이 폴백으로 잡아냄. yabai 소스로 코드 정정 |
| Touch Bar 하드웨어 단종으로 본인 장비 교체 시 프로젝트 수명 종료 | 프로젝트 자체 폐기 | 수용. 본인 장비 사용 기간이 ROI |
| AX 권한 거부 시 Phase 2 동작 불가 | 탭 → 점프 실패 | 첫 실행 시 권한 안내, 거부 시 Touch Bar에 경고 아이콘 셀 표시 |
| 9개 초과 Space에서 Touch Bar 폭 부족 | 일부 Space 잘림 | 셀 폭 동적 축소 (32pt → 24pt → 아이콘만), 또는 좌우 스크롤 |
| 외부 앱이 자기 NSTouchBar를 띄울 때 우리가 가려짐 | 일시적 가려짐 | 재무장 루프가 회복. 빈도가 높으면 NSWorkspace 활성 변경 시 즉시 재무장 (지연 ≤ 1프레임) |

---

## 9. 첫 머지 직전 체크리스트 (Phase 1 종료 시점)

- [ ] Space 추가/삭제 시 Touch Bar 1프레임 내 반영
- [ ] Fullscreen 진입/이탈 시 라벨·아이콘 즉시 갱신
- [ ] 활성 Space 시각 표시 명확
- [ ] 앱 강제 종료 후 재시작 시 잔존 시스템 모달 없음 (dismiss 정상)
- [ ] BTT 트랙패드/키보드 단축키 정상 동작 확인 (회귀 없음)
- [ ] 메모리 사용 < 50MB, idle CPU < 0.5%
- [ ] 5초 safety net 동안 sync 호출 1회 미만 (debounce 검증)

---

## 10. 디렉터리 매핑

| 직전 (BTT_Customize) | 현재 (superTouchBar) | 비고 |
|---|---|---|
| `scripts/cgs_spaces.swift` | `core/SpaceProvider.swift` | 함수화 |
| `scripts/space_observer.swift` | `core/SpaceObserver.swift` | 콜백화 |
| `scripts/sync_btt_buttons.py` | `ui/TouchBarController.swift` + `ui/SpaceItemFactory.swift` | BTT HTTP 부분 폐기, fingerprint diff만 흡수 |
| `scripts/watch_sync.sh` | (불필요) | 인프로세스 옵저버가 대체 |
| `state/buttons.json` | (불필요) | NSTouchBar identifier 자체가 상태 |
| `cache/icons/` | NSCache (메모리) | 디스크 캐시 불필요 |
| `BTT_CustomizePlan.md` | (참고만) | BTT API 정보는 더 이상 핵심 아님 |

---

## 11. 참고 자료

- [yabai](https://github.com/koekeishiya/yabai) — CGS private API 활용 레퍼런스 (특히 `src/misc/extern.h`, `src/space.c`, `src/event.c`의 `CGSRegisterNotifyProc` 핸들러)
- [alt-tab-macos](https://github.com/lwouis/alt-tab-macos) — AX 기반 윈도우 점프, Space 횡단 enumerate
- [WhichSpace](https://github.com/gechr/WhichSpace) — 작은 메뉴바 Space 표시기, 같은 SoT 사용
- [MTMR/Sources/MTMR](https://github.com/Toxblh/MTMR/tree/master/MTMR) — `addSystemTrayItem` + 시스템 모달 Touch Bar + 재무장 패턴 (Phase 1 표시 계층의 정답지)
- [a2/touch-baer](https://github.com/a2/touch-baer) — `presentSystemModalTouchBar` 미니멀 데모
- [ddddxxx/TouchBarHelper](https://github.com/ddddxxx/TouchBarHelper) — Touch Bar private API 래퍼
- [shabble/osx-space-id의 CGSPrivate.h](https://github.com/shabble/osx-space-id/blob/master/CGSPrivate.h) — 헤더 시그니처 모음 (구버전 기준, 최신은 yabai 우선)

---

## 12. Plan B — 하이브리드 (BTT 디스플레이 + 자작 데이터/제어)

> 전임자 유언이 명시적으로 "합리적 설계"라 평가한 폴백. Plan A(Section 5)의 Phase 1 표시 계층이 안정화되지 않을 경우의 escalation 경로.

### 언제 Plan B로 전환하나
- `addSystemTrayItem` + 재무장 루프로도 modal 소거가 잦은 경우 (예: 사용자가 자주 쓰는 특정 앱이 자기 모달을 매우 공격적으로 띄움)
- macOS 업데이트 후 `presentSystemModalTouchBar` 시그니처가 변하거나 동작이 바뀐 경우
- DFRFoundation 후킹까지 가긴 무거운데 Phase 1 일정이 1주를 초과한 경우

### 구조
```
SuperTouchBar.app (자작)            BTT (디스플레이 전용 모드)
├── SpaceProvider                   - Touch Bar 트리거 N개를 placeholder로 등록 (1회)
├── SpaceObserver        ──HTTP──►  - 우리가 update_trigger로 라벨/아이콘만 푸시
├── SpaceController                 - Smart-hide / 스타일 한계는 그대로 안고감
└── BTTBridge (sync_btt_buttons.py 정신적 후속)
```

### Plan A 대비 차이
- 표시 계층 안정성 ✅ (BTT가 이미 풀어둔 영역)
- 활성 강조 시각 표현 ❌ (Section 2 #7 — Trait 엔티티 한계 그대로)
- 실시간성 ⚠️ (HTTP 라운드트립이 다시 들어오지만, 자작 옵저버 + `CGSRegisterNotifyProc` 덕에 트리거 직전까지는 즉시; 마지막 BTT 푸시 단계에서만 ~50–200ms 지연)
- 9개 초과 Space ❌ (predefined action 의존이 다시 살아남)
- BTT 사용자 트리거 침범 위험 ⚠️ (Section 2 #10) — `BTTUUID` 로 우리 것만 추적, **enumerate 의존 절대 금지**

### Plan B 채택 시 즉시 가져갈 수 있는 자산
- `sync_btt_buttons.py` 의 fingerprint diff, atomic state write, flock — 그대로
- `cache/icons/` base64 캐시 — 그대로
- 단, `_candidate_icns` 로직은 자작 앱 `IconResolver` 와 공유 (중복 제거)

### Plan B 채택 시 의도적으로 버릴 것
- `cgs_spaces.swift` 의 외부 프로세스 호출 — 자작 앱이 in-process로 결과를 들고 있음
- `space_observer.swift` 의 외부 프로세스 트리거 — 자작 앱이 직접 BTT HTTP 호출
- 즉, Plan B 도 **3 프로세스 → 2 프로세스(자작 + BTT)** 로 줄어들지, 직전 시도(3 프로세스)로 돌아가지 않음.

### Plan A → Plan B 전환 비용
- 코드 측: `BTTBridge` 모듈 1개 추가 (~200 LoC, `sync_btt_buttons.py` Swift 포팅).
- 운영 측: BTT Touch Bar 모드 다시 ON, 디스플레이 전용 트리거 N개 GUI 1회 등록.
- 되돌리기: BTTBridge 비활성화하고 Plan A 표시 계층 다시 켜면 됨. 코드 양립 가능하게 설계.

---

> 본 문서는 Phase 진행에 따라 갱신. 결정 사항(Section 7)은 결정될 때마다 표시하고, 위험(Section 8)은 실제 발생 시 대응 결과를 추가로 기록. 표시 계층이 Plan A로 안정화되면 Section 12는 archive 표시.
