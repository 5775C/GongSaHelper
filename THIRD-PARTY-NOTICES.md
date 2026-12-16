# 제3자 구성요소와 고지

자체 코드·문서는 루트 LICENSE.txt(0BSD)를 따릅니다. 아래 구성품·상표·외부 서비스에는 각각의 조건이 적용됩니다.

## 소스 트리에 실제 포함
- SQLite 3.55.0 Windows x64 CLI: `database/sqlite3.exe`. [SQLite 공식 공개 도메인 고지](https://www.sqlite.org/copyright.html). 원본 SHA3-256 및 실행 파일 SHA-256은 `database/안내.txt`를 확인하세요.
- PDFium 159.0.8149.0 Windows x64: _app/runtime/PDFium/SOURCE.txt 및 licenses/에 배포 출처, 해시, 하위 구성품 고지. [PDFium 라이선스](https://pdfium.googlesource.com/pdfium/+/refs/heads/main/LICENSE)
- WebView2 SDK 1.0.4370.26: _app/webview-sdk/LICENSE.txt와 NOTICE.txt. 실제 Edge WebView2 Runtime은 포함하지 않습니다. [NuGet](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.4370.26)
- markdown-it / github-markdown-css: _app/chat-web의 LICENSE 및 제3자 고지.
- CADCraft 0.21.0 참고 문서: _app/knowledge/cadcraft-0.21.0/official 내 LICENSE-MIT, NOTICE 및 출처. 상표·브랜드는 코드 라이선스의 대상이 아닙니다.
- OpenAI ChatGPT 서비스 표시: _app/ribbon-chatgpt-card-notice.txt. 앱의 브랜드, 공식 인증, 후원을 의미하지 않습니다. [OpenAI 브랜드 안내](https://openai.com/brand/)

- **SumatraPDF 3.6.1 x64 포터블:** 수정하지 않은 공식 실행 파일을 별도 프로세스로 실행합니다. GPL/AGPL 및 하위 고지는 `licenses/SumatraPDF/`에 있습니다. 다운로드 페이지에서 동일 배포에 제공되는 **SumatraPDF-3.6.1rel-source.tar.gz**를 추가 비용 없이 받을 수 있습니다. [정확한 공식 릴리스](https://github.com/sumatrapdfreader/sumatrapdf/releases/tag/3.6.1rel)

- **CADCraft 0.21.0 Windows x64 포터블:** 수정하지 않은 공식 GUI·CLI 및 원래 고지를 `_app/runtime/CADCraft/`에 포함합니다. MIT/Apache-2.0, 의존성·글꼴 및 브랜드 고지를 보존했습니다. MPL-2.0인 acadrust 0.6.6 대응 소스는 동일 배포의 **acadrust-0.6.6.crate** 또는 [정확한 공식 소스](https://static.crates.io/crates/acadrust/acadrust-0.6.6.crate)에서 받을 수 있습니다. `licenses/CADCraft-Official/NOTICE.txt` 참고.

## 사용자 별도 설치 또는 다운로드
- [Windows Python 3.14.11](https://www.python.org/downloads/release/python-31411/)은 실행 파일을 동봉하지 않습니다. 구성요소 화면에서 동의한 파일만 각 공식 배포처에서 직접 받고 해시를 확인합니다. 0바이트 EXE는 위치 표시용입니다. 한컴오피스, Excel, WebView2 Runtime 및 사용자 지정 CAD는 각 제품의 사용 조건에 따라 별도로 설치합니다.
- 선택형 의미 검색 팩: 공식 Hugging Face의 고정 리비전 [multilingual-e5-small](https://huggingface.co/intfloat/multilingual-e5-small)(MIT)과 [PyPI](https://pypi.org/)의 고정 패키지 버전을 사용합니다. 파일 해시와 패키지 고지를 보존합니다. [_app/semantic/README-공식다운로드.md](_app/semantic/README-공식다운로드.md)
- ChatGPT 계정 연결, API 공급자와 법령 검색은 별도 서비스 조건을 적용합니다. [Sign in with ChatGPT 약관](https://openai.com/policies/sign-in-with-chatgpt-terms/)
