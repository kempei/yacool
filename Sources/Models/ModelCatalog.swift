import Foundation

/// モデルが期待するプロンプト形式。新しい形式のモデルが出たらここに追加して `PromptBuilder` を実装する。
enum PromptFormat: String, Codable, CaseIterable, Sendable {
    /// PLaMo 3 Translate の PFML3 形式
    case pfml3

    var displayName: String {
        switch self {
        case .pfml3: "PLaMo 3 Translate (PFML3)"
        }
    }

    var builder: any PromptBuilder {
        switch self {
        case .pfml3: PFML3PromptBuilder()
        }
    }
}

/// 端末にダウンロードして使う翻訳モデル 1 つ分の情報。
struct ModelEntry: Codable, Hashable, Identifiable, Sendable {
    /// 保存ファイル名と設定に使う安定した ID
    var id: String
    var displayName: String
    var summary: String
    /// ダウンロード元 URL。Hugging Face ではコミットを固定した resolve URL を使う
    var url: URL
    /// 期待するファイルサイズ (バイト)。不明なら nil
    var size: Int64?
    /// 期待する SHA-256 (小文字 16 進)。不明なら nil で検証を省く
    var sha256: String?
    var promptFormat: PromptFormat
    /// llama.cpp に渡すコンテキスト長
    var contextTokens: Int
    var licenseName: String
    var licenseURL: URL?
    /// ユーザーが追加したモデルか
    var isCustom: Bool = false

    var fileName: String { "\(id).gguf" }
}

enum ModelCatalog {
    private static func huggingFace(_ repository: String, commit: String, file: String) -> URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(commit)/\(file)")!
    }

    private static let plamoLicense = URL(string: "https://plamo.preferredai.jp/info/plamo-community-license-ja")!

    /// 既定モデル。コミット・サイズ・SHA-256 は jammaru/sakutto の catalog と同じ公式リビジョンに固定する。
    static let plamo08B = ModelEntry(
        id: "plamo-3-translate-0.8b-q4_k_m",
        displayName: "PLaMo 3 Translate 0.8B",
        summary: "軽量・高速。既定のモデル (約 573 MB)",
        url: huggingFace(
            "pfnet/plamo-3-translate-0.8b-GGUF",
            commit: "dbeb0856cb0b004b484f190bb71dd65876297013",
            file: "plamo-3-translate-0.8b-Q4_K_M.gguf"),
        size: 573_123_200,
        sha256: "923b2f28a9856de1b8b3b610a7e59ded0b14d007466fd5dd526e6a9ecaadafdd",
        promptFormat: .pfml3,
        contextTokens: 2048,
        licenseName: "PLaMo Community License",
        licenseURL: plamoLicense)

    static let plamo2B = ModelEntry(
        id: "plamo-3-translate-2b-q4_k_m",
        displayName: "PLaMo 3 Translate 2B",
        summary: "高品質。Mac 向け (約 1.8 GB)",
        url: huggingFace(
            "pfnet/plamo-3-translate-2b-GGUF",
            commit: "232fbd7916519edecddfdae0beae7e76fe70453f",
            file: "plamo-3-translate-2b-Q4_K_M.gguf"),
        size: 1_807_199_392,
        sha256: "f36d0813dd95573a852ab5d76e374c543632d9e292929e922bcdbf7e53b494e0",
        promptFormat: .pfml3,
        contextTokens: 2048,
        licenseName: "PLaMo Community License",
        licenseURL: plamoLicense)

    /// アプリに組み込まれたモデル。新しいモデルはここに追記するか、設定画面から URL で追加する。
    /// iPhone / iPad では 2B を使わない (メモリが足りず、古い端末で落ちるおそれがあるため)
    #if os(iOS)
    static let builtIn: [ModelEntry] = [plamo08B]
    #else
    static let builtIn: [ModelEntry] = [plamo08B, plamo2B]
    #endif

    /// 一覧から外したモデル。この端末にファイルが残っていたら消す
    #if os(iOS)
    static let retired: [ModelEntry] = [plamo2B]
    #else
    static let retired: [ModelEntry] = []
    #endif

    static let defaultModelID = plamo08B.id
}
