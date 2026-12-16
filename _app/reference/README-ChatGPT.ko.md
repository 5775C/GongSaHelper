# ChatGPT 계정 연결 안내

프로그램은 연결을 선택한 사람이 브라우저에서 자기 계정으로 로그인하고, 동의한 플랜 범위에서 AI 기능을 사용하는 비공식 로컬 앱입니다. 개발자 계정이나 네트워크 서비스 키를 함께 배포하지 않습니다. 이용 자격과 플랜 사용량은 계정·워크스페이스 정책에 따릅니다.

- 브라우저에서 로그인하고 플랜 사용을 동의하기 전에는 토큰이 발급되지 않습니다. 이 앱의 계정 토큰은 해당 Windows 사용자의 로컬 AppData에 DPAPI로 보호하며 프로젝트나 배포 ZIP에는 저장하지 않습니다.
- 로컬 검색·색인은 OpenAI를 호출하지 않습니다. AI 검토·채팅을 승인하면 질문과 필요한 파일 발췌·이미지 등이 OpenAI에 전달될 수 있습니다. 조직 자료는 해당 기관의 반출 기준을 확인하세요.
- 해제는 앱의 계정 설정에서 로그아웃하고, 필요한 경우 ChatGPT 설정에서 연결과 사용량을 확인하세요. API 키 모드와는 별개이며 자동 전환되지 않습니다.
- 현재 구현은 Windows 사용자당 연결 하나를 저장합니다. 공식 복수 연결 UI 가이드 및 공개판 실계정 검증은 남아 있습니다.

[공식 오픈소스 연동 안내](https://developers.openai.com/siwc/token-sharing-open-source) · [이용 약관](https://openai.com/policies/sign-in-with-chatgpt-terms/) · [사용자 안내](https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites)
