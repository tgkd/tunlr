import UIKit

@MainActor
enum TerminalLinkOpener {
    static func open(_ link: String, from presenter: UIViewController) {
        guard let url = TerminalLinkValidator.destination(for: link),
              presenter.presentedViewController == nil else { return }

        let alert = UIAlertController(title: "Open Link?", message: url.absoluteString, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Open", style: .default) { _ in
            UIApplication.shared.open(url)
        })
        alert.addAction(UIAlertAction(title: "Copy", style: .default) { _ in
            UIPasteboard.general.string = url.absoluteString
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        presenter.present(alert, animated: true)
    }
}
