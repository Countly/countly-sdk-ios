//
//  SentForm.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import Foundation

@testable import Countly

/// The form of a request as it was sent: its fields in their order, each with the lines before its value.
struct SentForm {
    /// One field of the form.
    struct Field {
        let name: String
        let head: String
        let value: Data

        /// The value as a text.
        var text: String { String(decoding: value, as: UTF8.self) }
    }

    let request: URLRequest
    let body: Data
    let fields: [Field]

    /// The names of the fields, in the order they were sent in.
    var names: [String] { fields.map { $0.name } }

    /// The value of a field.
    subscript(name: String) -> String? { fields.first { $0.name == name }?.text }

    /// Reads the form of a request. Nil when it has none, or one with something before its first field or after its
    /// end.
    init?(_ request: URLRequest) {
        let prefix = "multipart/form-data; boundary="
        let type = request.value(forHTTPHeaderField: "Content-Type") ?? ""
        guard type.hasPrefix(prefix) else { return nil }
        self.request = request
        body = SentForm.body(of: request)

        let boundary = Data("\r\n--\(type.dropFirst(prefix.count))".utf8)
        var rest = Data("\r\n".utf8) + body
        var parts: [Data] = []
        while let next = rest.range(of: boundary) {
            parts.append(Data(rest[rest.startIndex..<next.lowerBound]))
            rest = Data(rest[next.upperBound...])
        }
        guard parts.first?.isEmpty == true, rest == Data("--\r\n".utf8) else { return nil }

        fields = parts.dropFirst().compactMap { part -> Field? in
            guard let end = part.range(of: Data("\r\n\r\n".utf8)) else { return nil }
            let head = String(decoding: part[2..<end.lowerBound], as: UTF8.self)
            let name = head.components(separatedBy: "\"")
            return name.count > 1 ? Field(name: name[1], head: head, value: Data(part[end.upperBound...])) : nil
        }
    }

    /// What the checksum has to be: of the fields before it as they were sent, joined, with the salt.
    func checksum(salt: String) -> String {
        let signed = fields.prefix { $0.name != "checksum256" }.map { "\($0.name)=\($0.text)" }.joined(separator: "&")
        return ((signed + salt) as NSString).cly_SHA256()
    }

    /// The body of a request, which a URL protocol gets as a stream.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            body.append(buffer, count: count)
        }
        return body
    }
}

/// Keeps the forms a mocked server gets, which come on background threads.
final class SentForms {
    private let lock = NSLock()
    private var forms: [SentForm] = []

    /// Every form so far, in the order they came in.
    var all: [SentForm] {
        lock.lock()
        defer { lock.unlock() }
        return forms
    }

    /// Keeps the form of a request, if it has one.
    @discardableResult
    func keep(_ request: URLRequest) -> SentForm? {
        guard let form = SentForm(request) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        forms.append(form)
        return form
    }

    /// Does something before the next form is kept, and so before a server that keeps it answers.
    func hold(_ work: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        work()
    }
}
