import Foundation

struct Track: Identifiable, Codable, Hashable {
    var id: String { videoId }
    let videoId: String
    let title: String
    let artist: String
    let album: String
    let durationSeconds: Int
    let thumbnailURL: String

    init(
        videoId: String,
        title: String,
        artist: String,
        album: String = "",
        durationSeconds: Int = 0,
        thumbnailURL: String = ""
    ) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
        self.thumbnailURL = thumbnailURL
    }

    var highResArtworkURL: URL? {
        guard !thumbnailURL.isEmpty else {
            return URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg")
        }
        var upgraded = thumbnailURL
        if upgraded.contains("lh3.googleusercontent.com") || upgraded.contains("yt3.ggpht.com") {
            if let range = upgraded.range(of: "=w\\d+-h\\d+[^\\s]*", options: .regularExpression) {
                upgraded.replaceSubrange(range, with: "=w544-h544-l90-rj")
            }
        }
        return URL(string: upgraded)
    }

    var durationText: String {
        guard durationSeconds > 0 else { return "" }
        let m = durationSeconds / 60
        let s = durationSeconds % 60
        return String(format: "%d:%02d", m, s)
    }
}

struct LyricWord: Identifiable, Codable, Hashable {
    var id: String { "\(timeSeconds)_\(text)" }
    let timeSeconds: Double
    let durationSeconds: Double
    let text: String

    var endSeconds: Double { timeSeconds + max(0.05, durationSeconds) }

    enum CodingKeys: String, CodingKey {
        case timeSeconds, durationSeconds, text
    }
}

struct LyricLine: Identifiable, Codable, Hashable {
    var id: String { "\(timeSeconds)_\(text)" }
    let timeSeconds: Double
    let text: String
    let words: [LyricWord]

    init(timeSeconds: Double, text: String, words: [LyricWord] = []) {
        self.timeSeconds = timeSeconds
        self.text = text
        self.words = words
    }

    var hasSyllableTimings: Bool { !words.isEmpty }

    enum CodingKeys: String, CodingKey {
        case timeSeconds, text, words
    }
}

struct AlbumSummary: Identifiable, Hashable {
    var id: String { browseId }
    let browseId: String
    let title: String
    let year: String
    let thumbnailURL: String

    var artworkURL: URL? {
        guard !thumbnailURL.isEmpty else { return nil }
        return URL(string: thumbnailURL)
    }
}

struct ArtistPageData: Hashable {
    let name: String
    let browseId: String?
    let thumbnailURL: String
    let subtitle: String
    let topSongs: [Track]
    let albums: [AlbumSummary]

    var artworkURL: URL? {
        guard !thumbnailURL.isEmpty else { return nil }
        return URL(string: thumbnailURL)
    }
}

enum RepeatMode: String, Codable, CaseIterable {
    case off
    case all
    case one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var systemImage: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

struct EQPreset: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let label: String
    let bands: [Double]
    let preamp: Double
    let qs: [Double]
    let stereoWidth: Double
    let description: String

    static let isoFreqs: [Double] = [31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let isoLabels: [String] = ["31", "63", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    static let defaultQs: [Double] = [0.7071, 1.414, 1.414, 1.414, 1.414, 1.414, 1.414, 1.414, 1.414, 0.7071]
    static let defaultKinds: [Int32] = [1, 0, 0, 0, 0, 0, 0, 0, 0, 2] // LowShelf, 8x Peak, HighShelf

    static let allPresets: [EQPreset] = [
        EQPreset(
            key: "flat", label: "플랫",
            bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], preamp: 0.0,
            qs: defaultQs, stereoWidth: 1.0,
            description: "원음 그대로의 기준 레퍼런스 (0.0 dB)"
        ),
        EQPreset(
            key: "harman", label: "하만 타겟",
            bands: [3.0, 2.5, 0.5, -1.0, -0.5, 0.0, 1.5, 2.0, 0.5, 1.5], preamp: -3.5,
            qs: [0.71, 1.25, 1.41, 1.65, 1.41, 1.41, 1.35, 1.55, 1.41, 0.71], stereoWidth: 1.0,
            description: "오디오파일 표준 하만 커브 · 탄탄한 극저음과 투명한 해상도"
        ),
        EQPreset(
            key: "bass", label: "펀치 저음",
            bands: [4.5, 5.0, 2.0, -2.0, -0.5, 0.0, 1.0, 1.5, 1.0, 1.5], preamp: -5.5,
            qs: [0.71, 1.55, 1.50, 1.75, 1.41, 1.41, 1.41, 1.41, 1.41, 0.71], stereoWidth: 1.0,
            description: "250Hz 뭉개짐을 정리하고 31~63Hz 극저음 타격감 강화"
        ),
        EQPreset(
            key: "vocal", label: "보컬 · 발라드",
            bands: [-1.5, -0.5, 0.0, -1.5, -0.5, 1.5, 3.0, 2.5, 0.5, 1.5], preamp: -3.5,
            qs: [0.71, 1.20, 1.41, 1.65, 1.50, 1.30, 1.35, 1.55, 1.60, 0.71], stereoWidth: 1.0,
            description: "저역 먹먹함과 치찰음은 억제하고 보컬 명료도 강조"
        ),
        EQPreset(
            key: "kpop", label: "K-POP",
            bands: [3.0, 2.5, 0.5, -1.5, -0.5, 1.0, 2.5, 2.5, 1.5, 2.0], preamp: -4.0,
            qs: [0.71, 1.40, 1.41, 1.65, 1.41, 1.35, 1.35, 1.50, 1.45, 0.71], stereoWidth: 1.04,
            description: "탄탄한 킥 · 선명한 보컬 · 화려한 고음 밸런스"
        ),
        EQPreset(
            key: "hiphop", label: "힙합 · R&B",
            bands: [5.0, 4.0, 1.5, -1.5, -1.0, 0.5, 1.5, 1.0, 1.0, 2.0], preamp: -5.5,
            qs: [0.71, 1.35, 1.45, 1.70, 1.41, 1.41, 1.35, 1.50, 1.41, 0.71], stereoWidth: 1.04,
            description: "깊은 808 서브베이스와 실키한 R&B 고역 밸런스"
        ),
        EQPreset(
            key: "rock", label: "록 · 밴드",
            bands: [2.5, 3.0, 1.0, -2.0, -1.5, 0.5, 2.5, 3.0, 2.0, 1.5], preamp: -4.0,
            qs: [0.71, 1.45, 1.41, 1.75, 1.50, 1.41, 1.35, 1.45, 1.41, 0.71], stereoWidth: 1.06,
            description: "드럼 어택 · 일렉기타 에너지 · 시원한 심벌 해상도"
        ),
        EQPreset(
            key: "acoustic", label: "어쿠스틱",
            bands: [1.0, 1.5, 0.5, -1.0, 0.5, 1.0, 2.0, 2.0, 1.5, 2.5], preamp: -3.5,
            qs: [0.71, 1.25, 1.41, 1.60, 1.41, 1.35, 1.35, 1.45, 1.41, 0.71], stereoWidth: 1.08,
            description: "기타 현 울림과 따뜻한 어쿠스틱 스테이지"
        ),
        EQPreset(
            key: "jazz", label: "재즈 · 라운지",
            bands: [2.0, 2.5, 1.5, 0.0, -0.5, 0.0, 0.5, -0.5, 1.0, 2.0], preamp: -3.5,
            qs: [0.71, 1.20, 1.35, 1.41, 1.41, 1.41, 1.35, 1.50, 1.41, 0.71], stereoWidth: 1.06,
            description: "풍부한 콘트라베이스 온기와 부드러운 브라스 질감"
        ),
        EQPreset(
            key: "classical", label: "클래식 · OST",
            bands: [2.5, 1.5, 0.5, -0.5, 0.0, 0.0, 0.5, 1.5, 2.0, 3.0], preamp: -3.5,
            qs: [0.71, 1.20, 1.41, 1.50, 1.41, 1.41, 1.41, 1.41, 1.35, 0.71], stereoWidth: 1.10,
            description: "콘서트홀의 깊은 저역 울림과 넓은 현악 배음"
        ),
    ]
}

struct UserPlaylist: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var tracks: [Track]
    let createdAt: Date

    init(id: UUID = UUID(), name: String, tracks: [Track] = [], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.tracks = tracks
        self.createdAt = createdAt
    }
}

struct RemotePlaylist: Identifiable, Codable, Hashable {
    var id: String { browseId }
    let browseId: String
    let title: String
    let subtitle: String
    let thumbnailURL: String

    var artworkURL: URL? {
        guard !thumbnailURL.isEmpty else { return nil }
        return URL(string: thumbnailURL)
    }
}
