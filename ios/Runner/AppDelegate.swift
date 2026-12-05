import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private struct Transfer {
    let result: FlutterResult
    let staged: URL
    let read: Bool
    let byteLimit: Int?
  }

  private var pendingTransfer: Transfer?
  private let documentWorker = DispatchQueue(label: "expenseflow.documents", qos: .userInitiated)

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "expenseflow/private-storage",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "prepareLedgerDirectory" else {
        result(FlutterMethodNotImplemented)
        return
      }
      do {
        let files = FileManager.default
        var directory = try Self.ledgerDirectory()
        try files.createDirectory(
          at: directory,
          withIntermediateDirectories: true,
          attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        result(directory.path)
      } catch {
        result(FlutterError(code: "PRIVATE_STORAGE", message: nil, details: nil))
      }
    }
    FlutterMethodChannel(
      name: "expenseflow/documents",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setMethodCallHandler { [weak self] call, result in
      self?.showDocumentPicker(call, result: result)
    }
  }

  private static func ledgerDirectory() throws -> URL {
    try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    ).appendingPathComponent("ExpenseFlowLedger", isDirectory: true)
  }

  private func showDocumentPicker(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "read" || call.method == "write" else {
      result(FlutterMethodNotImplemented)
      return
    }
    let read = call.method == "read"
    guard pendingTransfer == nil,
          let arguments = call.arguments as? [String: Any],
          let path = arguments["path"] as? String,
          let ledger = try? Self.ledgerDirectory(),
          let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows }).first(where: { $0.isKeyWindow }),
          var presenter = window.rootViewController else {
      result(Self.documentError())
      return
    }
    let file = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
    let parent = file.deletingLastPathComponent()
    let root = ledger.appendingPathComponent("expenseflow-transfer", isDirectory: true)
      .resolvingSymlinksInPath().standardizedFileURL
    guard parent.deletingLastPathComponent().path == root.path,
          parent.lastPathComponent.hasPrefix("transfer-") else {
      result(Self.documentError())
      return
    }
    let picker: UIDocumentPickerViewController
    let limit: Int?
    if read {
      let image = arguments["image"] as? Bool == true
      limit = arguments["maxBytes"] as? Int
      guard image ? limit.map({ (1...(8 * 1024 * 1024)).contains($0) }) == true : limit == nil else {
        result(Self.documentError())
        return
      }
      picker = UIDocumentPickerViewController(forOpeningContentTypes: [image ? .image : .data], asCopy: false)
    } else {
      limit = nil
      picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    }
    pendingTransfer = Transfer(result: result, staged: file, read: read, byteLimit: limit)
    picker.delegate = self
    while let presented = presenter.presentedViewController { presenter = presented }
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let transfer = pendingTransfer
    pendingTransfer = nil
    transfer?.result(false)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let transfer = pendingTransfer else { return }
    guard let url = urls.first else {
      documentPickerWasCancelled(controller)
      return
    }
    guard transfer.read else {
      pendingTransfer = nil
      transfer.result(true)
      return
    }
    documentWorker.async {
      let accessed = url.startAccessingSecurityScopedResource()
      defer { if accessed { url.stopAccessingSecurityScopedResource() } }
      var coordinationError: NSError?
      var outcome: Any = true
      NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { source in
        do {
          let input = try FileHandle(forReadingFrom: source)
          defer { try? input.close() }
          guard FileManager.default.createFile(atPath: transfer.staged.path, contents: nil) else {
            outcome = Self.documentError()
            return
          }
          let output = try FileHandle(forWritingTo: transfer.staged)
          defer { try? output.close() }
          var count = 0
          while let bytes = try input.read(upToCount: 64 * 1024), !bytes.isEmpty {
            count += bytes.count
            if let limit = transfer.byteLimit, count > limit {
              outcome = Self.documentError("FILE_TOO_LARGE")
              return
            }
            try output.write(contentsOf: bytes)
          }
          try output.synchronize()
        } catch {
          outcome = Self.documentError()
        }
      }
      DispatchQueue.main.async {
        self.pendingTransfer = nil
        transfer.result(coordinationError == nil ? outcome : Self.documentError())
      }
    }
  }

  private static func documentError(_ code: String = "FILE_UNAVAILABLE") -> FlutterError {
    FlutterError(code: code, message: nil, details: nil)
  }
}
