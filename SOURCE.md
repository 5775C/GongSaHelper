# 소스 둘러보기

이 저장소에는 공개판 1.22의 앱 소스, 사용 설명서, UI 자산 및 제3자 고지가 들어 있습니다. 설치해서 쓰려면 [Windows x64 실행 ZIP](https://github.com/5775C/GongSaHelper/releases/tag/v1.22)을 받으세요. 저장소에는 실행 파일, DLL, 임베딩 모델, 실사용 공사 자료나 설정·로그가 들어 있지 않습니다. 기존 릴리즈 태그는 그대로 유지됩니다.

| 위치 | 내용 |
| --- | --- |
| `실행.cmd`, `_app/Start-ArtCraftHidden.ps1`, `_app/CadAsk.ps1` | Windows 실행 및 화면 진입점 |
| `_app/*.ps1`, `_app/*.cs` | WinForms UI, 프로젝트 및 AI 연결, 검색·근거 열기 |
| `_app/artcraft_*.py`, `_app/semantic/` | 파일 추출·SQLite 조회, 선택형 의미 검색 |
| `_app/chat-web/` | 채팅 보기와 관련 자산 |
| `설정/`, `licenses/` | 사용 설명서, 예시 설정, 구성요소별 라이선스 고지 |

## 수정해 보는 순서

1. 작업 중인 공사 자료와 분리된 폴더를 준비하고 [AGENTS.md](AGENTS.md)를 먼저 읽습니다.
2. 기존에 실행이 확인된 공개 실행 ZIP을 별도 테스트 폴더에 풉니다. 소스만 받은 경우에는 SQLite, PDFium, 뷰어 등 해당 기능에 필요한 런타임이 없으므로 실행 ZIP 대신 쓸 수 없습니다.
3. 바꾼 소스 파일만 테스트 폴더의 같은 상대 경로에 반영합니다. PowerShell 5.1 기준으로 `실행.cmd`에서 시작하고, 샘플 또는 합성 자료로 바꾼 기능을 확인합니다.
4. 제출 전 원본 열기와 근거 링크, 민감자료 전송 차단에 회귀가 없는지 확인합니다. 설정 실파일, 로그, AI 캡처, 자료함 내용과 런타임 바이너리는 커밋하지 않습니다.

자체 코드와 문서는 [0BSD](LICENSE.txt)입니다. 동봉 소스·자산에 관한 제3자 조건은 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)를 확인하세요.
