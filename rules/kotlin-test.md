---
paths:
  - "**/*Test.kt"
  - "**/src/test/**/*.kt"
  - "**/src/androidTest/**/*.kt"
---

# Kotlin 테스트 코드 작성

> 이 규칙은 테스트 파일을 열 때만 로드된다. 커밋 규칙은 `~/.claude/references/commit-rules.md`, Compose 화면 패턴은 `~/.claude/rules/kotlin-compose.md`를 따른다.

## 테스트 코드 스타일

### 함수명과 구조

```kotlin
@Test
fun `탭이 유저의 클릭에 의해 변경되면 클릭 이벤트를 기록한다`() {
    // given
    val totalInfoTab = TotalInfoTab.TIMELINE

    // when
    `유저가 탭을 변경한다`(totalInfoTab)

    // then
    verify(exactly = 1) {
        Analytics.event(withArg { actual ->
            val expected = AnalyticsEvent.ClickTotalInfoTab(
                totalInfoTab = totalInfoTab,
                totalInfoHashId = totalInfoHashId,
            )
            assertThat(actual).isEqualTo(expected)
        })
    }
}

private fun `유저가 탭을 변경한다`(totalInfoTab: TotalInfoTab) {
    val tabEvent = TotalInfoTabAnalytics.Event.OnTabChangeByUser(totalInfoTab)
    totalInfoTabAnalytics.onEvent(tabEvent)
}
```

- **테스트 함수명은 한글 백틱** — `X면 Y한다` 형식의 요구사항 문장.
- `// given`, `// when`, `// then` 주석으로 3단 구조를 항상 표시.
- **헬퍼 함수도 한글 백틱**으로 만들어 `// when` 본문이 자연어 문장처럼 읽히게 한다.
- 구현체 테스트 클래스는 `XxxImplTest` 네이밍.

### 테스트 본문만 보고 무엇을 검증하는지 알 수 있게 쓴다

테스트 함수 하나만 읽어도 입력, 호출, 기대값이 모두 보여야 한다. 다른 함수나 프로퍼티를 찾아 내려가야 검증 내용을 알 수 있다면 고친다.

```kotlin
// Do
@Test
fun `전화 녹음 파일에서 대표번호를 읽는다`() {
    // given
    val fileName = "통화 녹음 18001234_250410_143022.m4a"
    val expected = "18001234"

    // when
    val actual = RecordingFileParser.parse(fileName)

    // then
    assertThat(actual?.counterpart).isEqualTo(expected)
}

// Do not — 테스트 이름과 거의 같은 헬퍼에 검증을 통째로 숨김, 기대값은 클래스 프로퍼티로 공유
@Test
fun `전화 녹음 파일에서 대표번호를 읽는다`() {
    `전화 녹음 파일에서 상대 표기와 녹음 시각을 읽는다`("18001234")
}

private val 녹음_시각 = LocalDateTime.of(2025, 4, 10, 14, 30, 22)
```

- **검증을 헬퍼 한 줄로 감추지 않는다.** 케이스마다 본문이 조금 반복되더라도 given/when/then을 테스트 안에 펼친다. 위의 "헬퍼 함수도 한글 백틱" 규칙은 `// when`의 행위를 문장처럼 읽히게 하는 용도이지, 검증 전체를 숨기는 용도가 아니다.
- **`isEqualTo()` 안에서 객체를 만들지 않는다.** 기대값이 한 줄을 넘으면 `// given`에서 `val expected = ...`로 빼고 `assertThat(actual).isEqualTo(expected)`로 비교한다.
- **입력에 따라 달라지는 기대값을 클래스 프로퍼티로 공유하지 않는다.** 파일 이름 속 시각처럼 입력에서 나오는 값은 그 입력 옆에 적어야 둘의 대응이 보인다.
- **그 테스트가 검증하려는 값만 비교한다.** 객체 전체를 비교하면 관심 없는 필드까지 기대값에 적어야 한다. 관심 있는 필드만 꺼내 비교하고(`actual?.counterpart`), 나머지 필드는 그 필드가 핵심인 테스트에서 따로 검증한다.
- **결과 형식이 의도가 아닌 변환은 기대 문자열을 고정하지 않는다.** 예를 들어 번호 정규화의 의도는 "두 표기가 같은 값이 된다"이지 "하이픈이 들어간다"가 아니다. 이때는 두 입력의 변환 결과끼리 비교한다.

### ViewModel 테스트

```kotlin
class XxxViewModelTest : ViewModelTest() {
    private lateinit var viewModel: XxxViewModel
    private val xxxUseCase: XxxUseCase = mockk(relaxed = true)

    @Before
    fun setUp() {
        every { xxxUseCase(any(), any()) }.returns(flowOf(DataResource.success(Unit)))
    }

    @Test
    fun `입력한 메모가 있으면, 해당 메모를 노출한다`() {
        // given
        val expected = "가나다라"
        viewModel = createViewModel(memo = expected)

        // when
        val actual = viewModel.memo.value

        // then
        assertThat(actual).isEqualTo(expected)
    }

    private fun createViewModel(
        totalInfoHashId: String = "",
        memo: String? = null,
    ): XxxViewModel { ... }
}
```

- `ViewModelTest`(`kr.co.prnd.test.android.jvm.ViewModelTest`) 베이스 클래스 상속.
- `mockk(relaxed = true)` 기본 사용, 부분 stub이 필요하면 `spyk`로 감싼다 (mock보다 spy 선호).
- `private fun createViewModel(...)` factory function으로 인스턴스 생성을 모은다.

### 사용 라이브러리

| 용도 | 라이브러리 |
|---|---|
| Mocking | **MockK** — `mockk`, `mockk(relaxed = true)`, `spyk`, `mockkObject`, `every`, `coEvery`, `verify`, `verify(exactly = N)`, `ofType<>()`, `withArg` |
| Assertion | **Truth** — `com.google.common.truth.Truth.assertThat` |
| Coroutines | `kotlinx.coroutines.test.runTest` |
| Runner | JUnit 4 (`@Before`) 또는 JUnit 5 (`@BeforeEach`) — 모듈에 따라 다름 |
| Robolectric | `RobolectricTest` 베이스 (필요한 모듈에서만) |

## 스냅샷 테스트

스냅샷 테스트는 **디자인 시스템 컴포넌트에만 작성한다.** 화면·피처 모듈의 `@Preview`에는 `@PreviewSnapshotTest`를 붙이지 않는다 — 컴포넌트 하나가 바뀌면 그것을 쓰는 화면 골든이 전부 갱신되어 리뷰가 불가능해지고 열린 PR이 바이너리 충돌을 일으킨다.

```kotlin
class RevoltChipTest : RevoltSnapshotTest("Chip") {
    @Test
    fun default() = capture {
        RevoltChip(text = "chip", selected = false, onClick = {})
    }

    @Test
    fun selected() = capture {
        RevoltChip(text = "chip", selected = true, onClick = {})
    }

    @Test
    fun longText() = capture {
        RevoltChip(text = LoremIpsum(10).values.joinToString(), selected = false, onClick = {})
    }
}
```

- `XxxSnapshotTest("ComponentName")` 베이스 클래스를 상속한다 (`RevoltSnapshotTest`, `HeyDealerSnapshotTest`).
- `capture { ... }` DSL로 Compose 트리를 캡처.
- **스냅샷 테스트 함수명은 영문**(상태/케이스 이름): `default`, `selected`, `focused`, `longText` 등.
- 상태마다 별도 테스트 함수로 쪼갠다.
- 화면 고유의 배치와 상태별 렌더링 회귀는 ViewModel·State 단위 테스트와 실기기 확인이 맡는다.
- 스냅샷 이미지는 tinypng 적용하지 않으며, lint exclude 경로에 등록.

## 테스트 데이터 패턴

- **Fixture**: `*/test/.../fixture/` 디렉토리에 모은다. `XxxFixture`, `XxxEntityFixture` 등.
- **Fake 객체**: Mock 대신 동작을 흉내내는 Fake를 우선 고려한다 (`FakeTradeLocalDataSource`, `FakeTradeRemoteDataSource`, `FakeCarRepository`).
- **Subject + SubjectFactory**: 복잡한 도메인 객체는 `XxxSubject` + `XxxSubjectFactory`로 생성.
- 간단한 경우 `private fun createXxx(...)` factory function으로 본문에 둠.
- `mock` 대신 `spy` 선호 — 부분 stub만 필요한 케이스에서 명시적.

## 패키지 배치

각 모듈의 `src/test/{java|kotlin}/` 안에서:

- `domain/src/test/.../usecase/` — UseCase 테스트
- `domain/src/test/.../fixture/` — 도메인 fixture
- `domain/src/test/.../model/` — 순수 도메인 모델 테스트
- `data/src/test/.../impl/` — Repository 구현체 테스트
- `data/src/test/.../fixture/` — Fake DataSource, Entity fixture
- `analytics/src/test/.../` — Analytics 구현체 테스트 (`XxxImplTest`)
- `feature/src/test/.../` 또는 `ui/src/test/.../` — ViewModel, State, Model 테스트
- `design/src/test/kotlin/.../component/` — Compose 컴포넌트 스냅샷 테스트

## 정책

- **Gradle `testFixtures` 기능은 비활성화**하고, fixture는 `src/test/` 안에 둔다 (HDA-20489).
- Robolectric을 쓰는 케이스는 `RobolectricTest` 베이스 클래스를 사용 (HDA-20307).
- 스냅샷 이미지는 압축(tinypng) 적용하지 않고, CI exclude 경로에 등록한다.
