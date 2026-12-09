import SwiftUI

/// Clean Obsidian Settings sheet (Account, Playback/Autoplay, Lyrics Font Size, optional Advanced EQ, Storage & Cache).
struct SettingsSheet: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    @ObservedObject private var auth = KeychainAuthStore.shared
    @ObservedObject private var offline = OfflineDownloadManager.shared
    @ObservedObject private var audioCache = AudioCacheManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showLoginSheet: Bool = false
    @State private var showEQSheet: Bool = false
    @State private var showClearOfflineAlert: Bool = false

    private var appVersionText: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "22"
        return "v\(ver) (Build \(build))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // 1. YouTube Music Account Card
                    settingsCard(title: "YouTube Music 계정") {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .fill(KlangTheme.surfaceLight)
                                    .frame(width: 42, height: 42)
                                Image(systemName: auth.isSignedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(auth.isSignedIn ? Color(red: 0.34, green: 0.86, blue: 0.56) : KlangTheme.textSecondary)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(auth.isSignedIn ? "YouTube Music 연동됨" : "로그인되지 않음")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.white)
                                Text(auth.isSignedIn ? "좋아요한 곡과 플레이리스트가 동기화됩니다" : "로그인하면 내 보관함을 불러올 수 있습니다")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }

                        HStack(spacing: 8) {
                            if auth.isSignedIn {
                                Button {
                                    KlangHaptics.light()
                                    Task {
                                        await library.syncAccountLibrary()
                                        ToastManager.shared.show("YouTube Music 보관함을 동기화했습니다", icon: "arrow.clockwise")
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        if library.isSyncingAccount {
                                            ProgressView().scaleEffect(0.7).tint(.white)
                                        }
                                        Text("보관함 동기화")
                                    }
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(KlangTheme.surfaceLight))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    KlangHaptics.light()
                                    auth.signOut()
                                    library.clearAccountCache()
                                    ToastManager.shared.show("로그아웃되었습니다", icon: "person.slash")
                                } label: {
                                    Text("로그아웃")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.48))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.14)))
                                }
                                .buttonStyle(.plain)
                            } else {
                                Button {
                                    KlangHaptics.light()
                                    showLoginSheet = true
                                } label: {
                                    Text("YouTube Music 로그인")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(KlangTheme.accent))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // 2. Playback & Lyrics Settings
                    settingsCard(title: "재생 및 가사") {
                        Toggle(isOn: $player.autoplayEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("비슷한 곡 자동 이어듣기")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("재생 목록이 끝나면 비슷한 분위기의 곡을 자동 재생")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(KlangTheme.textSecondary)
                            }
                        }
                        .tint(KlangTheme.accent)

                        Divider().background(Color.white.opacity(0.08))

                        VStack(alignment: .leading, spacing: 8) {
                            Text("가사 글자 크기")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)

                            HStack(spacing: 8) {
                                fontScaleButton("작게", scale: 0.85)
                                fontScaleButton("보통", scale: 1.0)
                                fontScaleButton("크게", scale: 1.2)
                            }
                        }

                        Divider().background(Color.white.opacity(0.08))

                        VStack(alignment: .leading, spacing: 8) {
                            Text("곡 전환 크로스페이드")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)

                            HStack(spacing: 8) {
                                crossfadeButton("끄기", seconds: 0)
                                crossfadeButton("3초", seconds: 3)
                                crossfadeButton("5초", seconds: 5)
                            }
                        }
                    }

                    // 3. Optional Advanced Sound / EQ (Off by default for pure native audio & speed)
                    settingsCard(title: "사운드 (고급)") {
                        Button {
                            KlangHaptics.light()
                            showEQSheet = true
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("스튜디오 이퀄라이저 (EQ)")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                    Text(player.dsp.isProcessingActive ? "활성화됨 · \(player.dsp.activePresetLabel)" : "꺼짐 (순수 원음 · 배터리 절약)")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(player.dsp.isProcessingActive ? KlangTheme.accent : KlangTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(KlangTheme.textMuted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    // 4. Storage & Cache
                    settingsCard(title: "저장 공간 및 캐시") {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("오프라인 저장 음원")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("\(offline.downloadedTracks.count)곡 · \(offline.formattedStorageSize)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .monospacedDigit()
                            }
                            Spacer()
                            if !offline.downloadedTracks.isEmpty {
                                Button("비우기") {
                                    showClearOfflineAlert = true
                                }
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.48))
                                .buttonStyle(.plain)
                            }
                        }

                        Divider().background(Color.white.opacity(0.08))

                        Button {
                            KlangHaptics.light()
                            URLCache.shared.removeAllCachedResponses()
                            ArtworkMemoryCache.shared.clear()
                            AudioCacheManager.shared.clearAll()
                            Task {
                                await StreamResolver.shared.clearStreamCache()
                            }
                            ToastManager.shared.show("오디오 · 이미지 캐시를 정리했습니다", icon: "sparkles")
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("자동 오디오 · 이미지 캐시 정리")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                    Text("자동 캐시 \(audioCache.cachedCount)곡 · \(audioCache.formattedCacheSize)")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(KlangTheme.textSecondary)
                                        .monospacedDigit()
                                }
                                Spacer()
                                Image(systemName: "trash")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(KlangTheme.textSecondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    // 5. App Info Footer
                    VStack(spacing: 4) {
                        Text("Klang for iPhone")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(KlangTheme.textSecondary)
                        Text(appVersionText)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(KlangTheme.textMuted)
                            .monospacedDigit()
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("완료") { dismiss() }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(KlangTheme.accent)
                }
            }
            .sheet(isPresented: $showLoginSheet) {
                GoogleSignInSheet {
                    Task { await library.syncAccountLibrary() }
                }
            }
            .sheet(isPresented: $showEQSheet) {
                EqualizerSheet(dsp: player.dsp)
                    .presentationDetents([.fraction(0.72), .large])
                    .presentationDragIndicator(.visible)
            }
            .alert("오프라인 저장 비우기", isPresented: $showClearOfflineAlert) {
                Button("취소", role: .cancel) {}
                Button("모두 삭제", role: .destructive) {
                    offline.clearAll()
                    ToastManager.shared.show("오프라인 저장 음원을 모두 삭제했습니다", icon: "trash")
                }
            } message: {
                Text("\(offline.downloadedTracks.count)곡(\(offline.formattedStorageSize))을 기기에서 삭제합니다.")
            }
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(KlangTheme.textMuted)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(KlangTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(KlangTheme.hairline, lineWidth: 0.8)
                    )
            )
        }
    }

    private func fontScaleButton(_ label: String, scale: Double) -> some View {
        let active = abs(player.lyricFontScale - scale) < 0.05
        return Button {
            KlangHaptics.selection()
            player.lyricFontScale = scale
        } label: {
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(active ? .white : KlangTheme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(active ? KlangTheme.accent : KlangTheme.surfaceLight)
                )
        }
        .buttonStyle(.plain)
    }

    private func crossfadeButton(_ label: String, seconds: Double) -> some View {
        let active = abs(player.crossfadeSeconds - seconds) < 0.5
        return Button {
            KlangHaptics.selection()
            player.crossfadeSeconds = seconds
        } label: {
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(active ? .white : KlangTheme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(active ? KlangTheme.accent : KlangTheme.surfaceLight)
                )
        }
        .buttonStyle(.plain)
    }
}
