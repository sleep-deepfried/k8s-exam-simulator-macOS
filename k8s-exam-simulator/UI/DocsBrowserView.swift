//
//  DocsBrowserView.swift
//  k8s-exam-simulator
//
//  Lean substitute for an in-guest browser: a WKWebView pinned to kubernetes.io/docs,
//  matching the allowed-docs workflow of the real CKAD exam. Replaces the in-guest
//  XFCE + Firefox framebuffer.
//

import SwiftUI
import WebKit

struct DocsBrowserView: NSViewRepresentable {
    static let docsURL = URL(string: "https://kubernetes.io/docs/")!

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.load(URLRequest(url: Self.docsURL))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
