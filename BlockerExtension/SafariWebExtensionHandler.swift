import SafariServices

/// Safari sends the extension's app messages here. An alert cannot be shown from
/// this process, so the extension is told to show its own.
class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
  func beginRequest(with context: NSExtensionContext) {
    let response = NSExtensionItem()
    response.userInfo = [SFExtensionMessageKey: ["shown": false]]
    context.completeRequest(returningItems: [response], completionHandler: nil)
  }
}
