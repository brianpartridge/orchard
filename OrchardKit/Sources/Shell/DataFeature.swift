import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import os

/// Settings, Data: every applet's sandbox with its size, and the export of one.
///
/// The list has each applet of this build, also a hidden one, and each
/// sandbox whose applet is not in this build, as retired. It reads only names
/// and sizes, so it opens no file in a sandbox and prepares no applet.
@Reducer struct DataFeature {
  @ObservableState struct State: Equatable {
    var rows: IdentifiedArrayOf<DataRow> = []
    @Presents var alert: AlertState<Never>?
  }

  enum Action: ViewAction {
    case alert(PresentationAction<Never>)
    case exportFailed(AppletID, ExportFailure)
    case exportFinished(AppletID, URL)
    case rowsLoaded([DataRow])
    case view(View)

    @CasePathable
    enum View: Equatable {
      case exportTapped(AppletID)
      case task
    }
  }

  @Dependency(\.appletHost) var host
  @Dependency(\.appletLogger) var logger
  @Dependency(\.storageRoots) var roots

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .alert:
        return .none

      case .exportFailed(let id, let failure):
        state.rows[id: id]?.export = .none
        state.alert = failure.alert
        return .none

      case .exportFinished(let id, let archive):
        state.rows[id: id]?.export = .ready(archive)
        return .none

      case .rowsLoaded(let rows):
        state.rows = IdentifiedArray(uniqueElements: rows)
        return .none

      case .view(.exportTapped(let id)):
        guard let row = state.rows[id: id], row.byteCount != nil, row.export != .exporting else {
          return .none
        }
        state.rows[id: id]?.export = .exporting
        return export(id)

      case .view(.task):
        return .run { [host, logger, roots] send in
          let manifests = await host.manifests
          let sandboxes: [SandboxSize]
          do {
            sandboxes = try DataInventory(roots: roots).sandboxes()
          } catch {
            logger.error("Could not list the sandboxes: \(String(describing: error), privacy: .public)")
            sandboxes = []
          }
          await send(.rowsLoaded(DataRow.rows(manifests: manifests, sandboxes: sandboxes)))
        }
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  /// Resets the applet `id`, so that nothing of it writes, and copies its
  /// sandbox in the same main-actor turn. Then zips the copy.
  private func export(_ id: AppletID) -> Effect<Action> {
    .run { [host, logger, roots] send in
      let exporter = SandboxExporter(roots: roots)
      let copy: SandboxCopy
      do {
        copy = try await MainActor.run {
          try host.reset(id)
          return try exporter.copySandbox(of: id)
        }
      } catch AppletHostError.busy {
        await send(.exportFailed(id, .busy))
        return
      } catch {
        logger.error(
          "Could not copy the sandbox of \(id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)"
        )
        await send(.exportFailed(id, .failed))
        return
      }
      do {
        await send(.exportFinished(id, try exporter.archive(copy)))
      } catch {
        logger.error(
          "Could not zip the sandbox of \(id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)"
        )
        await send(.exportFailed(id, .failed))
      }
    }
  }
}

/// One line of the Data screen: an applet or a retired sandbox.
struct DataRow: Equatable, Identifiable, Sendable {
  var id: AppletID
  /// The applet's name, or `nil` when this build has no applet with this id.
  var displayName: LocalizedStringResource?
  var symbol: String?
  var isHidden = false
  /// The size of the sandbox's files, or `nil` when the applet has no sandbox.
  var byteCount: Int64?
  var export: Export = .none

  /// Whether this build has no applet with this id.
  var isRetired: Bool { displayName == nil }

  enum Export: Equatable, Sendable {
    case none
    case exporting
    /// The zip, ready to share.
    case ready(URL)
  }

  /// Each applet in the registry's order, then each retired sandbox by id.
  static func rows(manifests: [AppletManifest], sandboxes: [SandboxSize]) -> [DataRow] {
    let sizes = Dictionary(sandboxes.map { ($0.id, $0.byteCount) }, uniquingKeysWith: { first, _ in first })
    let known = Set(manifests.map(\.id))
    let applets = manifests.map { manifest in
      DataRow(
        id: manifest.id,
        displayName: manifest.displayName,
        symbol: manifest.symbol,
        isHidden: manifest.visibility == .hidden,
        byteCount: sizes[manifest.id]
      )
    }
    let retired = sandboxes.filter { !known.contains($0.id) }.map { sandbox in
      DataRow(id: sandbox.id, byteCount: sandbox.byteCount)
    }
    return applets + retired
  }
}

/// Why an export gave no zip.
enum ExportFailure: Equatable, Sendable {
  /// Background work of the applet still runs. Nothing changed.
  case busy
  /// The copy or the zip failed. The sandbox did not change.
  case failed

  var alert: AlertState<Never> {
    switch self {
    case .busy:
      AlertState {
        TextState("Could not export", bundle: .module)
      } message: {
        TextState(
          "The applet is working in the background. Try again in a moment.",
          bundle: .module
        )
      }
    case .failed:
      AlertState {
        TextState("Could not export", bundle: .module)
      } message: {
        TextState("Nothing was changed. The data is still in Orchard.", bundle: .module)
      }
    }
  }
}
