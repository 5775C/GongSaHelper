# 의미 검색 팩 — 공개판 설치

의미 검색은 선택 기능입니다. 설치하지 않아도 기존 키워드 검색을 쓸 수 있습니다. 첫 시작 안내에서 ‘예’를 누르거나 **설정 → 파일·도구 → 공식 경로에서 준비**를 누르면 약 550MB를 다운로드합니다. 공사 자료·계정 정보는 이 다운로드에 보내지 않습니다. 설치 후 벡터 계산은 로컬 CPU에서 실행됩니다.

- Windows x64용 **Python 3.14 임베디드 ZIP**을 [Python 공식 릴리스](https://www.python.org/downloads/release/python-31411/)에서 받아 `_app/runtime/python-win-x64/`에 풉니다. `python.exe`와 `python314._pth`가 바로 아래에 위치해야 합니다. 0바이트 자리표시 파일은 사용할 수 없습니다.
- 모델 및 토크나이저는 [multilingual-e5-small 공식 ONNX 개정본](https://huggingface.co/intfloat/multilingual-e5-small/tree/614241f622f53c4eeff9890bdc4f31cfecc418b3/onnx)에서 받습니다. 두 파일의 SHA-256을 대조합니다. 저작권 및 라이선스 안내는 [해당 개정의 모델 카드](https://huggingface.co/intfloat/multilingual-e5-small/tree/614241f622f53c4eeff9890bdc4f31cfecc418b3)에서 확인하세요(MIT).
- 실행 패키지는 [PyPI](https://pypi.org/)의 고정 버전과 검증한 해시를 사용합니다. 모든 패키지와 pip 부트스트랩의 버전·공식 URL·SHA-256을 코드에 고정합니다. 다운로드 뒤에는 별도 인덱스 연결 없이 로컬 휠만 설치합니다. 설치한 팩의 `site-sources.json`과 `site/*.dist-info`에 출처·검증 해시 및 원본 고지가 남습니다.
- 다운로드는 배포처의 HTTPS만 허용합니다. Hugging Face 소유의 파일 호스트로 리디렉션될 수 있습니다. 기관 망에서 차단되면 관리자 정책을 따르세요. 별도 승인된 PC에서 미리 준비한 팩 폴더 전체를 `_app/runtime/semantic-pack/`에 복사할 수 있습니다. 앱이 모델 해시와 오프라인 실행을 확인합니다. 출처를 모르는 팩은 복사하지 마세요.

앱 ZIP에 모델과 Python 의존 패키지를 동봉하거나 별도 CDN으로 중계하지 않습니다.
