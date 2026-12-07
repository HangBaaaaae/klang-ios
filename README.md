# Klang for iOS

Windows 환경에서 무료 GitHub Actions(`macos-latest`)로 자동 빌드하여 SideStore로 아이폰에 설치해 사용하는 개인용 네이티브 SwiftUI YouTube Music 플레이어입니다.

## 주요 기능 (v0.1.0)
- **순수 C99 64비트 Studio DSP 내장 (`onda_dsp.c`)**: PC용 Klang의 10밴드 파라메트릭 EQ · 2.5ms Lookahead 리미터 · 하만 타겟 등 10종 프리셋 · 음량 평준화 · 심야 모드 · 보컬 선명 · BS2B 헤드폰 공간감 · 공간 폭/좌우 밸런스를 `MTAudioProcessingTap`으로 아이폰에서 그대로 실행
- **백그라운드 재생 & 잠금화면 / 다이내믹 아일랜드 / 에어팟 제어**
- **YouTube Music 검색 · 자동완성 · 한국 인기 차트 · 스마트 라디오 자동 큐**
- **LRCLIB 실시간 싱크 가사 (탭하여 해당 구간 이동)**
- **SideStore 원탭 설치 및 자동 업데이트 (`source.json`)**

## SideStore 소스 URL
```
https://raw.githubusercontent.com/HangBaaaaae/klang-ios/main/source.json
```
