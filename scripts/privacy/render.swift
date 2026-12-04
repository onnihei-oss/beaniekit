// Snapshot a local HTML file with WKWebView, offline. Output is 2x on Retina: scale it with `sips --resampleWidth`.
// swiftc -O -o render scripts/privacy/render.swift && ./render IN.html OUT.png WIDTH HEIGHT
import AppKit
import WebKit

let args = CommandLine.arguments
let input = URL(fileURLWithPath: args[1]), output = URL(fileURLWithPath: args[2])
let size = NSSize(width: Double(args[3])!, height: Double(args[4])!)

final class Renderer: NSObject, WKNavigationDelegate {
    let view: WKWebView
    init(size: NSSize) {
        let config = WKWebViewConfiguration()
        // An offscreen view doesn't run CSS animations, so elements that fade in would stay invisible.
        // Zero every duration and delay: with `forwards` fill each animation lands on its final state.
        let css = "*,*::before,*::after{animation-duration:0s!important;animation-delay:0s!important;"
            + "transition-duration:0s!important;transition-delay:0s!important}"
        let js = "var s=document.createElement('style');s.textContent='\(css)';document.documentElement.appendChild(s);"
        config.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        view = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        super.init()
        view.navigationDelegate = self
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let shot = WKSnapshotConfiguration()
            shot.rect = NSRect(origin: .zero, size: size)
            shot.snapshotWidth = NSNumber(value: Double(size.width))
            webView.takeSnapshot(with: shot) { image, error in
                guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else {
                    print("snapshot failed: \(String(describing: error))"); exit(1)
                }
                do { try png.write(to: output) } catch { print("write failed: \(error)"); exit(1) }
                print("wrote \(output.path)"); exit(0)
            }
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { print(error); exit(1) }
}

let app = NSApplication.shared
let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
let renderer = Renderer(size: size)
window.contentView = renderer.view
renderer.view.loadFileURL(input, allowingReadAccessTo: input.deletingLastPathComponent())
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { print("timeout"); exit(1) }
app.run()
