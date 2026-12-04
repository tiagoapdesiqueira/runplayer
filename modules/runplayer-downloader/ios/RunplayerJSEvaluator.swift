import Foundation
import JavaScriptCore

final class RunplayerJSEvaluator: @unchecked Sendable {
    static let shared = RunplayerJSEvaluator()
    private let context = JSContext()!
    private let lock = NSLock()
    private var output = ""

    private init() {
        let log: @convention(block) (String) -> Void = { [weak self] text in
            self?.output += text + "\n"
        }
        context.setObject(log, forKeyedSubscript: "__runplayer_log" as NSString)
        context.evaluateScript("""
            var self = this; var window = this; var globalThis = this;
            var navigator = { userAgent: 'Mozilla/5.0', languages: ['pt-BR', 'en-US'] };
            var console = { log: function() {
              __runplayer_log(Array.prototype.slice.call(arguments).map(String).join(' '));
            }};
            """)
        let atob: @convention(block) (String) -> String = {
            Data(base64Encoded: $0).flatMap { String(data: $0, encoding: .isoLatin1) } ?? ""
        }
        let btoa: @convention(block) (String) -> String = {
            ($0.data(using: .isoLatin1) ?? Data()).base64EncodedString()
        }
        let timeout: @convention(block) (JSValue, Double) -> Void = { callback, _ in
            callback.call(withArguments: [])
        }
        context.setObject(atob, forKeyedSubscript: "atob" as NSString)
        context.setObject(btoa, forKeyedSubscript: "btoa" as NSString)
        context.setObject(timeout, forKeyedSubscript: "setTimeout" as NSString)
    }

    func evaluate(_ source: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        output = ""
        context.exception = nil
        context.evaluateScript(source)
        if let exception = context.exception?.toString() {
            return "__RUNPLAYER_JS_ERROR__\(exception)"
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@_cdecl("runplayer_js_eval")
public func runplayer_js_eval(
    _ script: UnsafePointer<CChar>?,
    _ timeoutMs: Double
) -> UnsafeMutablePointer<CChar>? {
    let source = script.map(String.init(cString:)) ?? ""
    return strdup(RunplayerJSEvaluator.shared.evaluate(source))
}

