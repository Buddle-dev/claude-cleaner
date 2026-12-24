# CLEAN 803호

교육이 끝난 뒤 Windows 실습 PC를 다음 교육생이 사용할 수 있도록 정리하는 도구입니다. 현재 로그인한 Windows 계정의 실습 파일과 Claude Code 사용 기록을 정리하고, 정리 결과를 확인한 뒤 Claude Code CLI 업데이트를 시도합니다.

> **교육장 PC 전용입니다.** 미리보기 없이 실행하면 확인창 없이 열린 프로그램을 강제 종료하고 정리 대상 파일을 삭제합니다. 실행 전에 작업을 저장하고, 보존할 자료가 있는지 확인하세요.

## 실행 파일

| 파일 | 동작 |
| --- | --- |
| [AutoCleanup.bat](AutoCleanup.bat) | 정리와 검증을 수행하고 Claude Code 업데이트 결과를 표시합니다. |
| [AutoCleanup_Shutdown.bat](AutoCleanup_Shutdown.bat) | 같은 정리를 수행합니다. 정리 실패와 남은 항목이 모두 없고, Windows 기본 폴더와 Claude Code 업데이트를 확인하면 10초 카운트다운을 시작합니다. 카운트다운에서 종료를 취소할 수 있습니다. 카운트다운 동안 콘솔 창에는 크리스마스 트리와 눈이 내리는 화면이 표시됩니다. |
| [index.html](index.html) | 웹에서 `AutoCleanup_Shutdown.bat` 다운로드를 자동으로 시작하며, 다운로드 버튼도 제공합니다. |

## 주요 기능

- **실행 중인 프로그램 종료** — 현재 세션의 열린 앱, 탐색기 창, Claude Code와 개발 도구를 닫아 파일 잠금을 해제합니다. 필요한 프로그램은 각 배치 파일의 `$KeepProcesses`에 추가할 수 있습니다.
- **Claude Code 정리** — 로그인 정보와 설치본을 유지하면서 대화 기록, 스킬, 플러그인, 훅, MCP 설정과 프로젝트별 Claude 설정을 정리합니다. 관리자 기준 `settings.json`이 있으면 해당 파일로 복원합니다.
- **실습 파일과 사용 흔적 삭제** — 바탕화면, 다운로드, 문서, 사진·스크린샷, 사용자 폴더와 시스템 드라이브 최상위의 정리 대상 파일을 삭제합니다. 휴지통, 최근 항목, 클립보드 기록도 비웁니다. 보존할 경로는 각 배치 파일의 `$ProtectPaths`에 추가할 수 있습니다.
- **시작프로그램 정리** — 현재 사용자의 등록 항목을 검사해 정리 대상 앱의 자동 실행을 끄거나 등록을 해제합니다.
- **검증과 업데이트** — 실행 전후에 문서, 바탕화면, 다운로드 등 Windows 기본 폴더를 점검하고 누락된 폴더를 다시 만듭니다. 정리 대상을 재검사한 뒤 설치된 Claude Code CLI의 업데이트를 시도하고 결과를 알립니다.
- **종료 대기 화면** — `AutoCleanup_Shutdown.bat`은 종료 카운트다운 동안 콘솔 창에 크리스마스 트리와 점으로 된 흰 눈을 그립니다. 꾸밈용이라 정리 결과와 종료 여부에는 영향을 주지 않으며, 배치 파일의 `$ShutdownSnowScene`을 `$false`로 바꾸면 표시하지 않습니다.

## 사용 방법

정리 대상만 확인하려면 Windows 명령 프롬프트에서 배치 파일이 있는 폴더로 이동해 아래 명령 중 하나를 실행합니다. 미리보기는 정리 대상과 점검 결과를 표시하고 로그를 남깁니다.

```bat
AutoCleanup.bat preview
AutoCleanup_Shutdown.bat preview
```

실제로 정리하려면 원하는 배치 파일을 더블클릭합니다. 실제 실행 후에는 실행한 배치 파일의 자체 삭제를 시도합니다. 실행 로그는 `%LOCALAPPDATA%\ClassroomCleanup\logs`에 저장됩니다.

## 실행 순서도

```mermaid
flowchart TD
    Start(["배치 파일 실행"]) --> Preview{"미리보기인가?"}
    Preview -->|예| List["기본 폴더 상태와 정리 대상 표시"]
    List --> Keep(["배치 파일을 남기고 종료"])
    Preview -->|아니요| Before["Windows 기본 폴더 점검 및 복구"]
    Before --> Close["열린 프로그램 종료"]
    Close --> Account["Claude Code 계정 설정과 사용 기록 정리 및 재검사"]
    Account --> Cleanup["프로젝트 설정, 실습 파일, 시작프로그램 정리"]
    Cleanup --> Verify["남은 항목 재검사 및 기본 폴더 점검"]
    Cleanup -->|정리 중단| Interrupted["경고 표시 및 배치 파일 삭제 시도"]
    Verify -->|검증 중단| Interrupted
    Verify -->|검증 완료| Update["Claude Code CLI 업데이트 시도 및 결과 기록"]
    Update --> Variant{"PC 종료용 배치 파일인가?"}
    Variant -->|아니요| Report["결과 알림 후 배치 파일 삭제 시도"]
    Variant -->|예| Ready{"정리와 업데이트에 이상이 없는가?"}
    Ready -->|아니요| Interrupted
    Ready -->|예| Countdown["결과 알림 및 10초 카운트다운"]
    Countdown -->|종료 취소 또는 창 닫기| Remove["배치 파일 삭제 시도"]
    Countdown -->|창 표시 실패| Interrupted
    Countdown -->|시간 경과 또는 지금 종료| Deleted{"배치 파일 삭제에 성공했는가?"}
    Deleted -->|예| PowerOff(["PC 종료 요청"])
    Deleted -->|아니요| Manual(["수동 종료 안내"])

    classDef step fill:#f3f8f6,stroke:#d1e2dc,color:#1b3532;
    classDef decision fill:#eff6da,stroke:#478078,color:#1b3532;
    classDef terminal fill:#e3f3ed,stroke:#478078,color:#1b3532;
    class List,Before,Close,Account,Cleanup,Verify,Update,Interrupted,Report,Countdown,Remove step;
    class Preview,Variant,Ready,Deleted decision;
    class Start,Keep,PowerOff,Manual terminal;
    linkStyle default stroke:#478078,stroke-width:1.5px;
```
