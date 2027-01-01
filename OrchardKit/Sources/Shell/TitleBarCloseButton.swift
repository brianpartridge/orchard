#if targetEnvironment(macCatalyst)
  import SwiftUI
  import UIKit

  /// The "Close Counter" button in the window's title bar on the Mac, while an
  /// applet is open. The title bar is outside the applet's view, so the button
  /// never covers one of the applet's controls.
  ///
  /// It puts its own toolbar in the title bar, and gives back the one that was
  /// there when it goes away.
  struct TitleBarCloseButton: UIViewRepresentable {
    var title: String
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WindowAttachment {
      let view = WindowAttachment()
      view.isUserInteractionEnabled = false
      view.coordinator = context.coordinator
      return view
    }

    func updateUIView(_ view: WindowAttachment, context: Context) {
      context.coordinator.update(title: title, action: action)
    }

    static func dismantleUIView(_ view: WindowAttachment, coordinator: Coordinator) {
      coordinator.detach()
    }

    /// An empty view that tells the coordinator which window it is in.
    final class WindowAttachment: UIView {
      weak var coordinator: Coordinator?

      override func didMoveToWindow() {
        super.didMoveToWindow()
        coordinator?.attach(to: window)
      }
    }

    @MainActor final class Coordinator: NSObject, NSToolbarDelegate {
      private static let itemIdentifier = NSToolbarItem.Identifier("net.brianpartridge.orchard.closeApplet")

      private var action: () -> Void = {}
      private weak var titlebar: UITitlebar?
      private var toolbar: NSToolbar?
      private var previousToolbar: NSToolbar?
      private lazy var barButton = UIBarButtonItem(
        primaryAction: UIAction { [weak self] _ in self?.action() }
      )

      func update(title: String, action: @escaping () -> Void) {
        self.action = action
        barButton.title = title
        toolbar?.items.first?.label = title
      }

      func attach(to window: UIWindow?) {
        guard let titlebar = window?.windowScene?.titlebar else {
          detach()
          return
        }
        guard titlebar !== self.titlebar else { return }
        detach()
        let toolbar = NSToolbar(identifier: "net.brianpartridge.orchard.openApplet")
        toolbar.delegate = self
        previousToolbar = titlebar.toolbar
        titlebar.toolbar = toolbar
        self.titlebar = titlebar
        self.toolbar = toolbar
      }

      func detach() {
        if let titlebar, let toolbar, titlebar.toolbar === toolbar {
          titlebar.toolbar = previousToolbar
        }
        titlebar = nil
        toolbar = nil
        previousToolbar = nil
      }

      func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.itemIdentifier]
      }

      func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.itemIdentifier]
      }

      func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
      ) -> NSToolbarItem? {
        guard itemIdentifier == Self.itemIdentifier else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier, barButtonItem: barButton)
        item.label = barButton.title ?? ""
        return item
      }
    }
  }
#endif
