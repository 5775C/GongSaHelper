# CADCraft 공식 사용법 · 내장 지식 0.21.0

대상: CADCraft 공식 v0.21.0. 확인일: 2026-12-11.
이 안내는 공식 문서를 한국어로 정리한 도우미 설명이다. 공식 원문은 같은 폴더 official에, 공식 실행파일에서 확인한 help/명령 목록은 cli-help에 보관한다. 문서와 실행파일의 출처·SHA-256은 manifest.json에 있다. 인터넷이나 API 키 없이 읽을 수 있다.

## 열린 도면과 CLI의 차이

cadcraft-cli는 창 없이 파일을 읽고 변환·실행하는 프로그램이다. info로 파일을 읽어도 열린 CADCraft 창에 남은 미저장 편집이 자동으로 보이지 않는다. 열린 창을 대상으로 하려면 로컬 제어 채널 또는 다음 MCP 연결을 사용한다.

    cadcraft-cli mcp --connect 127.0.0.1:7979

포트 7979는 예시다. 실제 도우미 포트는 CadAsk.ini의 CadCraftPort를 따른다. --connect를 생략한 cadcraft-cli mcp는 별도의 headless 세션이다. 연결에 실패한 작업을 다른 세션에서 성공한 것처럼 처리하지 않는다.

도우미는 기존처럼 같은 폴더 INI에서 경로를 읽는다. CLI 명령을 직접 사용할 때는 실제 cadcraft-cli.exe 경로로 실행한다. 별도 CLI가 없는 설치라면 설치돼 있다고 가정하지 않는다. 이번 Windows 검증에서는 공식 0.21.0 portable 안의 CLI가 존재했고 help·명령 목록을 읽었다.

## 공식 도움말

    cadcraft-cli --help
    cadcraft-cli help info
    cadcraft-cli help run
    cadcraft-cli help convert
    cadcraft-cli help commands
    cadcraft-cli help mcp
    cadcraft-cli commands texts --compact

공식 cli.md는 모든 플래그를 반복해서 적지 않으며 실행파일의 help를 기준으로 안내한다. 내장 cli-help에는 위 도움말과 texts/select/zoom/saveas/getvar/setvar/layout.set 검색 결과를 함께 넣었다. commands의 FILTER는 부분 일치여서 관련 명령이 여러 개 나올 수 있다. enabled 값은 목록을 조회한 세션의 상태이며 실제 열린 도면에서의 사용 가능 여부를 보증하지 않는다.

주요 하위 명령:

- info: 저장된 도면의 요약 JSON.
- commands: 명령 ID와 파라미터 형식 JSON.
- run: 파일을 열거나 새 세션을 만들고 스크립트·명령을 순서대로 수행.
- convert: 출력 확장자에 맞춰 변환·내보내기.
- mcp: headless 세션 또는 열린 앱에 연결하는 stdio MCP 서버.

종료코드는 0 성공, 1 실행 실패, 2 사용법 오류다. 결과는 stdout, 오류·경고는 stderr다. info/commands는 --compact로 한 줄 JSON을 출력할 수 있다. run은 --cmd 결과별 JSON lines를 출력하며 null 결과는 줄이 없을 수 있다. 판독 누락이 있어도 성공 코드일 수 있으므로 readNotes/skipped·경고를 함께 본다.

## 같은 작업 사본에 저장

도우미는 최초 원본 선택 시 baseline과 drawing을 만든다. 그 뒤 managed drawing은 같은 경로와 작업 ID로 계속 편집·저장한다. dirty 때문에 다른 작업 폴더나 history 도면을 추가하지 않는다. 최초 baseline과 이전 버전에서 이미 만들어 둔 history는 그대로 보관한다.

도우미 저장은 해당 작업 사본 경로를 명시한 app.save를 사용한다. app.save에 path를 주면 공식 SAVEAS 동작이다. 도우미가 저장할 동안만 공식 ISAVEBAK 값을 0으로 설정하여 .bak 생성을 억제하고 원래 값으로 복원한다. CADCraft에서 사용자가 직접 저장할 때의 자체 백업 설정을 영구 변경하는 기능은 아니다.

CLI의 convert IN OUT 또는 run FILE --save OUT/--export OUT은 입력과 같은 파일로 출력하려면 --in-place를 명시해야 한다. 다만 스크립트나 --cmd 안의 saveas는 엔진 명령이므로 위 출력 플래그와 같은 보호 검사를 받는다고 가정하면 안 된다. 열린 도면의 미저장 내용을 유지해야 할 때는 별도 CLI로 디스크 파일을 다시 열어 덮지 않는다.

## 제어 요청을 읽는 방법

로컬 제어는 한 줄 요청에 한 줄 응답을 받는 JSON 프로토콜이다. 아래 JSON은 구조 설명용이며 토큰을 생략했다. 토큰·API 키를 문서나 답변에 복사하지 않는다.

    {"id":1,"method":"drawing.inspect","params":{"entities":false}}
    {"id":2,"method":"engine.commands","params":{}}
    {"id":3,"method":"engine.execute","params":{"command":"texts","params":{"contains":"MDF","limit":12}}}

명령 id는 engine.execute 아래 params.command에 넣고, 명령 인수는 그 안의 params.params에 넣는다. texts, open, document.bytes를 최상위 method로 쓰지 않는다. app.open/app.save는 별도의 최상위 편의 메서드다.

조회한 객체를 선택하려면 실제 결과의 handle로 select {handles:[...]}를 호출한 뒤 zoom {mode:"object"}를 사용한다. 성공 응답뿐 아니라 선택한 핸들과 현재 뷰를 재확인한다. 다른 도면의 같은 핸들, 변경 전 검색의 위치를 현재 근거로 재사용하지 않는다.

cmdline.input은 사람이 타이핑하는 것처럼 동작한다. 상위 ok=true가 나와도 내부 error/output에 거부 이유가 있을 수 있다. engine.execute는 JSON 인수로 명령을 수행하고 대화상자를 열지 않는다. 지원 명령과 인수는 engine.commands 또는 공식 CLI commands 출력에서 확인한다.

## 판독과 시각 확인

readNotes와 skipped는 읽지 못한 부분이 있다는 근거다. 저장했다고 복원됐다고 판단하지 않는다. CPU 출력인 ui.render와 실제 창의 ui.screenshot을 구분한다. 검색·선택·뷰 좌표가 성공했다고 실제 창의 도형 표시까지 확인했다고 말하지 않는다. PDF 쪽과 DWG 객체 위치도 서로 다른 근거다.

내장 문서는 현재 도면의 사실이나 법령 적용 판단을 대신하지 않는다. 도면의 문구·규격·위치는 실제 조회 결과에서 확인하고, 일반 사용법에는 문서 버전을 붙인다. 다른 실행 버전의 호환성이나 문서에 없는 플래그를 추정하지 않는다.

## 원문과 배포 조건

공식 CLI: https://github.com/storytold/cadcraft/blob/v0.21.0/docs/cli.md
제어 프로토콜: https://github.com/storytold/cadcraft/blob/v0.21.0/docs/control-protocol.md
MCP: https://github.com/storytold/cadcraft/blob/v0.21.0/docs/mcp.md
스크립트·JSON 명령: https://github.com/storytold/cadcraft/blob/v0.21.0/docs/customization.md
공식 배포: https://github.com/storytold/cadcraft/releases/tag/v0.21.0

원문 문서는 MIT 선택 조건으로 재배포한다. Copyright (c) 2026 ArtCraft Team and the CADCraft contributors. official/LICENSE-MIT 및 official/NOTICE를 포함했다. 이 도우미에 CADCraft 실행파일·폰트·브랜드 이미지·새 뷰어를 번들하지 않는다. 한국어 요약은 도우미의 설명이며 CADCraft 공식 번역으로 표시하지 않는다.
