import SwiftUI

/// PLaMo API に文章を送る前に、送り先と扱いを示して同意をもらう画面。
/// アプリと共有メニューの拡張 (YacoolShare) の両方で使うので、AppModel には触らない。
struct APIConsentView: View {
    /// 「同意して使う」
    let agree: () -> Void
    /// 「やめる」
    let decline: () -> Void

    /// 同意を保存する UserDefaults のキー (内容を変えたら版を上げて、もう一度同意をもらう)
    static let defaultsKey = "plamoAPIConsent.v1"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("PLaMo API に文章を送ります", systemImage: "cloud")
                .font(.title3.bold())
            VStack(alignment: .leading, spacing: 12) {
                point("paperplane",
                      "翻訳する文章を、Preferred Networks, Inc. の PLaMo API (国内のサーバー) に送って訳します。")
                point("doc.text.magnifyingglass",
                      "送った文章は、PLaMo API の利用規約とプライバシーポリシーに従って扱われます。お試し版のモデルでは学習に使われませんが、無料プランで通常版を使うと学習に使われることがあります。個人情報や機密情報は送らないでください。")
                point("lock.shield",
                      "端末内のモデルを使えば、文章は端末の外に出ません。")
                point("person.crop.circle.badge.xmark",
                      "Yacool の開発者は、送った文章を受け取りも保存もしません。")
            }
            if let url = URL(string: "https://plamo.preferredai.jp/api") {
                Link("PLaMo API について", destination: url)
                    .font(.callout)
            }
            HStack {
                Button("やめる", role: .cancel, action: decline)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("同意して使う", action: agree)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 460)
        #endif
    }

    private func point(_ icon: String, _ text: String) -> some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(Color.accentColor)
        }
    }
}

/// 同意を待っている操作。同意したら run、やめたら cancel を呼ぶ
struct APIConsentRequest: Identifiable {
    let id = UUID()
    var run: () -> Void
    var cancel: () -> Void = {}
}

extension View {
    /// request があるあいだ同意の画面を出す。同意したら agreed (保存) のあと request.run を呼ぶ
    func apiConsentSheet(_ request: Binding<APIConsentRequest?>, agreed: @escaping () -> Void) -> some View {
        sheet(item: request) { pending in
            APIConsentView(
                agree: {
                    agreed()
                    request.wrappedValue = nil
                    pending.run()
                },
                decline: {
                    request.wrappedValue = nil
                    pending.cancel()
                })
                .interactiveDismissDisabled()
                #if os(iOS)
                .presentationDetents([.large])
                #endif
        }
    }
}
