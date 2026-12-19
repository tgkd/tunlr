import SwiftUI

struct DictationBar: View {
    let model: DictationComposeModel

    var body: some View {
        EmptyView()
    }

    @MainActor
    static func makeHostingController(model: DictationComposeModel) -> UIHostingController<DictationBar> {
        let controller = UIHostingController(rootView: DictationBar(model: model))
        controller.safeAreaRegions = []
        controller.sizingOptions = .intrinsicContentSize
        controller.view.backgroundColor = .clear
        return controller
    }
}
